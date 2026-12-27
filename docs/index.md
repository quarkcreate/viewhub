# ChuanFile · 跨机传文件 — 工作流说明

免费、开源（MIT）的跨机传文件小工具：**Mac 和 Windows 之间、Mac 和 Mac 之间互传文件/文件夹**，走 Tailscale / 局域网 + SSH 密钥免密 + scp/sftp，传完自动两端 SHA256 逐文件校验。后续版本会加入基于 VNC over SSH 的屏幕共享/控制。

## 整体架构

```
发送端 Mac（SwiftUI App / CLI） ──┐
                                  ├── Tailscale 组网 / 局域网 ── SSH 免密 ── scp/sftp ── 接收端 Mac / Windows
发送端 Windows（传到Mac 图形版） ─┘                                        └─ 两端 SHA256 比对
```

- **通道**：Tailscale 给每台机器固定 `100.x.x.x` IP；打洞失败时自动中继；同一 Wi-Fi 可直接用局域网地址
- **认证**：SSH 公钥免密（ed25519），不设密码、不暴露到公网
- **界面**：Mac 用「跨机传文件」原生 App；Windows 用 PowerShell 7 的「传到Mac」图形脚本；两边逻辑一致
- **不依赖云盘、不经过第三方服务器**

## 三台机器怎么互传（典型用法）

每台机器的 App / 工具都会从本机 `config.json` 读取目标列表，并可按主机名隐藏“自己”，所以每台只显示另外几台。

**在 Mac 上**
1. 打开「跨机传文件」
2. 选目标电脑（状态点变绿表示免密就绪）
3. 「目标文件夹」可改（相对对方主目录，或以 `/` 开头的绝对路径），有「常用位置」下拉
4. 拖入文件/文件夹 → 点「发送到 …」→ 日志逐项显示 ✅ 校验一致 / ❌ 原因

**在 Windows 上**
1. 双击桌面「传到Mac」（`MacSend.ps1`，需要 PowerShell 7）
2. 下拉选目标 Mac，填目标文件夹
3. 拖入文件 → 点发送，同样自动校验

**命令行（Mac）**
```sh
chuanfile-cli status
chuanfile-cli send <目标ID> <目标文件夹> <本地文件或文件夹>...
```

**同一局域网**下也可直接用隔空投送（仅 Apple 设备），零配置。

## 一次性配置流程

每台机器各做一次，之后全自动：

1. **安装 Tailscale 并登录同一账号**（所有机器）
2. **发送端生成 SSH 密钥**：`ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519`
3. **接收端开启 SSH 服务**
   - Mac：系统设置 → 通用 → 共享 → 远程登录
   - Windows：管理员 PowerShell 运行 `setup/enable-openssh-windows.ps1 -PubKey '<发送端公钥>'`（自动安装并启动 OpenSSH Server、放行 22 端口、写入授权文件）
4. **授权发送端公钥**
   - Mac 接收端运行 App「配置帮助」生成的命令，或 `setup/authorize-sender-on-mac.sh '<公钥>'`
   - Windows 运行 App 生成的脚本或上面的 PowerShell 脚本
5. **配置目标**：在 App 空状态点「编辑 config.json」生成模板，填好 IP / 用户名 / 主目录（见下例）

```json
{
  "destByTarget": {},
  "targets": [
    {
      "id": "win-pc",
      "name": "Windows 电脑",
      "shortName": "Windows",
      "os": "windows",
      "user": "Administrator",
      "endpoints": ["100.64.0.10"],
      "keyPath": "~/.ssh/id_ed25519",
      "home": "C:/Users/Administrator",
      "defaultDest": "Desktop/",
      "presets": ["Desktop/", "Downloads/", "Documents/"]
    }
  ]
}
```

配置文件位置：`~/Library/Application Support/ChuanFile/config.json`（macOS）；Windows 端为脚本同目录的 `MacSend.config.json`。
可选字段：`hideOnHostPrefix`（本机主机名以此开头时隐藏该目标）、`keyPathOverrides`、`endpointOverrides`、`userOverrides`。

## 常见问题

**连不上 / 红点**
- 先看 `tailscale status` 是否 online；目标机是否开机联网
- 端口 22 是否通：`nc -z -G 2 <IP> 22`

**橙点：认证失败**
- 目标机是否授权了本机公钥（Mac：`~/.ssh/authorized_keys`；Windows：`%ProgramData%\ssh\administrators_authorized_keys`，ACL 仅 Administrators/SYSTEM）
- 本机公钥位置：`cat ~/.ssh/id_ed25519.pub`

**提示主机密钥不一致（重装过系统）**
- 本机终端：`ssh-keygen -R <目标IP>`，再点「刷新连接」

**App 提示需要更新版本的 macOS**
- 构建时 `swiftc` 必须加 `-target <arch>-apple-macos13.0`（`build.sh` 已处理），否则最低版本会按编译机系统设置

**Windows 上提示找不到 pwsh**
- 安装 PowerShell 7：`winget install Microsoft.PowerShell`

## 路线图：一键安装 + 屏幕共享

**一键安装（v0.2）**
- 发送端：`curl -fsSL <地址>/install.sh | bash` 下载/构建 App 到 `/Applications`、建桌面图标
- 接收端：Mac `curl -fsSL <地址>/mac-authorize.sh | sh`；Windows 管理员 PowerShell `irm <地址>/win-authorize.ps1 | iex`
- 无法完全零交互的点：每台机器需登录一次 Tailscale；接收端需授权公钥；macOS 未签名 App 首次需右键打开（或做开发者签名公证）

**屏幕共享/控制（v0.3，免费、家庭版友好）**

| 角色 | 方案 |
|---|---|
| Mac 被控 | 系统自带「屏幕共享」（VNC，5900），在「共享」里开启一次 |
| Windows 被控（含家庭版） | **TightVNC Server**（免费开源，家庭版没有 RDP 服务端）做服务，开机自启 |
| Mac 主控 | 系统自带「屏幕共享.app」连接目标 VNC |
| Windows 主控 | TightVNC Viewer（可选备选 RustDesk） |

App 的「远程协助」页：选目标 → 点「屏幕共享」→ 自动建立 SSH 本地端口转发（VNC 只绑 127.0.0.1）→ 拉起对应查看器 → 关闭即断开。目标机未开启时给出那台机器的一行开启命令。

## 隐私说明

开源仓库中不包含任何真实 IP、用户名、主机名、公钥或个人目录；所有目标机信息都只保存在各机器本机的配置文件中（`.gitignore` 已忽略）。
