# ViewHub

**English** | [简体中文](README.zh-CN.md)

Free, open-source (MIT) remote assistance for Mac and Windows: **share your screen, connect to a partner's screen, or send files** — no cloud account, no subscriptions.

> **v0.2 (current):** Simple remote screen sharing/control powered by [RustDesk](https://rustdesk.com/) (free, open source) wrapped in a minimal two-button app. Direct SSH file transfer is kept as an advanced mode.

## Features

- **Share Screen** — one click to open RustDesk and share this Mac (view-only or full control). Installs RustDesk automatically if missing.
- **Connect** — enter your partner's ID to view and control their screen.
- **Send Files (advanced)** — native SwiftUI drag-and-drop file/folder transfer over Tailscale/LAN + SSH keys, with end-to-end **SHA-256 verification** on both sides.
- **English by default, 简体中文 included** — language follows the system, or switch manually in the app / `config.json` (`"language": "system" | "en" | "zh"`).
- **Windows companion** — `windows/MacSend.ps1` provides the same drag-and-drop SSH file transfer ("Send to Mac", PowerShell 7).

## Repository layout

```
Sources/       macOS app + CLI (Swift): Core.swift (SSH transfer), Remote.swift (RustDesk engine), UI.swift, CLIMain.swift
setup/         One-time authorization scripts for target Macs / Windows PCs
windows/       Windows companion: MacSend.ps1 (file transfer) + config example
docs/          GitHub Pages documentation (English + Chinese)
tools/         Icon generator
build.sh       One-command build (app + CLI)
config.example.json   Client config example
```

## One-line install

**macOS** (Apple Silicon, macOS 13+):

```sh
curl -fsSL https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install.sh | bash
```

**Windows** (PowerShell 5+; installs the ViewHub shell + desktop shortcut, requires PowerShell 7):

```powershell
irm https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install-windows.ps1 | iex
```

The installers download the latest [Release](https://github.com/quarkcreate/viewhub/releases). Screen sharing needs no further setup — viewhub installs RustDesk on first use.

### Build from source (macOS)

Requirements: macOS 13+, Xcode Command Line Tools.

```sh
./build.sh            # build to build/ (ViewHub.app + viewhub-cli)
./build.sh --install  # also install to /Applications, create desktop alias and ~/bin/viewhub
```

> The locally built app is ad-hoc signed. On first launch, right-click → Open, or run `xattr -dr com.apple.quarantine /Applications/ViewHub.app`.

### Screen sharing (no setup needed)

1. Open **ViewHub**.
2. **Share Screen**: if RustDesk is not installed, click *Install RustDesk* (downloads the official release). Then click *Open RustDesk — Share This Screen* and tell your partner the ID and temporary password shown in RustDesk's window.
3. On the other computer: **Connect** → enter the partner ID → enter the password when RustDesk asks.

### Send Files (advanced, SSH)

1. Install [Tailscale](https://tailscale.com/) on both machines (or use the same LAN).
2. Generate a key on the sending Mac if needed: `ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519`.
3. Authorize this Mac on the target: open **Setup** in the app and run the generated script on the target Mac / Windows PC (see `setup/`).
4. Configure targets in `~/Library/Application Support/ViewHub/config.json` (copy `config.example.json` or click *Edit config.json* in the app).
5. Drag files/folders into the Send Files screen and click **Send**.

CLI:

```sh
viewhub-cli status
viewhub-cli send <target-id> <folder> <local paths>...
```

## Roadmap

- **v0.1** Open-source scaffold: config-driven targets, generic setup scripts, MIT, CI, docs site
- **v0.2** ViewHub rebrand: minimal remote-assistance home, RustDesk engine (route A), English/Chinese switch
- **v0.3 (current)** One-line installers for macOS / Windows, Windows ViewHub shell (`windows/ViewHub.ps1`: Share Screen / Connect / Send Files), bilingual Windows UI
- **v0.4** Deeper RustDesk integration (show ID/password in-app where possible), optional self-hosted relay, optional route B: LAN auto-discovery + VNC/TightVNC over SSH, signing & notarization

## Security & privacy

- Screen sessions are handled by RustDesk (encrypted; public relay by default — self-host for full control).
- File transfer uses SSH keys; no cloud storage; real target configs stay on your own machines and are git-ignored.
- No real IPs, usernames, hostnames, keys or personal paths are stored in this repository.

## License

[MIT](LICENSE)
