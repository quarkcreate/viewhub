#!/bin/bash
# ViewHub one-line installer for macOS
#   curl -fsSL https://raw.githubusercontent.com/quarkcreate/viewhub/main/scripts/install.sh | bash
# Env: VIEWHUB_INSTALL_DIR (default /Applications), VIEWHUB_NO_OPEN=1, VIEWHUB_REPO
set -euo pipefail

REPO="${VIEWHUB_REPO:-quarkcreate/viewhub}"
ARCH="$(uname -m)"
DEST="${VIEWHUB_INSTALL_DIR:-/Applications}"
APP="$DEST/ViewHub.app"
say() { printf '%s\n' "$*"; }

say "ViewHub installer (macOS $ARCH)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "→ Looking up the latest release…"
REL_JSON="$(curl -fsSL -H 'User-Agent: ViewHub-Installer' \
  "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null || true)"

get_url() {
  printf '%s' "$REL_JSON" \
    | grep -o '"browser_download_url": *"[^"]*"' \
    | sed -E 's/.*"(https[^"]*)"/\1/' \
    | grep -E "$1" | head -1 || true
}
APP_URL="$(get_url "ViewHub-macos-${ARCH}\\.zip$")"
CLI_URL="$(get_url "viewhub-cli-macos-${ARCH}$")"

if [ -z "$APP_URL" ]; then
  say "❌ No prebuilt release for macOS $ARCH was found in $REPO."
  say "   You can build from source instead (needs Xcode Command Line Tools):"
  say "   git clone https://github.com/$REPO.git && cd viewhub && ./build.sh --install"
  exit 1
fi

say "→ Downloading ViewHub.app…"
curl -fsSL -H 'User-Agent: ViewHub-Installer' -o "$TMP/ViewHub.zip" "$APP_URL"
mkdir -p "$TMP/app"
ditto -x -k "$TMP/ViewHub.zip" "$TMP/app"
SRC_APP="$(find "$TMP/app" -maxdepth 2 -name 'ViewHub.app' -type d | head -1)"
if [ -z "$SRC_APP" ]; then
  say "❌ ViewHub.app was not found inside the downloaded archive."
  exit 1
fi

mkdir -p "$DEST"
if [ ! -w "$DEST" ]; then
  say "❌ No write permission to $DEST. Rerun with sudo, or set VIEWHUB_INSTALL_DIR=~/Applications"
  exit 1
fi
say "→ Installing to ${APP}…"
rm -rf "$APP"
cp -R "$SRC_APP" "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

say "→ Installing command-line tool…"
mkdir -p "$HOME/bin"
if [ -n "$CLI_URL" ]; then
  curl -fsSL -H 'User-Agent: ViewHub-Installer' -o "$HOME/bin/viewhub" "$CLI_URL"
  chmod +x "$HOME/bin/viewhub"
else
  ln -sf "$APP/Contents/MacOS/viewhub-cli" "$HOME/bin/viewhub"
fi
ln -sf "$HOME/bin/viewhub" "$HOME/bin/chuanfile" 2>/dev/null || true

if [ -d "$HOME/Desktop" ] && [ ! -e "$HOME/Desktop/ViewHub" ] && [ "$DEST" = "/Applications" ]; then
  osascript -e "tell application \"Finder\" to make new alias file at (POSIX file \"$HOME/Desktop\") to (POSIX file \"$APP\")" >/dev/null 2>&1 \
    || ln -sf "$APP" "$HOME/Desktop/ViewHub.app" 2>/dev/null || true
fi

say "✅ ViewHub installed: $APP"
say "   CLI: $HOME/bin/viewhub (add 'export PATH=\"\$HOME/bin:\$PATH\"' to ~/.zshrc if needed)"
say "   Open ViewHub → Share Screen (auto-installs RustDesk) or Connect."

if [ "${VIEWHUB_NO_OPEN:-0}" != "1" ]; then
  open -a "$APP" >/dev/null 2>&1 || true
fi
