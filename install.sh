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
#   --tarball <file>       pakai tarball lokal (unduhan dilewati bila SHA256 cocok)
#   --no-cache             paksa unduh ulang, abaikan cache
#   --exe-assoc            daftarkan .exe ke Wine Passthrough (binfmt_misc + desktop)
#
# Instalasi ulang memakai cache /var/cache/wine-passthrough bila SHA256 cocok,
# sehingga tarball 152 MB tidak perlu diunduh berkali-kali.
#
# Skrip ini hanya: mengunduh rilis resmi, memverifikasi SHA256, mengekstrak ke
# /opt/wine-patched, memberi CAP_SYS_RAWIO, dan (opsional) membuat symlink.
set -euo pipefail

URL="https://github.com/kelvinzer0/wine/releases/download/wine-passthrough-12.0-rc2.1/wine-patched.tar.gz"
SHA256="c79d507ec881c72ba3e44bd65829c93629adb54e5ebe3939f24c94c1fe3313c7"
CACHE="${WINE_PASSTHROUGH_CACHE:-/var/cache/wine-passthrough/wine-patched.tar.gz}"

if [ "$(id -u)" -ne 0 ]; then
    echo "error: harus dijalankan sebagai root (sudo bash install.sh)" >&2
    exit 1
fi

REMOVE_DISTRO_WINE=0
LINK=0
NO_CACHE=0
EXE_ASSOC=0
TARBALL=""
while [ $# -gt 0 ]; do
    case "$1" in
        --remove-distro-wine) REMOVE_DISTRO_WINE=1 ;;
        --link) LINK=1 ;;
        --no-cache) NO_CACHE=1 ;;
        --exe-assoc) EXE_ASSOC=1 ;;
        --tarball)
            shift
            if [ -z "${1:-}" ]; then echo "error: --tarball butuh path file" >&2; exit 1; fi
            TARBALL="$1"
            ;;
        *) echo "error: opsi tidak dikenal: $1" >&2; exit 1 ;;
    esac
    shift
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

# Pilih sumber tarball: --tarball > cache (kecuali --no-cache). Lewati unduhan
# hanya jika SHA256-nya benar-benar cocok dengan rilis ini.
SRC=""
if [ -n "$TARBALL" ]; then
    if [ ! -f "$TARBALL" ]; then echo "error: file tidak ditemukan: $TARBALL" >&2; exit 1; fi
    SRC="$TARBALL"
elif [ "$NO_CACHE" -eq 0 ] && [ -f "$CACHE" ]; then
    SRC="$CACHE"
fi

if [ -n "$SRC" ] && echo "$SHA256  $SRC" | sha256sum -c - >/dev/null 2>&1; then
    echo "==> Memakai tarball yang sudah ada: $SRC"
    echo "    SHA256 cocok, unduhan dilewati."
else
    if [ -n "$SRC" ]; then
        echo "peringatan: $SRC ada tetapi SHA256 tidak cocok. Mengunduh ulang."
    fi
    echo "==> Mengunduh $URL"
    curl --proto '=https' --tlsv1.2 -fL "$URL" -o "$tmp/wine-patched.tar.gz"

    echo "==> Memeriksa SHA256 unduhan"
    echo "$SHA256  $tmp/wine-patched.tar.gz" | sha256sum -c -

    if [ "$NO_CACHE" -eq 0 ]; then
        mkdir -p "$(dirname "$CACHE")"
        mv "$tmp/wine-patched.tar.gz" "$CACHE"
        SRC="$CACHE"
        echo "==> Tersimpan di cache: $CACHE"
    else
        SRC="$tmp/wine-patched.tar.gz"
    fi
fi

echo "==> Memasang ke /opt/wine-patched (terisolasi, tidak menyentuh /usr/bin/wine)"
tar -xzf "$SRC" -C /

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

if [ "$EXE_ASSOC" -eq 1 ]; then
    echo "==> Mendaftarkan file .exe ke Wine Passthrough (binfmt_misc + desktop)"

    # Registrasi lama dari paket wine distro bisa tertinggal dan menunjuk ke
    # interpreter yang sudah tidak ada. Bersihkan hanya bila memang rusak.
    if [ -e /proc/sys/fs/binfmt_misc/DOSWin ] && \
       grep -q 'interpreter /usr/bin/wine$' /proc/sys/fs/binfmt_misc/DOSWin 2>/dev/null; then
        echo "    Menghapus registrasi lama 'DOSWin' yang menunjuk ke /usr/bin/wine (tidak ada)..."
        echo -1 > /proc/sys/fs/binfmt_misc/DOSWin || true
    fi

    mkdir -p /etc/binfmt.d
    # Magic ditulis literal ("MZ"), bukan hex; tanpa flag P karena sebagian
    # kernel menolaknya (EINVAL). Wine tetap menerima path .exe sebagai argumen.
    printf ':wine-passthrough:M::MZ::%s:\n' "/opt/wine-patched/bin/wine" > /etc/binfmt.d/wine-passthrough.conf
    systemctl restart systemd-binfmt.service 2>/dev/null || true
    if [ -e /proc/sys/fs/binfmt_misc/wine-passthrough ]; then
        echo "    binfmt: OK (.exe dieksekusi lewat /opt/wine-patched/bin/wine)"
    else
        echo "    peringatan: binfmt belum aktif (butuh binfmt_misc + systemd-binfmt)"
    fi

    cat > /usr/local/bin/wine-passthrough <<'WRAPPER'
#!/usr/bin/env bash
# Launcher Wine Passthrough untuk file manager.
# WINEPREFIX dipilih dari /etc/wine-passthrough/prefixes.conf berdasarkan nama
# .exe (kecuali sudah diset di environment). WINEARCH default win64.
# Menjalankan sebagai root bila sudo tanpa password tersedia (dibutuhkan tool
# hardware: raw disk / SATA-ATA passthrough), jika tidak sebagai user biasa.
WINE=/opt/wine-patched/bin/wine
CONF=/etc/wine-passthrough/prefixes.conf

resolve_prefix() {
    local exe="${1,,}" pat pfx def=""
    [ -r "$CONF" ] || { echo "/root/.wine"; return; }
    while IFS='=' read -r pat pfx; do
        pat="${pat%%#*}"; pat="${pat//[[:space:]]/}"
        pfx="${pfx//[[:space:]]/}"
        [ -z "$pat" ] && continue
        if [ "$pat" = "default" ]; then def="$pfx"; continue; fi
        case "$exe" in ${pat,,}) echo "$pfx"; return ;; esac
    done < "$CONF"
    echo "${def:-/root/.wine}"
}

exe=$(basename -- "${1:-}")
export WINEPREFIX="${WINEPREFIX:-$(resolve_prefix "$exe")}"
export WINEARCH="${WINEARCH:-win64}"

if [ "$(id -u)" -eq 0 ]; then exec "$WINE" "$@"; fi
if sudo -n true 2>/dev/null; then
    envargs=(WINEPREFIX="$WINEPREFIX" WINEARCH="$WINEARCH")
    for v in DISPLAY WAYLAND_DISPLAY XAUTHORITY; do
        val="${!v:-}"
        [ -n "$val" ] && envargs+=("$v=$val")
    done
    exec sudo -n env "${envargs[@]}" "$WINE" "$@"
fi
exec "$WINE" "$@"
WRAPPER
    chmod 755 /usr/local/bin/wine-passthrough

    mkdir -p /etc/wine-passthrough
    if [ ! -f /etc/wine-passthrough/prefixes.conf ]; then
        {
            echo "# Pola nama file .exe (glob, tidak peka huruf besar/kecil) = WINEPREFIX"
            [ -d /root/rufus-prefix ]  && echo "rufus*.exe=/root/rufus-prefix"
            [ -d /root/mptool-prefix ] && echo "*mptool*.exe=/root/mptool-prefix"
            echo "default=/root/.wine"
        } > /etc/wine-passthrough/prefixes.conf
    fi

    cat > /usr/share/applications/wine-passthrough.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Wine Passthrough
Comment=Jalankan aplikasi Windows dengan Wine Passthrough
Exec=/usr/local/bin/wine-passthrough %f
MimeType=application/x-ms-dos-executable;application/x-msdownload;application/vnd.microsoft.portable-executable;
Terminal=false
Categories=System;
EOF
    update-desktop-database /usr/share/applications 2>/dev/null || true
    for mime in application/x-ms-dos-executable application/x-msdownload application/vnd.microsoft.portable-executable; do
        xdg-mime default wine-passthrough.desktop "$mime" 2>/dev/null || true
        if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
            sudo -u "$SUDO_USER" xdg-mime default wine-passthrough.desktop "$mime" 2>/dev/null || true
        fi
    done
    echo "    desktop: wine-passthrough.desktop terpasang untuk file manager"
    echo "    catatan: prefix dipilih dari /etc/wine-passthrough/prefixes.conf (default /root/.wine)."
else
    if [ -e /proc/sys/fs/binfmt_misc/DOSWin ] && \
       grep -q 'interpreter /usr/bin/wine$' /proc/sys/fs/binfmt_misc/DOSWin 2>/dev/null; then
        echo "catatan: registrasi binfmt lama 'DOSWin' menunjuk ke /usr/bin/wine yang sudah tidak ada."
        echo "         Jalankan ulang dengan --exe-assoc untuk memperbaikinya."
    fi
fi

echo ""
echo "Selesai. Langkah berikutnya:"
echo "  xhost +SI:localuser:root   # sekali per boot, untuk GUI root"
echo "  sudo env WINEPREFIX=/root/rufus-prefix WINEARCH=win64 /opt/wine-patched/bin/wineboot --init"
echo "  sudo env DISPLAY=:0 WINEPREFIX=/root/rufus-prefix WINEARCH=win64 /opt/wine-patched/bin/wine /path/ke/rufus.exe"
echo "Selalu identifikasi drive target dari serial sebelum START/produksi."
echo "Prefix lama: salinan driver di dalam prefix tidak ikut terupdate otomatis."
echo "  Refresh dengan: sudo env WINEPREFIX=/path/prefix /opt/wine-patched/bin/wineboot --update"
