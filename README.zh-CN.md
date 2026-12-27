# ViewHub

[English](README.md) | **简体中文**

免费、开源（MIT）的 Mac / Windows 远程协助小工具：**共享屏幕、连接对方屏幕，或者直接传文件** —— 不需要云盘账号，没有付费订阅。

> **v0.2（当前）**：基于免费开源的 [RustDesk](https://rustdesk.com/) 做极简远程屏幕共享/控制，App 首页只有两个大按钮。直连 SSH 传文件保留为进阶功能。

## 功能

- **共享屏幕** —— 一键打开 RustDesk 共享本机屏幕（可只看或允许控制）；未安装时会自动下载安装。
- **连接屏幕** —— 输入对方协助 ID，查看并控制对方屏幕。
- **传文件（进阶）** —— 原生 SwiftUI 拖拽传文件/文件夹，走 Tailscale / 局域网 + SSH 免密，传完两端自动 **SHA-256 校验**。
- **默认英文、内置简体中文** —— 跟随系统语言，也可在 App 里或 `config.json`（`"language": "system" | "en" | "zh"`）手动切换。
- **Windows 配套** —— `windows/MacSend.ps1` 提供同样的拖拽 SSH 传文件（「传到 Mac」，需要 PowerShell 7）。

## 目录结构

```
Sources/       macOS App + CLI（Swift）：Core.swift（SSH 传输）、Remote.swift（RustDesk 引擎）、UI.swift、CLIMain.swift
setup/         目标 Mac / Windows 的一次性授权脚本
windows/       Windows 配套：MacSend.ps1（传文件）+ 配置示例
docs/          GitHub Pages 文档（英文 + 中文）
tools/         图标生成脚本
build.sh       一键构建 App + CLI
config.example.json   客户端配置示例
```

## 一行命令安装

**macOS**（Apple Silicon，macOS 13+）：

```sh
curl -fsSL https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install.sh | bash
```

**Windows**（PowerShell 5+；安装 ViewHub 外壳并建桌面快捷方式，运行需要 PowerShell 7）：

```powershell
irm https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install-windows.ps1 | iex
```

安装脚本会自动下载最新的 [Release](https://github.com/quarkcreate/viewhub/releases)。屏幕共享不用再做任何配置——首次使用时会自动安装 RustDesk。

### 从源码构建（macOS）

要求：macOS 13+、Xcode Command Line Tools。

```sh
./build.sh            # 构建到 build/（ViewHub.app + viewhub-cli）
./build.sh --install  # 同时安装到 /Applications、建桌面替身、~/bin/viewhub
```

> 本地构建的 App 是自签名的，首次打开请右键 → 打开，或执行 `xattr -dr com.apple.quarantine /Applications/ViewHub.app`。

### 屏幕共享（无需额外配置）

1. 打开 **ViewHub**。
2. **共享屏幕**：如果没装 RustDesk，点「安装 RustDesk」（自动从官方 Release 下载）。然后点「打开 RustDesk —— 共享本机屏幕」，把 RustDesk 窗口里显示的本机 ID 和临时密码告诉对方。
3. 对方在 **连接屏幕** 里输入这个 ID，按 RustDesk 弹窗提示输入密码即可。

### 传文件（进阶，SSH 直连）

1. 两台机器安装并登录 [Tailscale](https://tailscale.com/)（同一局域网可省略）。
2. 需要时在发送端生成钥匙：`ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519`。
3. 在目标机上授权本机：打开 App 的「配置帮助」，在目标 Mac / Windows 上运行生成的脚本（也可参考 `setup/`）。
4. 在 `~/Library/Application Support/ViewHub/config.json` 配置目标机（可复制 `config.example.json`，或在 App 里点「编辑 config.json」）。
5. 进入「传文件」页，拖入文件/文件夹，点发送。

命令行：

```sh
viewhub-cli status
viewhub-cli send <目标ID> <目标文件夹> <本地路径>...
```

## 路线图

- **v0.1** 开源打底：配置驱动目标机、通用授权脚本、MIT、CI、文档站
- **v0.2** ViewHub 改版：极简远程协助首页、RustDesk 引擎（路线 A）、中英文切换
- **v0.3（当前）** macOS / Windows 一行命令安装脚本、Windows 版 ViewHub 外壳（`windows/ViewHub.ps1`：共享屏幕 / 连接屏幕 / 传文件）、Windows 双语界面
- **v0.4** 更深入的 RustDesk 集成（能读取时在 App 内显示 ID/密码）、可选中继自建、可选路线 B（局域网自动发现 + VNC/TightVNC over SSH）、应用签名公证

## 安全与隐私

- 屏幕会话由 RustDesk 处理（加密；默认走其公共中继，可自建中继服务器完全自控）。
- 传文件走 SSH 密钥，不经过云盘；真实目标配置只存在各机器本机并被 git 忽略。
- 仓库内不包含任何真实 IP、用户名、主机名、公钥或个人目录。

## 许可证

[MIT](LICENSE)
