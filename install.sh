#!/usr/bin/env bash
# Wine Passthrough installer (Arch-based Linux).
# Usage: curl -fsSL https://kelvinzer0.github.io/wine-passthrough/install.sh | sudo bash
set -euo pipefail

URL="https://github.com/kelvinzer0/wine/releases/download/wine-passthrough-12.0-rc2.1/wine-patched.tar.gz"

if [ "$(id -u)" -ne 0 ]; then
    echo "error: harus dijalankan sebagai root (sudo bash install.sh)" >&2
    exit 1
fi

# Distro Wine and this build report the same version string, so a
# distro install makes `wine` ambiguous. Remove it if present;
# the patched build (installed below) replaces it.
if command -v pacman >/dev/null 2>&1 && pacman -Q wine >/dev/null 2>&1; then
    echo "==> Menghapus distro wine agar tidak bentrok..."
    pacman -R --noconfirm wine || true
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "==> Mengunduh $URL"
curl -fL "$URL" -o "$tmp/wine-patched.tar.gz"

echo "==> Memasang ke /opt/wine-patched"
tar -xzf "$tmp/wine-patched.tar.gz" -C /

echo "==> CAP_SYS_RAWIO untuk SG_IO pass-through"
setcap cap_sys_rawio+eip /opt/wine-patched/bin/wine /opt/wine-patched/bin/wineserver

echo "==> Menautkan /usr/local/bin/wine{,server}"
ln -sf /opt/wine-patched/bin/wine /usr/local/bin/wine
ln -sf /opt/wine-patched/bin/wineserver /usr/local/bin/wineserver

echo ""
echo "Selesai. Langkah berikutnya:"
echo "  xhost +SI:localuser:root   # sekali per boot, untuk GUI root"
echo "  sudo env WINEPREFIX=/root/rufus-prefix WINEARCH=win64 /opt/wine-patched/bin/wineboot --init"
echo "  sudo env DISPLAY=:0 WINEPREFIX=/root/rufus-prefix WINEARCH=win64 /opt/wine-patched/bin/wine /path/ke/rufus.exe"
echo "Selalu identifikasi drive target dari serial sebelum START/produksi."
