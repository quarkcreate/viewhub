# ViewHub —— 简单好用的远程协助

[English](../) | **简体中文**

免费、开源（MIT）的 Mac / Windows 远程协助小工具：共享屏幕、连接对方屏幕，或直接传文件 —— 不需要云盘账号，没有付费订阅。

## 工作方式

```
共享屏幕  ──►  RustDesk（免费开源）  ──►  对方输入本机 ID + 密码即可看到/控制你的屏幕
连接屏幕  ──►  输入对方 ID  ──►  RustDesk 提示输入对方密码  ──►  查看并控制对方屏幕
传文件    ──►  Tailscale / 局域网 + SSH 密钥 + scp/sftp  ──►  两端 SHA-256 校验（进阶）
```

## 一行命令安装

**macOS**（Apple Silicon）：

```sh
curl -fsSL https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install.sh | bash
```

**Windows**（PowerShell；安装 ViewHub 外壳并建桌面快捷方式，运行需要 PowerShell 7）：

```powershell
irm https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install-windows.ps1 | iex
```

### 屏幕共享三步走

1. 两台电脑（Mac 或 Windows）各装好 ViewHub。
2. 被看的那台：打开 **ViewHub → 共享屏幕**。没装 RustDesk 时 ViewHub 会自动下载安装；点 **打开 RustDesk**，把 RustDesk 窗口里显示的 **ID** 和 **临时密码** 告诉对方。
3. 主控的那台：**ViewHub → 连接屏幕**，输入 ID，按提示输入密码，连接完成。

屏幕共享不需要知道 IP、不用改配置文件、不用懂 SSH。

### 直连传文件（进阶）

给想完全走自己 SSH 通道的用户：

1. 两台机器装好 Tailscale（同一局域网可省略）。
2. 发送端生成钥匙：`ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519`。
3. 在 App 里打开「配置帮助」，在目标 Mac / Windows 上运行生成的脚本一次。
4. 在 `~/Library/Application Support/ViewHub/config.json` 填写 `targets`（参考 `config.example.json`）。
5. 进入「传文件」→ 拖入文件/文件夹 → 发送，每个文件自动 SHA-256 校验。

## 配置文件

路径：`~/Library/Application Support/ViewHub/config.json`（macOS）。空状态页面可一键生成模板。

```json
{
  "language": "system",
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

| 字段 | 含义 |
|---|---|
| `language` | `"system"`（默认）/ `"en"` / `"zh"` |
| `id` | 唯一标识，CLI 里用 |
| `name` / `shortName` | 界面显示名 / 短名 |
| `os` | `"windows"` 或 `"mac"` |
| `user` | 目标机登录用户名 |
| `endpoints` | 依次尝试的地址（Tailscale IP、局域网 IP、`.local` 主机名） |
| `keyPath` | 本机 SSH 私钥路径 |
| `home` | 目标机主目录 |
| `defaultDest` / `presets` | 默认目标文件夹 / 常用位置 |
| `hideOnHostPrefix`（可选） | 本机主机名以此开头时隐藏该目标 |

## 常见问题

- **RustDesk 和 ViewHub 是什么关系？** 屏幕共享/控制由免费开源的 RustDesk 负责；ViewHub 把它包装成两个大按钮的极简体验，并保留可选的 SSH 直连传文件。
- **免费吗？** 免费，MIT 协议，没有付费档。RustDesk 公共中继免费；以后可自建中继。
- **隐私？** 屏幕会话经 RustDesk 加密传输；传文件只走两台电脑间的 SSH。仓库里不含任何真实 IP、用户名、密钥。
- **语言**：默认英文；可在 App 右上角地球菜单切换「简体中文 / English / 跟随系统」，或改配置里的 `language`。

## 路线图

- **v0.1** 开源打底、配置驱动目标机、CI、文档
- **v0.2** ViewHub 首页（共享屏幕 / 连接屏幕 / 传文件）、RustDesk 引擎、中英双语
- **v0.3（当前）** 一行命令安装脚本（macOS + Windows）、Windows ViewHub 外壳（共享屏幕 / 连接屏幕 / 传文件）、Windows 双语界面
- **v0.4** 更深入的 RustDesk 集成、可选中继自建、可选 VNC/TightVNC over SSH 路线、应用签名公证
