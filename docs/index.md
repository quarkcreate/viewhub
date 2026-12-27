# ViewHub — Remote Assistance, Made Simple

**English** | [简体中文](zh/)

Free, open-source (MIT) remote assistance for Mac and Windows. Share your screen, connect to a partner's screen, or send files directly — no cloud account, no subscriptions.

## How it works

```
Share Screen  ──►  RustDesk (free, open source)  ──►  partner enters your ID + password and sees/controls your screen
Connect       ──►  enter partner ID  ──►  RustDesk asks for their password  ──►  view & control their screen
Send Files    ──►  Tailscale / LAN + SSH key + scp/sftp  ──►  SHA-256 verified on both sides (advanced)
```

## One-line install

**macOS** (Apple Silicon):

```sh
curl -fsSL https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install.sh | bash
```

**Windows** (PowerShell, installs the ViewHub shell + desktop shortcut; needs PowerShell 7):

```powershell
irm https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install-windows.ps1 | iex
```

### Screen sharing in 3 steps

1. Install ViewHub on both Macs / Windows PCs.
2. On the computer to be viewed: open **ViewHub → Share Screen**. If RustDesk is missing, ViewHub installs it automatically. Click **Open RustDesk**, then tell your partner the **ID** and **temporary password** shown in RustDesk's window.
3. On the other computer: **ViewHub → Connect**, enter the ID, and type the password when asked. Done.

No IP addresses, no config files, no SSH knowledge needed for screen sharing.

### Direct file transfer (advanced)

For power users who want file-only transfer over your own SSH keys:

1. Install Tailscale on both machines (or be on the same LAN).
2. On the sending Mac: `ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519` (if you don't have a key).
3. Open **Setup** in ViewHub and run the generated one-time script on the target Mac or Windows PC.
4. Fill in `targets` in `~/Library/Application Support/ViewHub/config.json` (see `config.example.json`).
5. **Send Files** → drag files/folders → **Send**. Every file is verified with SHA-256.

## Configuration (`config.json`)

Location: `~/Library/Application Support/ViewHub/config.json` (macOS). The app can generate a template from the empty state.

```json
{
  "language": "system",
  "destByTarget": {},
  "targets": [
    {
      "id": "win-pc",
      "name": "Windows PC",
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

| Field | Meaning |
|---|---|
| `language` | `"system"` (default), `"en"`, or `"zh"` |
| `id` | Unique target id used by the CLI |
| `name` / `shortName` | Display name / short name |
| `os` | `"windows"` or `"mac"` |
| `user` | Login user on the target |
| `endpoints` | Addresses tried in order (Tailscale IP, LAN IP, `.local` hostname) |
| `keyPath` | Local SSH private key |
| `home` | Target home directory (posix style) |
| `defaultDest` / `presets` | Default folder / Presets menu |
| `hideOnHostPrefix` (optional) | Hide this target when the local hostname starts with this prefix |

## FAQ

- **RustDesk vs. ViewHub**: RustDesk is the free, open-source engine that does the heavy lifting for screen sharing/control. ViewHub wraps it in a minimal two-button experience and keeps an optional, self-hosted SSH file-transfer mode.
- **Is it free?** Yes — MIT license, no paid tiers. RustDesk's public relay is free; you can self-host a relay later for full control.
- **Where is my data?** Screen sessions go through RustDesk (encrypted). File transfer goes directly over SSH between your machines. No real IPs, usernames or keys live in this repository.
- **Language**: English by default; choose 简体中文 / English / Follow System from the globe menu in the app header (or set `language` in config).

## Roadmap

- **v0.1** Open-source scaffold, config-driven targets, CI, docs
- **v0.2** ViewHub home (Share Screen / Connect / Send Files), RustDesk engine, bilingual UI
- **v0.3 (current)** One-line installers (macOS + Windows), Windows ViewHub shell (Share Screen / Connect / Send Files), bilingual Windows UI
- **v0.4** Deeper RustDesk integration, optional self-hosted relay, optional VNC/TightVNC over SSH route, signing & notarization
