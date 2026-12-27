#requires -Version 7.0
<#
  ViewHub.ps1 — Windows remote-assistance shell
  • Share Screen  : open RustDesk on this PC (shows ID + temporary password, allows remote control)
  • Connect       : enter a partner's ID and launch RustDesk --connect <id>
  • Send Files    : launch MacSend.ps1 (direct SSH file transfer, advanced) if present

  Requires: PowerShell 7 (pwsh), RustDesk (free, open source; auto-installed via winget or downloaded from rustdesk.com).
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic
[System.Windows.Forms.Application]::EnableVisualStyles()

try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch {}
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$script:ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:ConfigPath = Join-Path $script:ScriptDir 'ViewHub.config.json'
$script:Zh = ([System.Globalization.CultureInfo]::CurrentUICulture.Name -like 'zh*')

# ───────── config (language) ─────────
try {
    if (Test-Path -LiteralPath $script:ConfigPath) {
        $cfg = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding utf8 | ConvertFrom-Json
        if ($cfg.Lang -eq 'zh') { $script:Zh = $true }
        elseif ($cfg.Lang -eq 'en') { $script:Zh = $false }
    }
} catch {}

function Save-Config {
    try {
        $lang = if ($script:Zh) { 'zh' } else { 'en' }
        (@{ Lang = $lang } | ConvertTo-Json) | Set-Content -LiteralPath $script:ConfigPath -Encoding utf8
    } catch {}
}

function T([string]$en, [string]$zh) {
    if ($script:Zh) { return $zh } else { return $en }
}

function Find-RustDesk {
    $candidates = @(
        (Join-Path $env:ProgramFiles 'RustDesk\RustDesk.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'RustDesk\RustDesk.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\RustDesk\RustDesk.exe'),
        (Join-Path $env:LOCALAPPDATA 'RustDesk\RustDesk.exe')
    )
    foreach ($p in $candidates) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    return $null
}

# ───────── UI ─────────
$fontUI    = [System.Drawing.Font]::new('Microsoft YaHei UI', 9)
$fontTitle = [System.Drawing.Font]::new('Microsoft YaHei UI', 18, [System.Drawing.FontStyle]::Bold)
$fontBig   = [System.Drawing.Font]::new('Microsoft YaHei UI', 14, [System.Drawing.FontStyle]::Bold)
$fontSub   = [System.Drawing.Font]::new('Microsoft YaHei UI', 9)
$colGray   = [System.Drawing.Color]::FromArgb(100, 110, 122)
$colBlue   = [System.Drawing.Color]::FromArgb(37, 99, 235)
$colGreen  = [System.Drawing.Color]::FromArgb(22, 128, 92)
$colBg     = [System.Drawing.Color]::FromArgb(248, 249, 251)

$form = [System.Windows.Forms.Form]::new()
$form.Text = 'ViewHub'
$form.ClientSize = [System.Drawing.Size]::new(760, 540)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.BackColor = $colBg
$form.Font = $fontUI
$script:Form = $form

$lblTitle = [System.Windows.Forms.Label]::new()
$lblTitle.Text = 'ViewHub'
$lblTitle.Font = $fontTitle
$lblTitle.AutoSize = $true
$lblTitle.Location = [System.Drawing.Point]::new(20, 14)
$form.Controls.Add($lblTitle)

$lblSub = [System.Windows.Forms.Label]::new()
$lblSub.Font = $fontSub
$lblSub.ForeColor = $colGray
$lblSub.AutoSize = $true
$lblSub.Location = [System.Drawing.Point]::new(22, 54)
$form.Controls.Add($lblSub)
$script:LblSub = $lblSub

$btnLang = [System.Windows.Forms.Button]::new()
$btnLang.Text = 'English / 中文'
$btnLang.Size = [System.Drawing.Size]::new(120, 28)
$btnLang.Location = [System.Drawing.Point]::new(620, 18)
$btnLang.FlatStyle = 'System'
$form.Controls.Add($btnLang)

$btnShare = [System.Windows.Forms.Button]::new()
$btnShare.Size = [System.Drawing.Size]::new(344, 200)
$btnShare.Location = [System.Drawing.Point]::new(20, 92)
$btnShare.FlatStyle = 'Flat'
$btnShare.FlatAppearance.BorderSize = 0
$btnShare.BackColor = $colBlue
$btnShare.ForeColor = [System.Drawing.Color]::White
$btnShare.Font = $fontBig
$btnShare.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnShare)

$btnConnect = [System.Windows.Forms.Button]::new()
$btnConnect.Size = [System.Drawing.Size]::new(344, 200)
$btnConnect.Location = [System.Drawing.Point]::new(396, 92)
$btnConnect.FlatStyle = 'Flat'
$btnConnect.FlatAppearance.BorderSize = 0
$btnConnect.BackColor = $colGreen
$btnConnect.ForeColor = [System.Drawing.Color]::White
$btnConnect.Font = $fontBig
$btnConnect.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnConnect)

$btnFiles = [System.Windows.Forms.Button]::new()
$btnFiles.Size = [System.Drawing.Size]::new(720, 48)
$btnFiles.Location = [System.Drawing.Point]::new(20, 308)
$btnFiles.FlatStyle = 'System'
$btnFiles.Font = $fontUI
$form.Controls.Add($btnFiles)

$lblStatus = [System.Windows.Forms.Label]::new()
$lblStatus.AutoSize = $false
$lblStatus.Location = [System.Drawing.Point]::new(22, 372)
$lblStatus.Size = [System.Drawing.Size]::new(716, 146)
$lblStatus.ForeColor = $colGray
$lblStatus.Text = ''
$form.Controls.Add($lblStatus)

function Apply-Lang {
    $form.Text = 'ViewHub'
    $lblSub.Text = T 'Simple remote assistance — share your screen, connect to a partner, or send files' '简单的远程协助 —— 共享屏幕、连接对方，或直接传文件'
    $btnShare.Text = T "Share Screen`r`nLet someone view or control this PC" "共享屏幕`r`n让对方查看或控制这台电脑"
    $btnConnect.Text = T "Connect`r`nEnter their ID to view and control their screen" "连接屏幕`r`n输入对方 ID，查看并控制对方屏幕"
    $btnFiles.Text = T 'Send Files  (direct SSH transfer, advanced)' '传文件（SSH 直连，进阶）'
}
Apply-Lang

$btnLang.Add_Click({
    $script:Zh = -not $script:Zh
    Apply-Lang
    Save-Config
})

function Show-Info([string]$msg) {
    $lblStatus.Text = $msg
    [System.Windows.Forms.Application]::DoEvents()
}

function Ensure-RustDesk {
    $rd = Find-RustDesk
    if ($rd) { return $rd }
    $ans = [System.Windows.Forms.MessageBox]::Show(
        (T "RustDesk (free, open source) is required for screen sharing. Install it now?" "屏幕共享需要免费开源的 RustDesk，现在安装吗？"),
        'ViewHub', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return $null }
    Show-Info (T 'Installing RustDesk via winget, please wait…' '正在通过 winget 安装 RustDesk，请稍候…')
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        try {
            & $winget.Source install --id RustDesk.RustDesk -e --silent --accept-package-agreements --accept-source-agreements | Out-Null
        } catch {}
    }
    $rd = Find-RustDesk
    if (-not $rd) {
        Show-Info (T 'Automatic install failed — opening the official download page. Install RustDesk, then click again.' '自动安装失败 —— 正在打开官方下载页，安装好 RustDesk 后再点一次。')
        try { Start-Process 'https://rustdesk.com/download' } catch {}
    } else {
        Show-Info (T 'RustDesk installed.' 'RustDesk 已安装。')
    }
    return $rd
}

$btnShare.Add_Click({
    $rd = Ensure-RustDesk
    if (-not $rd) { return }
    try { Start-Process -FilePath $rd } catch { Show-Info "❌ $($_.Exception.Message)"; return }
    Show-Info (T "RustDesk opened. Tell your partner the ID and temporary password shown in the RustDesk window. Turn on 'Allow remote control' there if they should control this PC." "已打开 RustDesk。把窗口里的本机 ID 和临时密码告诉对方；需要对方控制鼠标键盘的话，在 RustDesk 里打开「允许远程控制」。")
})

$btnConnect.Add_Click({
    $rd = Ensure-RustDesk
    if (-not $rd) { return }
    $id = [Microsoft.VisualBasic.Interaction]::InputBox((T "Enter the partner's ID (shown in their RustDesk window):" '请输入对方 RustDesk 窗口里显示的协助 ID：'), 'ViewHub', '')
    $id = ("$id").Trim()
    if (-not $id) { return }
    try {
        Start-Process -FilePath $rd -ArgumentList @('--connect', $id)
        Show-Info (T "Connecting to $id … enter the password shown on your partner's screen when RustDesk asks." "正在连接 $id … RustDesk 弹窗时请输入对方屏幕上的密码。")
    } catch { Show-Info "❌ $($_.Exception.Message)" }
})

$btnFiles.Add_Click({
    $ms = Join-Path $script:ScriptDir 'MacSend.ps1'
    if (-not (Test-Path -LiteralPath $ms)) {
        Show-Info (T 'MacSend.ps1 not found next to ViewHub.ps1.' '在 ViewHub.ps1 同目录下没有找到 MacSend.ps1。')
        return
    }
    $pwsh = (Get-Process -Id $PID).Path
    Start-Process -FilePath $pwsh -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', $ms)
})

$form.Add_FormClosing({ param($s, $e) Save-Config })

[void][System.Windows.Forms.Application]::Run($form)
