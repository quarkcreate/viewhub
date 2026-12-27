# ChuanFile · 跨机传文件

免费、开源（MIT）的跨机传文件小工具：在 **Mac** 上用原生 SwiftUI 窗口把文件/文件夹拖给另一台 **Mac** 或 **Windows**，在 **Windows** 上用 PowerShell 图形版「传到 Mac」反向发送。底层走 **Tailscale / 局域网 + SSH 免密 + scp/sftp**，每传完一项自动做两端 **SHA256 校验**。

> 后续版本会增加「远程协助（屏幕共享/控制）」，统一走 VNC over SSH（Mac 用系统自带屏幕共享，Windows 家庭版用免费开源的 TightVNC Server）。

## 特性

- Mac 端原生 App（SwiftUI，macOS 13+）：拖放文件/文件夹、选目标电脑、目标文件夹可改并自动记住
- 命令行版 `chuanfile-cli`（`status` / `send`），与 App 共用同一套传输逻辑
- Windows 端 PowerShell + WinForms 图形版 `windows/MacSend.ps1`（需要 PowerShell 7）
- 传输完成自动逐文件 SHA256 比对，失败会列出具体差异
- 目标电脑完全由本机 `config.json` 定义；可按主机名自动隐藏“自己”
- 不需要云盘、不经过第三方服务器（直连或 Tailscale 中继）

## 目录结构

```
Sources/       macOS App + CLI（Swift）
setup/         目标机一次性授权脚本（macOS / Windows 通用模板）
windows/       Windows 端「传到 Mac」图形脚本与配置示例
docs/          文档（GitHub Pages 源）
tools/         图标生成脚本
build.sh       一键构建（App + CLI）
config.example.json  客户端配置示例
```

## 快速开始

### 1. 前置条件

- 各台机器都安装并登录 [Tailscale](https://tailscale.com/)（同一局域网内也可以只用局域网 IP / `.local` 主机名）
- 发送端与接收端之间 SSH 免密登录（见下）
- 接收端 Mac 已开启「系统设置 → 通用 → 共享 → 远程登录」
- 接收端 Windows 已开启 OpenSSH Server（运行 `setup/enable-openssh-windows.ps1`）

### 2. 生成 SSH 密钥

在每台**发送端**执行（已有可跳过）：

```sh
ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519
```

### 3. 配置目标机 `config.json`

macOS 路径：`~/Library/Application Support/ChuanFile/config.json`

参考 `config.example.json` 填写（或直接启动 App，点「编辑 config.json」自动生成模板）：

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

字段说明：

| 字段 | 含义 |
|---|---|
| `id` | 唯一标识，CLI 里 `chuanfile-cli send <id> ...` 使用 |
| `name` / `shortName` | 界面显示名 / 日志里的短名 |
| `os` | `"windows"` 或 `"mac"` |
| `user` | 目标机登录用户名 |
| `endpoints` | 依次尝试的地址（Tailscale IP、局域网 IP 或 `.local` 主机名） |
| `keyPath` | 本机 SSH 私钥路径（默认 `~/.ssh/id_ed25519`） |
| `home` | 目标机主目录（posix 风格；Windows 写 `C:/Users/xxx`） |
| `defaultDest` / `presets` | 默认目标文件夹 / 「常用位置」菜单 |
| `hideOnHostPrefix`（可选） | 本机主机名以此开头时隐藏该目标，避免显示“发给自己” |

其他可选顶层字段：`lastTarget`、`destByTarget`、`endpointOverrides`、`userOverrides`、`keyPathOverrides`。

### 4. 授权本机公钥到目标机

在 App 中点「配置帮助」，会读取本机公钥并生成可直接运行/保存的脚本：

- **目标 Mac**（终端运行，无需管理员）：`setup/authorize-sender-on-mac.sh '<你的公钥>'`，或直接运行 App 生成的命令
- **目标 Windows**（管理员 PowerShell）：`setup/enable-openssh-windows.ps1 -PubKey '<你的公钥>'`，或运行 App 生成的脚本

也可以在目标机上手动把 `~/.ssh/id_ed25519.pub` 的内容追加到：

- Mac：`~/.ssh/authorized_keys`（权限 600）
- Windows：`%ProgramData%\ssh\administrators_authorized_keys`（ACL 仅 Administrators / SYSTEM）

### 5. 构建 / 运行（macOS）

```sh
./build.sh            # 构建到 build/（App + CLI）
./build.sh --install  # 同时安装到 /Applications、桌面替身、~/bin/chuanfile
```

> 未签名的本地构建 App 首次打开可能被 Gatekeeper 拦截：右键 → 打开，或 `xattr -dr com.apple.quarantine /Applications/跨机传文件.app`。

### 6. Windows 端「传到 Mac」

1. 安装 PowerShell 7（`winget install Microsoft.PowerShell`）
2. 把 `windows/MacSend.ps1` 和 `windows/MacSend.config.json`（由示例改名，填好你的 Mac 列表、用户名、主目录）放到同一目录
3. 用 `pwsh -NoProfile -STA -ExecutionPolicy Bypass -File MacSend.ps1` 启动，或建快捷方式；把文件拖进列表发送

## 命令行

```sh
chuanfile-cli status
chuanfile-cli send <目标ID> <目标文件夹> <本地路径>...
# 例：
chuanfile-cli send win-pc Desktop/ ~/Desktop/report.pdf
chuanfile-cli send other-mac Downloads/ ~/Desktop/项目文件夹
```

目标文件夹规则：相对路径以目标机主目录为基准；以 `/` 开头视为绝对路径；同名文件覆盖、同名文件夹合并；目标文件夹不存在会自动创建。

## 开发

- 构建依赖：macOS 13+、Xcode Command Line Tools（`swiftc`）
- `build.sh` 使用 `-target <arch>-apple-macos13.0`，保证在较旧的 macOS 上也能运行
- CI：`.github/workflows/build.yml` 在 push / PR / tag 时自动构建并上传 App 产物
- GitHub Pages：仓库 Settings → Pages → Source 选 `main` 分支 `/docs` 目录

## 路线图

- **v0.1** 开源打底：清理个人配置、MIT、CI、文档站
- **v0.2** 一键安装：发送端一条 `curl | bash` 安装 App；接收端一条授权命令
- **v0.3** 远程协助（屏幕共享/控制）：复用 Tailscale + SSH 通道，Mac 被控用系统「屏幕共享」，Windows 家庭版用 **TightVNC Server**，主控端自动建 SSH 本地端口转发并拉起查看器（Mac 自带屏幕共享、Windows 用 TightVNC Viewer）
- **v0.4** 配置向导、能力探测、自动生成 VNC 密码、可选 RustDesk 集成、应用签名公证

## 安全与隐私

- 仓库内不包含任何真实 IP、用户名、主机名、公钥或个人目录；真实目标定义只保存在各机器本机的 `config.json`
- 传输走 SSH 加密通道；VNC 端口后续只通过 SSH 隧道访问，不对外暴露
- 配置文件包含机器地址与私钥路径，请勿提交到公开仓库（`.gitignore` 已忽略）

## 许可证

[MIT](LICENSE)
