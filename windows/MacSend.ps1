#requires -Version 7.0
<#
  MacSend.ps1 — Windows 端「传到 Mac」小工具
  选文件/文件夹（或直接拖进列表）→ 点发送 → 经 Tailscale / 局域网 + SSH 免密 scp 到目标 Mac → 自动校验 SHA256
  依赖：pwsh 7、Windows 自带 OpenSSH（ssh.exe / scp.exe）、已配置的 SSH 免密密钥（%USERPROFILE%\.ssh\id_ed25519）
  目标 Mac、用户名、主目录在 MacSend.config.json 里配置（见 MacSend.config.example.json）。
#>
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$InitialPaths = @())

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch {}
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$script:ScriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:ConfigPath  = Join-Path $script:ScriptDir 'MacSend.config.json'
$script:SshExe      = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe'
$script:ScpExe      = Join-Path $env:SystemRoot 'System32\OpenSSH\scp.exe'
$script:RemoteUser  = 'shortusername'
$script:RemoteHome  = '/Users/shortusername'
# 默认占位目标；实际在 MacSend.config.json 的 Hosts 里填写你的 Mac（Tailscale IP 或局域网 IP）
$script:Hosts = @(
    [pscustomobject]@{ Label = 'Mac mini（示例）';     Ip = '100.64.0.10' },
    [pscustomobject]@{ Label = 'MacBook Pro（示例）';  Ip = '100.64.0.11' }
)
$script:DestPresets = @(
    'Downloads/',
    'Desktop/',
    'Documents/'
)
$script:Items      = [System.Collections.Generic.List[string]]::new()
$script:Busy       = $false
$script:ActionButtons = @()

# ───────────────────────── 辅助函数 ─────────────────────────

function Quote-Bash([string]$s) {
    "'" + $s.Replace("'", "'\''") + "'"
}

function Format-Size([long]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:N2} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N1} MB' -f ($bytes / 1MB)) }
    if ($bytes -ge 1KB) { return ('{0:N0} KB' -f ($bytes / 1KB)) }
    return "$bytes B"
}

# 跑外部程序，期间保持界面可重绘；返回 ExitCode / StdOut / StdErr（UTF-8 解码）
function Invoke-Native([string]$exe, [string[]]$argList) {
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $exe
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    foreach ($a in $argList) { $psi.ArgumentList.Add($a) }
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    while (-not $p.HasExited) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 40
    }
    $p.WaitForExit()
    [pscustomobject]@{ ExitCode = $p.ExitCode; StdOut = $outTask.Result; StdErr = $errTask.Result }
}

# 本地文件 → SHA256 字典（目录时 key 为相对路径，用 / 分隔；单文件时 key 为 ''）
function Get-LocalHashMap([string]$path) {
    $map = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
    $total = [long]0
    if (Test-Path -LiteralPath $path -PathType Container) {
        $root = (Get-Item -LiteralPath $path).FullName.TrimEnd('\')
        $files = Get-ChildItem -LiteralPath $root -Recurse -File -Force
        foreach ($f in $files) {
            $rel = $f.FullName.Substring($root.Length + 1).Replace('\', '/')
            $map[$rel] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            $total += $f.Length
            [System.Windows.Forms.Application]::DoEvents()
        }
    } else {
        $fi = Get-Item -LiteralPath $path
        $map[''] = (Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $total = $fi.Length
    }
    [pscustomobject]@{ Map = $map; TotalBytes = $total }
}

# 远端文件 → SHA256 字典（一次 ssh 调用取完）
function Get-RemoteHashMap([string]$target, [string]$remotePath, [bool]$isDir) {
    if ($isDir) {
        $cmd = "cd $(Quote-Bash $remotePath) && find . -type f -exec shasum -a 256 {} +"
    } else {
        $cmd = "shasum -a 256 $(Quote-Bash $remotePath)"
    }
    $r = Invoke-Native $script:SshExe @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', $target, $cmd)
    $map = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
    if ($r.ExitCode -ne 0) {
        return [pscustomobject]@{ Ok = $false; Map = $map; Err = $r.StdErr.Trim() }
    }
    foreach ($line in ($r.StdOut -split "`n")) {
        $line = $line.TrimEnd("`r")
        if ($line -match '^([0-9a-fA-F]{64})\s+(.+)$') {
            $h = $matches[1].ToLowerInvariant()
            $p = $matches[2]
            if ($isDir) {
                if ($p.StartsWith('./')) { $p = $p.Substring(2) }
            } else {
                $p = ''
            }
            $map[$p] = $h
        }
    }
    [pscustomobject]@{ Ok = $true; Map = $map; Err = '' }
}

function Set-Status([string]$text) {
    $script:StatusLabel.Text = $text
    [System.Windows.Forms.Application]::DoEvents()
}

function Write-Log([string]$text) {
    $script:LogBox.AppendText($text + "`r`n")
    $script:LogBox.SelectionStart = $script:LogBox.TextLength
    $script:LogBox.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

function Set-Busy([bool]$busy) {
    $script:Busy = $busy
    foreach ($b in $script:ActionButtons) { $b.Enabled = -not $busy }
    $script:HostCombo.Enabled = -not $busy
    $script:DestCombo.Enabled = -not $busy
    if ($busy) { $script:Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor }
    else       { $script:Form.Cursor = [System.Windows.Forms.Cursors]::Default }
    [System.Windows.Forms.Application]::DoEvents()
}

function Refresh-ItemList {
    $script:ListBox.BeginUpdate()
    $script:ListBox.Items.Clear()
    foreach ($x in $script:Items) {
        $isDir = Test-Path -LiteralPath $x -PathType Container
        $tag = if ($isDir) { '[文件夹]' } else { '[文件]  ' }
        $script:ListBox.Items.Add("$tag  $x")
    }
    $script:ListBox.EndUpdate()
}

function Add-ItemPaths([string[]]$paths) {
    if (-not $paths) { return }
    $added = 0
    foreach ($p in $paths) {
        if ([string]::IsNullOrWhiteSpace($p)) { continue }
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $full = (Get-Item -LiteralPath $p).FullName
        $exists = $false
        foreach ($x in $script:Items) {
            if ([string]::Equals($x, $full, [System.StringComparison]::OrdinalIgnoreCase)) { $exists = $true; break }
        }
        if (-not $exists) { $script:Items.Add($full); $added++ }
    }
    if ($added -gt 0) { Refresh-ItemList; Set-Status "已添加 $added 项，共 $($script:Items.Count) 项" }
}

function Save-Config {
    try {
        $cfg = [ordered]@{
            Hosts     = @($script:Hosts | ForEach-Object { [ordered]@{ Label = $_.Label; Ip = $_.Ip } })
            User      = [string]$script:RemoteUser
            Home      = [string]$script:RemoteHome
            HostIndex = [int]$script:HostCombo.SelectedIndex
            Dest      = [string]$script:DestCombo.Text
        }
        ($cfg | ConvertTo-Json) | Set-Content -LiteralPath $script:ConfigPath -Encoding utf8
    } catch {}
}

function Load-Config {
    try {
        if (Test-Path -LiteralPath $script:ConfigPath) {
            $cfg = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding utf8 | ConvertFrom-Json
            if ($cfg.User) { $script:RemoteUser = [string]$cfg.User }
            if ($cfg.Home) { $script:RemoteHome = [string]$cfg.Home }
            if ($cfg.Hosts) {
                $hs = @()
                foreach ($h in $cfg.Hosts) {
                    if ($h -and $h.Ip) { $hs += [pscustomobject]@{ Label = [string]$h.Label; Ip = [string]$h.Ip } }
                }
                if ($hs.Count -gt 0) {
                    $script:Hosts = $hs
                    $script:HostCombo.Items.Clear()
                    foreach ($h in $script:Hosts) { [void]$script:HostCombo.Items.Add($h.Label) }
                }
            }
            if ($null -ne $cfg.HostIndex -and [int]$cfg.HostIndex -ge 0 -and [int]$cfg.HostIndex -lt $script:Hosts.Count) {
                $script:HostCombo.SelectedIndex = [int]$cfg.HostIndex
            }
            if (-not [string]::IsNullOrWhiteSpace([string]$cfg.Dest)) {
                $script:DestCombo.Text = [string]$cfg.Dest
            }
        }
    } catch {}
}

# ───────────────────────── 界面 ─────────────────────────

$fontUI    = [System.Drawing.Font]::new('Microsoft YaHei UI', 9)
$fontBold  = [System.Drawing.Font]::new('Microsoft YaHei UI', 9, [System.Drawing.FontStyle]::Bold)
$fontTitle = [System.Drawing.Font]::new('Microsoft YaHei UI', 15, [System.Drawing.FontStyle]::Bold)
$fontMono  = [System.Drawing.Font]::new('Microsoft YaHei UI', 9)
$colGray   = [System.Drawing.Color]::FromArgb(110, 118, 129)
$colGreen  = [System.Drawing.Color]::FromArgb(22, 128, 92)
$colGreenH = [System.Drawing.Color]::FromArgb(18, 108, 78)
$colBg     = [System.Drawing.Color]::FromArgb(248, 249, 251)

$form = [System.Windows.Forms.Form]::new()
$form.Text = '传到 Mac'
$form.ClientSize = [System.Drawing.Size]::new(700, 604)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.Font = $fontUI
$form.BackColor = $colBg
$form.AllowDrop = $true
$script:Form = $form

# 标题
$lblTitle = [System.Windows.Forms.Label]::new()
$lblTitle.Text = '传到 Mac'
$lblTitle.Font = $fontTitle
$lblTitle.AutoSize = $true
$lblTitle.Location = [System.Drawing.Point]::new(16, 10)
$form.Controls.Add($lblTitle)

$lblSub = [System.Windows.Forms.Label]::new()
$lblSub.Text = '把文件或文件夹拖进下面列表（或点「添加」），选好目标和文件夹，点「发送」。传完自动校验 SHA256。'
$lblSub.Font = $fontUI
$lblSub.ForeColor = $colGray
$lblSub.AutoSize = $true
$lblSub.Location = [System.Drawing.Point]::new(18, 46)
$form.Controls.Add($lblSub)

# 目标电脑
$lblHost = [System.Windows.Forms.Label]::new()
$lblHost.Text = '目标电脑'
$lblHost.AutoSize = $true
$lblHost.Location = [System.Drawing.Point]::new(16, 88)
$form.Controls.Add($lblHost)

$hostCombo = [System.Windows.Forms.ComboBox]::new()
$hostCombo.DropDownStyle = 'DropDownList'
$hostCombo.Location = [System.Drawing.Point]::new(86, 83)
$hostCombo.Size = [System.Drawing.Size]::new(236, 28)
foreach ($h in $script:Hosts) { [void]$hostCombo.Items.Add($h.Label) }
$hostCombo.SelectedIndex = 0
$form.Controls.Add($hostCombo)
$script:HostCombo = $hostCombo

# 目标文件夹
$lblDest = [System.Windows.Forms.Label]::new()
$lblDest.Text = '目标文件夹'
$lblDest.AutoSize = $true
$lblDest.Location = [System.Drawing.Point]::new(346, 88)
$form.Controls.Add($lblDest)

$destCombo = [System.Windows.Forms.ComboBox]::new()
$destCombo.DropDownStyle = 'DropDown'
$destCombo.Location = [System.Drawing.Point]::new(436, 83)
$destCombo.Size = [System.Drawing.Size]::new(248, 28)
foreach ($p in $script:DestPresets) { [void]$destCombo.Items.Add($p) }
$destCombo.Text = $script:DestPresets[0]
$form.Controls.Add($destCombo)
$script:DestCombo = $destCombo

$lblDestHint = [System.Windows.Forms.Label]::new()
$lblDestHint.Text = "相对远端主目录（如 $($script:RemoteHome)）的路径；也可以填以 / 开头的绝对路径。"
$lblDestHint.ForeColor = $colGray
$lblDestHint.AutoSize = $true
$lblDestHint.Location = [System.Drawing.Point]::new(18, 116)
$form.Controls.Add($lblDestHint)

# 文件列表
$listBox = [System.Windows.Forms.ListBox]::new()
$listBox.Location = [System.Drawing.Point]::new(16, 142)
$listBox.Size = [System.Drawing.Size]::new(668, 190)
$listBox.HorizontalScrollbar = $true
$listBox.IntegralHeight = $false
$listBox.SelectionMode = 'MultiExtended'
$listBox.AllowDrop = $true
$listBox.BackColor = [System.Drawing.Color]::White
$form.Controls.Add($listBox)
$script:ListBox = $listBox

# 拖放事件
$dragEnter = {
    param($s, $e)
    if ($e.Data -and $e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
        $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy
    } else {
        $e.Effect = [System.Windows.Forms.DragDropEffects]::None
    }
}
$dragDrop = {
    param($s, $e)
    $paths = $e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
    Add-ItemPaths ([string[]]$paths)
}
$form.Add_DragEnter($dragEnter)
$form.Add_DragDrop($dragDrop)
$listBox.Add_DragEnter($dragEnter)
$listBox.Add_DragDrop($dragDrop)

# 列表操作按钮
function New-SmallButton([string]$text, [int]$x, [int]$w) {
    $b = [System.Windows.Forms.Button]::new()
    $b.Text = $text
    $b.Location = [System.Drawing.Point]::new($x, 340)
    $b.Size = [System.Drawing.Size]::new($w, 28)
    $b.FlatStyle = 'System'
    $form.Controls.Add($b)
    return $b
}

$btnAddFiles  = New-SmallButton '添加文件…'   16  96
$btnAddFolder = New-SmallButton '添加文件夹…' 120 104
$btnRemove    = New-SmallButton '移除所选'    232 84
$btnClear     = New-SmallButton '清空'        324 64
$script:ActionButtons += @($btnAddFiles, $btnAddFolder, $btnRemove, $btnClear)

$btnAddFiles.Add_Click({
    $dlg = [System.Windows.Forms.OpenFileDialog]::new()
    $dlg.Multiselect = $true
    $dlg.Title = '选择要传的文件'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        Add-ItemPaths $dlg.FileNames
    }
})

$btnAddFolder.Add_Click({
    $dlg = [System.Windows.Forms.FolderBrowserDialog]::new()
    $dlg.Description = '选择要传的文件夹'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and $dlg.SelectedPath) {
        Add-ItemPaths @($dlg.SelectedPath)
    }
})

$btnRemove.Add_Click({
    if ($script:Busy) { return }
    $idx = @($script:ListBox.SelectedIndices) | Sort-Object -Descending
    foreach ($i in $idx) {
        if ($i -ge 0 -and $i -lt $script:Items.Count) { $script:Items.RemoveAt($i) }
    }
    Refresh-ItemList
    Set-Status "共 $($script:Items.Count) 项"
})

$btnClear.Add_Click({
    if ($script:Busy) { return }
    $script:Items.Clear()
    Refresh-ItemList
    Set-Status ''
})

# 发送按钮
$btnSend = [System.Windows.Forms.Button]::new()
$btnSend.Text = '发送  →'
$btnSend.Location = [System.Drawing.Point]::new(16, 382)
$btnSend.Size = [System.Drawing.Size]::new(320, 42)
$btnSend.FlatStyle = 'Flat'
$btnSend.FlatAppearance.BorderSize = 0
$btnSend.BackColor = $colGreen
$btnSend.ForeColor = [System.Drawing.Color]::White
$btnSend.Font = [System.Drawing.Font]::new('Microsoft YaHei UI', 11, [System.Drawing.FontStyle]::Bold)
$btnSend.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnSend)
$script:ActionButtons += $btnSend

$btnSend.Add_MouseEnter({ $btnSend.BackColor = $colGreenH })
$btnSend.Add_MouseLeave({ $btnSend.BackColor = $colGreen })

$statusLabel = [System.Windows.Forms.Label]::new()
$statusLabel.Text = ''
$statusLabel.AutoEllipsis = $true
$statusLabel.Location = [System.Drawing.Point]::new(350, 394)
$statusLabel.Size = [System.Drawing.Size]::new(334, 22)
$statusLabel.ForeColor = $colGray
$form.Controls.Add($statusLabel)
$script:StatusLabel = $statusLabel

$progress = [System.Windows.Forms.ProgressBar]::new()
$progress.Location = [System.Drawing.Point]::new(16, 434)
$progress.Size = [System.Drawing.Size]::new(668, 10)
$progress.Minimum = 0
$progress.Maximum = 1
$progress.Value = 0
$form.Controls.Add($progress)
$script:Progress = $progress

$logBox = [System.Windows.Forms.TextBox]::new()
$logBox.Location = [System.Drawing.Point]::new(16, 452)
$logBox.Size = [System.Drawing.Size]::new(668, 136)
$logBox.Multiline = $true
$logBox.ReadOnly = $true
$logBox.ScrollBars = 'Vertical'
$logBox.BackColor = [System.Drawing.Color]::White
$logBox.Font = $fontMono
$form.Controls.Add($logBox)
$script:LogBox = $logBox

# ───────────────────────── 发送逻辑 ─────────────────────────

$btnSend.Add_Click({
    if ($script:Busy) { return }
    if ($script:Items.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show('先添加要传的文件或文件夹（也可以直接拖进列表）。', '传到 Mac')
        return
    }
    $hostInfo = $script:Hosts[$script:HostCombo.SelectedIndex]
    $destRaw = ([string]$script:DestCombo.Text).Trim()
    if ([string]::IsNullOrWhiteSpace($destRaw)) {
        [void][System.Windows.Forms.MessageBox]::Show('目标文件夹不能为空。', '传到 Mac')
        return
    }
    $destRaw = $destRaw.Replace('\', '/')
    if ($destRaw.StartsWith('/')) {
        $baseDir = $destRaw.TrimEnd('/') + '/'
    } else {
        $baseDir = $script:RemoteHome + '/' + $destRaw.Trim('/') + '/'
    }
    $baseDir = $baseDir -replace '/+', '/'
    $target = $script:RemoteUser + '@' + $hostInfo.Ip

    Set-Busy $true
    $script:LogBox.Clear()
    $script:Progress.Maximum = $script:Items.Count
    $script:Progress.Value = 0
    $okCount = 0
    $failCount = 0
    try {
        Write-Log "目标：$($hostInfo.Label)    目录：$baseDir"
        Set-Status '连接 Mac 并准备目标目录...'
        $r = Invoke-Native $script:SshExe @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', $target, "mkdir -p $(Quote-Bash $baseDir)")
        if ($r.ExitCode -ne 0) {
            $err = ($r.StdErr.Trim() -replace '\s+', ' ')
            if ($err.Length -gt 300) { $err = $err.Substring(0, 300) }
            Write-Log "❌ 连不上 Mac 或建目录失败：$err"
            Set-Status '失败（连不上 Mac？检查 Tailscale 是否在线）'
            return
        }
        for ($i = 0; $i -lt $script:Items.Count; $i++) {
            $item = $script:Items[$i]
            $leaf = Split-Path -Leaf $item
            $isDir = Test-Path -LiteralPath $item -PathType Container
            Set-Status "正在传 ($($i + 1)/$($script:Items.Count))：$leaf"
            Write-Log "→ 传输：$leaf"
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $scpArgs = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10')
            if ($isDir) { $scpArgs += '-r' }
            $scpArgs += $item
            $scpArgs += ($target + ':' + $baseDir)
            $r = Invoke-Native $script:ScpExe $scpArgs
            $sw.Stop()
            if ($r.ExitCode -ne 0) {
                $err = ($r.StdErr.Trim() -replace '\s+', ' ')
                if ($err.Length -gt 300) { $err = $err.Substring(0, 300) }
                Write-Log ("  ❌ 传输失败（{0:N1}s）：{1}" -f $sw.Elapsed.TotalSeconds, $err)
                $failCount++
                $script:Progress.Value = $i + 1
                continue
            }
            Set-Status "校验 SHA256：$leaf"
            $local = $null
            try { $local = Get-LocalHashMap $item }
            catch {
                Write-Log "  ⚠️ 已传完，但本地读取失败、无法校验：$($_.Exception.Message)"
                $failCount++
                $script:Progress.Value = $i + 1
                continue
            }
            $remotePath = $baseDir + $leaf
            $remote = Get-RemoteHashMap $target $remotePath $isDir
            if (-not $remote.Ok) {
                Write-Log "  ⚠️ 已传完，但远端校验命令失败：$($remote.Err)"
                $failCount++
                $script:Progress.Value = $i + 1
                continue
            }
            $bad = 0
            $missing = 0
            foreach ($k in $local.Map.Keys) {
                if (-not $remote.Map.ContainsKey($k)) { $missing++; continue }
                if ($remote.Map[$k] -ne $local.Map[$k]) { $bad++ }
            }
            $fileCount = $local.Map.Count
            $sizeText = Format-Size $local.TotalBytes
            if ($bad -eq 0 -and $missing -eq 0) {
                Write-Log ("  ✅ 校验一致：$fileCount 个文件，$sizeText，耗时 {0:N1}s" -f $sw.Elapsed.TotalSeconds)
                $okCount++
            } else {
                Write-Log "  ❌ 校验不一致：$fileCount 个文件（不一致 $bad，远端缺 $missing）"
                $failCount++
            }
            $script:Progress.Value = $i + 1
            [System.Windows.Forms.Application]::DoEvents()
        }
        if ($failCount -eq 0) { $summary = "完成：$okCount 项全部通过 ✅" }
        else { $summary = "完成：$okCount 项通过，$failCount 项失败 ❌" }
        Write-Log "—— $summary"
        Set-Status $summary
    } catch {
        Write-Log ('❌ 出错：' + $_.Exception.Message)
        Set-Status '出错'
    } finally {
        Set-Busy $false
        Save-Config
    }
})

$form.Add_FormClosing({
    param($s, $e)
    Save-Config
})

# ───────────────────────── 启动 ─────────────────────────

Load-Config
if ($InitialPaths -and $InitialPaths.Count -gt 0) {
    Add-ItemPaths $InitialPaths
}

[void][System.Windows.Forms.Application]::Run($form)
