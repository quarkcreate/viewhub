# 在 Windows 目标机上以【管理员身份】打开 PowerShell，运行本脚本一次：
# 开启 OpenSSH 服务器，并授权发送端免密登录
# 用法：.\enable-openssh-windows.ps1 -PubKey "ssh-ed25519 AAAA... sender"
# 也可以先用 App 的「配置帮助」生成（会自动填入发送端公钥）。
param(
  [Parameter(Mandatory = $true)]
  [string]$PubKey
)
$ErrorActionPreference = 'Stop'

# 1) 安装并启动 OpenSSH Server
$cap = Get-WindowsCapability -Online | Where-Object { $_.Name -like 'OpenSSH.Server*' } | Select-Object -First 1
if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null }
Set-Service -Name sshd -StartupType Automatic
Start-Service sshd

# 2) 防火墙放行 22 端口
if (-not (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
}

# 3) 把发送端公钥写入管理员授权文件（管理员账号读 administrators_authorized_keys）
$dir = Join-Path $env:ProgramData 'ssh'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$ak = Join-Path $dir 'administrators_authorized_keys'
if ((-not (Test-Path $ak)) -or (-not (Select-String -Path $ak -SimpleMatch $PubKey -Quiet))) {
  Add-Content -Path $ak -Value $PubKey -Encoding ascii
}
icacls $ak /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null

Get-Service sshd | Format-List Name,Status,StartType
Get-NetTCPConnection -State Listen -LocalPort 22 -ErrorAction SilentlyContinue | Format-Table LocalAddress,LocalPort
Write-Host '完成：Windows 已可免密接收文件。'
