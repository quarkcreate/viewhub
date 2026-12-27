#requires -Version 5.1
<#
  ViewHub one-line installer for Windows:
    irm https://cdn.jsdelivr.net/gh/quarkcreate/viewhub@main/scripts/install-windows.ps1 | iex

  Installs the ViewHub shell (ViewHub.ps1) + the direct-SSH file-transfer companion (MacSend.ps1)
  into %LOCALAPPDATA%\ViewHub and creates a Desktop shortcut. Requires PowerShell 7 (pwsh) to run ViewHub.
#>

$ErrorActionPreference = 'Stop'
$Repo = if ($env:VIEWHUB_REPO) { $env:VIEWHUB_REPO } else { 'quarkcreate/viewhub' }
$Branch = if ($env:VIEWHUB_BRANCH) { $env:VIEWHUB_BRANCH } else { 'main' }
$Dest = if ($env:VIEWHUB_INSTALL_DIR) { $env:VIEWHUB_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA 'ViewHub' }
$Base = "https://cdn.jsdelivr.net/gh/$Repo@$Branch/windows"

function Get-File([string]$url, [string]$out) {
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        & $curl.Source -fsSL -H 'User-Agent: ViewHub-Installer' $url -o $out
        if ($LASTEXITCODE -eq 0) { return }
    }
    Invoke-WebRequest -UseBasicParsing -Uri $url -Headers @{ 'User-Agent' = 'ViewHub-Installer' } -OutFile $out
}

Write-Host "ViewHub installer (Windows)"
New-Item -ItemType Directory -Force -Path $Dest | Out-Null

$files = @('ViewHub.ps1', 'MacSend.ps1', 'MacSend.config.example.json')
foreach ($f in $files) {
    Write-Host "  -> $f"
    Get-File "$Base/$f" (Join-Path $Dest $f)
}

# PowerShell 7 check
$pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
if (-not $pwsh) {
    Write-Host "PowerShell 7 (pwsh) is required to run ViewHub."
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Host "  Installing PowerShell 7 via winget..."
        try { & $winget.Source install --id Microsoft.PowerShell -e --silent --accept-package-agreements --accept-source-agreements | Out-Null } catch {}
    }
    $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
    if (-not $pwsh) {
        Write-Host "Still no pwsh found. Install it from https://aka.ms/powershell and run this installer again."
        return
    }
}
$pwshPath = $pwsh.Source

# Desktop shortcut
if ($env:VIEWHUB_NO_SHORTCUT -ne '1') {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnkPath = Join-Path $desktop 'ViewHub.lnk'
    try {
        $ws = New-Object -ComObject WScript.Shell
        $lnk = $ws.CreateShortcut($lnkPath)
        $lnk.TargetPath = $pwshPath
        $lnk.Arguments = "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $Dest 'ViewHub.ps1')`""
        $lnk.WorkingDirectory = $Dest
        $lnk.Description = 'ViewHub — simple remote assistance'
        $lnk.Save()
        Write-Host "  Desktop shortcut: $lnkPath"
    } catch {
        Write-Host "  (Could not create desktop shortcut: $($_.Exception.Message))"
    }
}

Write-Host "Done. ViewHub installed in: $Dest"
Write-Host "Screen sharing needs RustDesk — ViewHub will offer to install it the first time."
if ($env:VIEWHUB_NO_LAUNCH -ne '1') {
    try { Start-Process -FilePath $pwshPath -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', (Join-Path $Dest 'ViewHub.ps1')) } catch {}
}
