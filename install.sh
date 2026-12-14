#!/usr/bin/env bash
# Wine Passthrough installer (Arch-based Linux).
#
# Cara pakai yang disarankan (audit dulu):
#   curl -fsSLO https://kelvinzer0.github.io/wine-passthrough/install.sh
#   less install.sh
#   sudo bash install.sh
#
# Opsi:
#   --remove-distro-wine   hapus paket wine bawaan distro (default: TIDAK dihapus)
#   --link                 buat symlink /usr/local/bin/wine{,server} (default: tidak)
#
# Skrip ini hanya: mengunduh rilis resmi, memverifikasi SHA256, mengekstrak ke
# /opt/wine-patched, memberi CAP_SYS_RAWIO, dan (opsional) membuat symlink.
set -euo pipefail

URL="https://github.com/kelvinzer0/wine/releases/download/wine-passthrough-12.0-rc2.1/wine-patched.tar.gz"
SHA256="c79d507ec881c72ba3e44bd65829c93629adb54e5ebe3939f24c94c1fe3313c7"

if [ "$(id -u)" -ne 0 ]; then
    echo "error: harus dijalankan sebagai root (sudo bash install.sh)" >&2
    exit 1
fi

REMOVE_DISTRO_WINE=0
LINK=0
for arg in "$@"; do
    case "$arg" in
        --remove-distro-wine) REMOVE_DISTRO_WINE=1 ;;
        --link) LINK=1 ;;
        *) echo "error: opsi tidak dikenal: $arg" >&2; exit 1 ;;
    esac
done

# Distro Wine and this build report the same version string (12.0-rc2),
# so a plain `wine` can be ambiguous. But deleting packages from someone
# else's system is not this script's call: warn, and only remove when
# explicitly asked with --remove-distro-wine.
if command -v pacman >/dev/null 2>&1 && pacman -Q wine >/dev/null 2>&1; then
    if [ "$REMOVE_DISTRO_WINE" -eq 1 ]; then
        echo "==> Menghapus distro wine (diminta lewat --remove-distro-wine)..."
        pacman -R --noconfirm wine || true
    else
        echo "peringatan: paket wine distro masih terpasang dan melaporkan versi yang sama (12.0-rc2)."
        echo "             'wine' polos bisa menunjuk ke versi distro. Selalu pakai"
        echo "             /opt/wine-patched/bin/wine, atau jalankan ulang dengan"
        echo "             --remove-distro-wine jika kamu memang ingin menghapusnya."
    fi
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "==> Mengunduh $URL"
curl --proto '=https' --tlsv1.2 -fL "$URL" -o "$tmp/wine-patched.tar.gz"

echo "==> Memeriksa SHA256 unduhan"
echo "$SHA256  $tmp/wine-patched.tar.gz" | sha256sum -c -

echo "==> Memasang ke /opt/wine-patched (terisolasi, tidak menyentuh /usr/bin/wine)"
tar -xzf "$tmp/wine-patched.tar.gz" -C /

echo "==> CAP_SYS_RAWIO untuk SG_IO pass-through"
# Resolve symlinks: setcap only accepts regular files. Wine's bin/ entries
# can be symlinks depending on how the build was packaged.
for f in /opt/wine-patched/bin/wine /opt/wine-patched/bin/wineserver; do
    real=$(readlink -f "$f")
    setcap cap_sys_rawio+eip "$real" 2>/dev/null || setcap cap_sys_rawio+eip "$real" || true
done
getcap /opt/wine-patched/bin/wine /opt/wine-patched/bin/wineserver || true
if ! getcap /opt/wine-patched/bin/wine 2>/dev/null | grep -q cap_sys_rawio; then
    echo "error: gagal memberi CAP_SYS_RAWIO pada /opt/wine-patched/bin/wine" >&2
    echo "       coba ulangi: sudo setcap cap_sys_rawio+eip $(readlink -f /opt/wine-patched/bin/wine)" >&2
    exit 1
fi

if [ "$LINK" -eq 1 ]; then
    echo "==> Menautkan /usr/local/bin/wine{,server} (diminta lewat --link)"
    ln -sf /opt/wine-patched/bin/wine /usr/local/bin/wine
    ln -sf /opt/wine-patched/bin/wineserver /usr/local/bin/wineserver
else
    echo "==> Symlink dilewati. Tambahkan sendiri bila mau, misalnya:"
    echo "    alias wine=/opt/wine-patched/bin/wine"
fi

echo ""
echo "Selesai. Langkah berikutnya:"
echo "  xhost +SI:localuser:root   # sekali per boot, untuk GUI root"
echo "  sudo env WINEPREFIX=/root/rufus-prefix WINEARCH=win64 /opt/wine-patched/bin/wineboot --init"
echo "  sudo env DISPLAY=:0 WINEPREFIX=/root/rufus-prefix WINEARCH=win64 /opt/wine-patched/bin/wine /path/ke/rufus.exe"
echo "Selalu identifikasi drive target dari serial sebelum START/produksi."
