#!/usr/bin/env bash
# Wine Passthrough installer (Arch-based Linux).
#
# Cara pakai tercepat:
#   curl -fsSL https://kelvinzer0.github.io/wine-passthrough/install.sh | sudo bash
# Audit dulu (opsional): curl -fsSLO <url di atas>, less install.sh, sudo bash install.sh
#
# Opsi:
#   --remove-distro-wine   hapus paket wine bawaan distro (default: TIDAK dihapus)
#   --no-link              jangan buat symlink /usr/local/bin/wine{,server} (default: dibuat)
#   --tarball <file>       pakai tarball lokal (unduhan dilewati bila SHA256 cocok)
#   --no-cache             paksa unduh ulang, abaikan cache
#   --exe-assoc            daftarkan .exe ke Wine Passthrough (default; double-click langsung jalan)
#   --no-exe-assoc         jangan daftarkan .exe / jangan pasang helper shortcut
#   --shortcuts            seperti --exe-assoc, plus buat entri app list untuk
#                          setiap .exe di ~/Downloads dan ~/Desktop pengguna
#   --sync-shortcuts       seperti --exe-assoc, plus sinkronkan shortcut .lnk
#                          installer (Desktop/Start Menu Windows di dalam
#                          prefix) menjadi entri app list Linux
#
# Instalasi ulang memakai cache /var/cache/wine-passthrough bila SHA256 cocok,
# sehingga tarball rilis tidak perlu diunduh berkali-kali.
#
# Skrip ini hanya: mengunduh rilis resmi, memverifikasi SHA256, mengekstrak ke
# /opt/wine-patched, memberi CAP_SYS_RAWIO, dan (opsional) membuat symlink.
set -euo pipefail

URL="https://github.com/kelvinzer0/wine/releases/download/wine-passthrough-12.0-rc2.2/wine-patched.tar.gz"
SHA256="fd4343dd0c742af93f3967df297c1b687c583e7b3064e4052576160e29043d53"
CACHE="${WINE_PASSTHROUGH_CACHE:-/var/cache/wine-passthrough/wine-patched.tar.gz}"

if [ "$(id -u)" -ne 0 ]; then
    # Re-exec dengan sudo bila dijalankan dari file (bukan stdin).
    if [ -f "$0" ] && command -v sudo >/dev/null 2>&1; then
        echo "==> Menjalankan ulang dengan sudo..."
        exec sudo bash "$0" "$@"
    fi
    echo "error: harus dijalankan sebagai root (sudo bash install.sh)" >&2
    exit 1
fi

REMOVE_DISTRO_WINE=0
LINK=1
NO_CACHE=0
EXE_ASSOC=1
SHORTCUTS=0
SYNC_SHORTCUTS=0
TARBALL=""
while [ $# -gt 0 ]; do
    case "$1" in
        --remove-distro-wine) REMOVE_DISTRO_WINE=1 ;;
        --link) LINK=1 ;;
        --no-link) LINK=0 ;;
        --no-cache) NO_CACHE=1 ;;
        --exe-assoc) EXE_ASSOC=1 ;;
        --no-exe-assoc) EXE_ASSOC=0 ;;
        --shortcuts) EXE_ASSOC=1; SHORTCUTS=1 ;;
        --sync-shortcuts) EXE_ASSOC=1; SYNC_SHORTCUTS=1 ;;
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
# Launcher Wine Passthrough untuk file manager dan app list.
# WINEPREFIX dipilih dari /etc/wine-passthrough/prefixes.conf berdasarkan nama
# .exe (kecuali sudah diset di environment). WINEARCH default win64.
# Menjalankan sebagai root bila sudo tanpa password tersedia (dibutuhkan tool
# hardware: raw disk / SATA-ATA passthrough), jika tidak sebagai user biasa.
# Setiap peluncuran juga menyinkronkan shortcut installer (.lnk di Desktop/
# Start Menu Windows dalam prefix) ke app list Linux sebelum dan sesudah
# aplikasi jalan: shortcut baru langsung muncul, yang sudah di-uninstall
# langsung hilang. Set WINE_PASSTHROUGH_NO_SYNC=1 untuk melewati ini.
WINE=/opt/wine-patched/bin/wine
CONF=/etc/wine-passthrough/prefixes.conf
SYNC=/usr/local/bin/wine-passthrough-sync-shortcuts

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

target_apps_dir() {
    local u="${SUDO_USER:-$(id -un)}" h
    h=$(getent passwd "$u" | cut -d: -f6)
    [ -z "$h" ] && h="$HOME"
    echo "$h/.local/share/applications"
}

sync_shortcuts() {
    [ "${WINE_PASSTHROUGH_NO_SYNC:-}" = "1" ] && return 0
    [ -x "$SYNC" ] || return 0
    "$@" >/dev/null 2>&1 || true
}

exe=$(basename -- "${1:-}")
export WINEPREFIX="${WINEPREFIX:-$(resolve_prefix "$exe")}"
export WINEARCH="${WINEARCH:-win64}"
APPS_DIR=$(target_apps_dir)

if [ "$(id -u)" -eq 0 ]; then
    sync_shortcuts "$SYNC" --apps-dir "$APPS_DIR" --desktop
    "$WINE" "$@"; rc=$?
    sync_shortcuts "$SYNC" --apps-dir "$APPS_DIR" --desktop
    exit $rc
fi
if sudo -n true 2>/dev/null; then
    sync_shortcuts sudo -n "$SYNC" --apps-dir "$APPS_DIR" --desktop
    envargs=(WINEPREFIX="$WINEPREFIX" WINEARCH="$WINEARCH")
    for v in DISPLAY WAYLAND_DISPLAY XAUTHORITY XDG_RUNTIME_DIR PULSE_SERVER PULSE_COOKIE; do
        val="${!v:-}"
        [ -n "$val" ] && envargs+=("$v=$val")
    done
    sudo -n env "${envargs[@]}" "$WINE" "$@"; rc=$?
    sync_shortcuts sudo -n "$SYNC" --apps-dir "$APPS_DIR" --desktop
    exit $rc
fi
sync_shortcuts "$SYNC" --apps-dir "$APPS_DIR" --desktop
"$WINE" "$@"; rc=$?
sync_shortcuts "$SYNC" --apps-dir "$APPS_DIR" --desktop
exit $rc

WRAPPER
    chmod 755 /usr/local/bin/wine-passthrough

    # Pembuat entri app list per aplikasi: desktop environments (GNOME/KDE)
    # menampilkan ~/.local/share/applications/*.desktop di daftar aplikasi
    # standar. Wine sendiri hanya membuat entri dari shortcut Start Menu
    # di dalam prefix (winemenubuilder), yang tidak dimiliki exe portable
    # seperti Rufus/GPU-Z -- jadi kita buat langsung oleh helper ini.
    cat > /usr/local/bin/wine-passthrough-shortcut <<'HELPER'
#!/usr/bin/env bash
# Buat entri app list untuk satu .exe:
#   wine-passthrough-shortcut /path/aplikasi.exe [--name "Nama"] [--icon nama/path]
set -euo pipefail
EXE="${1:-}"
NAME=""
ICON="wine"
if [ $# -gt 0 ]; then shift; fi
while [ $# -gt 0 ]; do
    case "$1" in
        --name) NAME="${2:-}"; shift 2 ;;
        --icon) ICON="${2:-wine}"; shift 2 ;;
        *) shift ;;
    esac
done
if [ -z "$EXE" ] || [ ! -f "$EXE" ]; then
    echo "usage: $0 /path/aplikasi.exe [--name Nama] [--icon nama/path]" >&2
    exit 1
fi
EXE=$(readlink -f "$EXE")
stem=$(basename "$EXE")
stem="${stem%.*}"
[ -z "$NAME" ] && NAME="$stem"
slug=$(printf '%s' "$stem" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g; s/--*/-/g; s/^-//; s/-$//')
[ -z "$slug" ] && slug="app"
apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$apps"
exec_esc=${EXE//%/%%}
name_esc=${NAME//%/%%}
cat > "$apps/wine-passthrough-$slug.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$name_esc
Exec=/usr/local/bin/wine-passthrough "$exec_esc"
Icon=$ICON
Terminal=false
Categories=System;Utility;
Comment=Jalankan $name_esc dengan Wine Passthrough
EOF
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$apps" 2>/dev/null || true
fi
echo "Shortcut terpasang: $apps/wine-passthrough-$slug.desktop"
HELPER
    chmod 755 /usr/local/bin/wine-passthrough-shortcut

    # Sinkronisasi .lnk (shortcut installer di Desktop/Start Menu Windows
    # dalam prefix) -> entri app list Linux. winemenubuilder Wine hanya
    # menangani Start Menu; folder Desktop Windows tidak ikut muncul.
    cat > /usr/local/bin/wine-passthrough-sync-shortcuts <<'PYEOF'
#!/usr/bin/env python3
"""Sinkronkan shortcut Windows (.lnk) di dalam prefix Wine ke app list Linux.

Installer program Windows sering membuat shortcut di Desktop Windows
(C:\\Users\\...\\Desktop, Public\\Desktop) dan Start Menu (ProgramData\\
...\\Start Menu\\Programs). Wine hanya mengonversi Start Menu menjadi
entri .desktop (winemenubuilder); folder Desktop tidak. Skrip ini
memindai keduanya, membaca target .lnk (MS-SHLLINK), lalu membuat
entri ~/.local/share/applications/wine-passthrough-lnk-<slug>.desktop
yang menjalankan target lewat wrapper /usr/local/bin/wine-passthrough
(prefix dipilih otomatis dari prefixes.conf). Dengan --desktop, entri
yang sama juga disalin ke ~/Desktop agar tampil sebagai ikon desktop.
"""
import os
import re
import struct
import sys
from pathlib import Path


def read_cstr(data, off, unicode_):
    if unicode_:
        end = off
        while end + 1 < len(data) and data[end:end + 2] != b"\x00\x00":
            end += 2
        return data[off:end].decode("utf-16-le", "replace"), end + 2
    end = data.find(b"\x00", off)
    if end < 0:
        end = len(data)
    return data[off:end].decode("cp1252", "replace"), end + 1


def parse_lnk(data):
    """Kembalikan (target_windows, display_name, icon_location)."""
    if len(data) < 76:
        return None, None, None
    (header_size,) = struct.unpack_from("<I", data, 0)
    if header_size != 0x4C:
        return None, None, None
    (flags,) = struct.unpack_from("<I", data, 20)
    off = 76
    if flags & 0x1:  # HasLinkTargetIDList
        (id_size,) = struct.unpack_from("<H", data, off)
        off += 2 + id_size
    local_base = None
    if flags & 0x2:  # HasLinkInfo
        li_size, _hdr_size, li_flags, _vol, base_off, _net, _suf = struct.unpack_from(
            "<IIIIIII", data, off
        )
        if li_flags & 0x1 and base_off:
            local_base, _ = read_cstr(data, off + base_off, False)
        off += li_size
    unicode_ = bool(flags & 0x80)
    fields = {}
    for bit, key in ((0x4, "name"), (0x8, "relpath"), (0x10, "workdir"), (0x20, "args"), (0x40, "icon")):
        if flags & bit:
            if off + 2 > len(data):
                break
            (count,) = struct.unpack_from("<H", data, off)
            off += 2
            if unicode_:
                fields[key] = data[off:off + count * 2].decode("utf-16-le", "replace")
                off += count * 2
            else:
                fields[key] = data[off:off + count].decode("cp1252", "replace")
                off += count
    target = local_base or fields.get("relpath")
    return target, fields.get("name"), fields.get("icon")


def _png_bytes(w, h, rows):
    """rows: list of RGBA bytearray per row (top-down). Minimal PNG writer."""
    import zlib

    def chunk(tag, payload):
        c = struct.pack(">I", len(payload)) + tag + payload
        return c + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)

    raw = b"".join(b"\x00" + bytes(r) for r in rows)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


def _dib_to_png(data):
    if len(data) < 40:
        return None
    bi_size, bi_w, bi_h2, _planes, bpp = struct.unpack_from("<IiiHH", data, 0)
    if bi_w <= 0 or bi_h2 == 0 or bi_w > 1024:
        return None
    top_down = bi_h2 < 0
    h = abs(bi_h2) // 2 if bi_h2 else 0
    xor_row = ((bi_w * bpp + 31) // 32) * 4
    mask_row = ((bi_w + 31) // 32) * 4
    palette = []
    if bpp <= 8:
        colors = 1 << bpp
        for ci in range(colors):
            o = bi_size + ci * 4
            if o + 4 <= len(data):
                palette.append((data[o + 2], data[o + 1], data[o]))
    xor_off = bi_size + len(palette) * 4
    mask_off = xor_off + xor_row * h
    rows = []
    any_alpha = False
    for y in range(h):
        src_y = y if top_down else (h - 1 - y)
        row = bytearray()
        for x in range(bi_w):
            if bpp == 32:
                o = xor_off + src_y * xor_row + x * 4
                if o + 3 >= len(data):
                    row += b"\x00\x00\x00\xff"
                    continue
                b_, g_, r_, a_ = data[o], data[o + 1], data[o + 2], data[o + 3]
                if a_:
                    any_alpha = True
                row += bytes((r_, g_, b_, a_))
            elif bpp == 24:
                o = xor_off + src_y * xor_row + x * 3
                if o + 2 >= len(data):
                    row += b"\x00\x00\x00\xff"
                    continue
                row += bytes((data[o + 2], data[o + 1], data[o], 255))
            elif bpp == 8:
                o = xor_off + src_y * xor_row + x
                if o >= len(data):
                    row += b"\x00\x00\x00\xff"
                    continue
                r_, g_, b_ = palette[data[o]] if data[o] < len(palette) else (0, 0, 0)
                row += bytes((r_, g_, b_, 255))
            elif bpp == 4:
                o = xor_off + src_y * xor_row + x // 2
                if o >= len(data):
                    row += b"\x00\x00\x00\xff"
                    continue
                idx = (data[o] >> 4) if x % 2 == 0 else (data[o] & 0xF)
                r_, g_, b_ = palette[idx] if idx < len(palette) else (0, 0, 0)
                row += bytes((r_, g_, b_, 255))
            else:
                return None
        rows.append(row)
    if bpp == 32 and not any_alpha:
        for row in rows:
            for i in range(3, len(row), 4):
                row[i] = 255
    if bpp < 32 and mask_off + mask_row * h <= len(data):
        for y in range(h):
            src_y = y if top_down else (h - 1 - y)
            for x in range(bi_w):
                mo = mask_off + src_y * mask_row + x // 8
                if mo < len(data) and (data[mo] >> (7 - (x % 8))) & 1:
                    rows[y][x * 4 + 3] = 0
    return _png_bytes(bi_w, h, rows)


def _pe_sections(data):
    if data[:2] != b"MZ" or len(data) < 0x40:
        return None, None
    (e_lfanew,) = struct.unpack_from("<I", data, 0x3C)
    if data[e_lfanew:e_lfanew + 4] != b"PE\x00\x00":
        return None, None
    coff = e_lfanew + 4
    nsec, opt_size = struct.unpack_from("<H", data, coff + 2)[0], struct.unpack_from("<H", data, coff + 16)[0]
    opt = coff + 20
    magic = struct.unpack_from("<H", data, opt)[0]
    dd_base = opt + (112 if magic == 0x20B else 96)
    secs = []
    for i in range(nsec):
        o = opt + opt_size + i * 40
        vs, va, rs, rp = struct.unpack_from("<IIII", data, o + 8)
        secs.append((va, max(vs, rs), rp, rs))
    return dd_base, secs


def _rva_off(secs, rva):
    for va, span, rp, rs in secs:
        if va <= rva < va + span:
            d = rva - va
            if d < rs:
                return rp + d
    return None


def extract_exe_icon_png(exe_path, icon_index=None):
    """PNG bytes ikon terbaik dari RT_GROUP_ICON exe, atau None."""
    try:
        data = Path(exe_path).read_bytes()
    except OSError:
        return None
    dd_base, secs = _pe_sections(data)
    if dd_base is None:
        return None
    (rsrc_rva,) = struct.unpack_from("<I", data, dd_base + 16)
    base = _rva_off(secs, rsrc_rva)
    if base is None:
        return None
    icons = {}
    groups = {}

    def walk(off, depth, path):
        if off + 16 > len(data):
            return
        named, ids = struct.unpack_from("<HH", data, off + 12)
        for i in range(min(named + ids, 4096)):
            eo = off + 16 + i * 8
            if eo + 8 > len(data):
                return
            nf, df = struct.unpack_from("<II", data, eo)
            nid = 0xFFFF_FFFF if nf & 0x8000_0000 else nf & 0x7FFF_FFFF
            if df & 0x8000_0000:
                walk(base + (df & 0x7FFF_FFFF), depth + 1, path + [nid])
            elif depth == 2 and path:
                data_rva, size = struct.unpack_from("<II", data, base + df)
                doff = _rva_off(secs, data_rva)
                if doff is None:
                    continue
                blob = data[doff:doff + size]
                if path[0] == 3:
                    icons[path[1]] = blob
                elif path[0] == 14 and len(blob) >= 6:
                    count = struct.unpack_from("<H", blob, 4)[0]
                    entries = []
                    for j in range(count):
                        o = 6 + j * 14
                        if o + 14 > len(blob):
                            break
                        w = blob[o] or 256
                        h = blob[o + 1] or 256
                        bc = struct.unpack_from("<H", blob, o + 6)[0]
                        nid2 = struct.unpack_from("<H", blob, o + 12)[0]
                        entries.append((w * h * max(bc, 1), nid2))
                    groups[path[1]] = entries

    walk(base, 0, [])
    if not icons or not groups:
        return None
    group_ids = sorted(groups)
    chosen = None
    if icon_index is not None and 0 <= icon_index < len(group_ids):
        chosen = group_ids[icon_index]
    else:
        chosen = max(group_ids, key=lambda g: max((sz for sz, _ in groups[g]), default=0))
    best_nid = max(groups[chosen], key=lambda e: e[0])[1]
    blob = icons.get(best_nid)
    if blob is None:
        return None
    if blob[:8] == b"\x89PNG\r\n\x1a\n":
        return blob
    return _dib_to_png(blob)


def win_to_unix(prefix: Path, target: str, lnk_path: Path):
    t = target.replace("\\", "/")
    m = re.match(r"^([A-Za-z]):/(.*)$", t)
    if m:
        drive = m.group(1).lower()
        rest = m.group(2)
        link = prefix / "dosdevices" / f"{drive}:"
        try:
            base = Path(os.readlink(link))
            if not base.is_absolute():
                base = (prefix / "dosdevices" / base).resolve()
        except OSError:
            base = prefix / "drive_c"
        return base / rest
    if t.startswith("//") or t.startswith("\\\\"):
        return None
    # Relative path: resolve against the .lnk location inside the prefix.
    lnk_dir_win = None
    try:
        rel = lnk_path.relative_to(prefix / "drive_c")
        lnk_dir_win = "C:/" + rel.parent.as_posix()
    except ValueError:
        return None
    import posixpath

    joined = posixpath.normpath(posixpath.join(lnk_dir_win, t))
    return win_to_unix(prefix, joined, lnk_path)


def slugify(name):
    s = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
    return s or "app"


def desktop_escape(s):
    return s.replace("%", "%%")


def scan_prefix(prefix: Path):
    found = []
    drive_c = prefix / "drive_c"
    if not drive_c.is_dir():
        return found
    patterns = [
        drive_c / "users" / "*" / "Desktop",
        drive_c / "users" / "Public" / "Desktop",
        drive_c / "ProgramData" / "Microsoft" / "Windows" / "Start Menu" / "Programs",
        drive_c / "users" / "*" / "AppData" / "Roaming" / "Microsoft" / "Windows" / "Start Menu" / "Programs",
    ]
    seen = set()
    for pat in patterns:
        for lnk in sorted(pat.rglob("*.lnk")):
            rp = str(lnk)
            if rp in seen:
                continue
            seen.add(rp)
            found.append(lnk)
    return found


def default_prefixes():
    out = []
    conf = Path("/etc/wine-passthrough/prefixes.conf")
    if conf.is_file():
        for line in conf.read_text(errors="replace").splitlines():
            line = line.split("#", 1)[0].strip()
            if "=" in line:
                v = line.split("=", 1)[1].strip()
                if v and v not in out:
                    out.append(v)
    env_prefix = os.environ.get("WINEPREFIX")
    if env_prefix and env_prefix not in out:
        out.append(env_prefix)
    home_prefix = str(Path.home() / ".wine")
    if home_prefix not in out:
        out.append(home_prefix)
    return [Path(p) for p in out if Path(p).is_dir()]


def main(argv):
    prefixes = []
    apps_dir = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share")) / "applications"
    also_desktop = False
    i = 1
    while i < len(argv):
        a = argv[i]
        if a == "--prefix" and i + 1 < len(argv):
            prefixes.append(Path(argv[i + 1]))
            i += 2
        elif a == "--apps-dir" and i + 1 < len(argv):
            apps_dir = Path(argv[i + 1])
            i += 2
        elif a == "--desktop":
            also_desktop = True
            i += 1
        else:
            i += 1
    if not prefixes:
        prefixes = default_prefixes()
    desktop_dir = apps_dir.resolve().parents[2] / "Desktop" if len(apps_dir.resolve().parents) > 2 else None

    wanted = {}
    for prefix in prefixes:
        for lnk in scan_prefix(prefix):
            try:
                data = lnk.read_bytes()
            except OSError as e:
                print(f"warn: tidak bisa membaca {lnk}: {e}", file=sys.stderr)
                continue
            target_win, disp_name, icon_loc = parse_lnk(data)
            if not target_win:
                print(f"warn: target tidak ditemukan di {lnk}", file=sys.stderr)
                continue
            unix_target = win_to_unix(prefix, target_win, lnk)
            if unix_target is None:
                print(f"warn: target UNC/tidak didukung di {lnk}: {target_win}", file=sys.stderr)
                continue
            name = (disp_name or lnk.stem).strip()
            slug = slugify(lnk.stem)
            fname = f"wine-passthrough-lnk-{slug}.desktop"
            exec_path = str(unix_target) if unix_target.exists() else target_win
            icon_value = "wine"
            icon_idx = None
            if icon_loc and "," in icon_loc:
                try:
                    icon_idx = int(icon_loc.rsplit(",", 1)[1].strip())
                except ValueError:
                    icon_idx = None
            png = extract_exe_icon_png(unix_target, icon_idx) if unix_target.exists() else None
            if png:
                icon_dir = apps_dir.parent / "icons" / "wine-passthrough"
                icon_dir.mkdir(parents=True, exist_ok=True)
                icon_file = icon_dir / f"{slug}.png"
                icon_file.write_bytes(png)
                icon_value = str(icon_file)
            content = (
                "[Desktop Entry]\n"
                "Type=Application\n"
                f"Name={desktop_escape(name)}\n"
                f"Exec=/usr/local/bin/wine-passthrough \"{desktop_escape(exec_path)}\"\n"
                f"Icon={icon_value}\n"
                "Terminal=false\n"
                "Categories=System;\n"
                f"Comment=Jalankan {desktop_escape(name)} dengan Wine Passthrough\n"
            )
            wanted[fname] = content

    apps_dir.mkdir(parents=True, exist_ok=True)
    written = []
    # Hapus entri lama yang .lnk-nya sudah tidak ada.
    for old in apps_dir.glob("wine-passthrough-lnk-*.desktop"):
        if old.name not in wanted:
            old.unlink()
            print(f"removed stale {old}")
            if also_desktop and desktop_dir is not None:
                stale = desktop_dir / old.name
                if stale.exists():
                    stale.unlink()
    for fname, content in sorted(wanted.items()):
        dest = apps_dir / fname
        dest.write_text(content)
        written.append(dest)
        print(f"installed {dest}")
        if also_desktop and desktop_dir is not None and desktop_dir.is_dir():
            d = desktop_dir / fname
            d.write_text(content)
            written.append(d)
            print(f"installed {d}")
    # Bila berjalan sebagai root (timer systemd / installer), file hasil
    # harus dimiliki pemilik folder aplikasi tujuan, bukan root.
    if os.geteuid() == 0:
        try:
            st = apps_dir.stat()
            targets = list(written)
            icon_dir = apps_dir.parent / "icons" / "wine-passthrough"
            if icon_dir.is_dir():
                targets.append(icon_dir)
                targets.extend(icon_dir.glob("*.png"))
            for t in targets:
                try:
                    os.chown(t, st.st_uid, st.st_gid)
                except OSError:
                    pass
        except OSError:
            pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))

PYEOF
    chmod 755 /usr/local/bin/wine-passthrough-sync-shortcuts
    echo "    helper sinkronisasi: /usr/local/bin/wine-passthrough-sync-shortcuts [--prefix DIR] [--desktop]"
    echo "    helper shortcut: /usr/local/bin/wine-passthrough-shortcut <path.exe> [--name Nama]"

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

    if [ "$SYNC_SHORTCUTS" -eq 1 ]; then
        echo "==> Sinkronisasi shortcut installer (.lnk) dari prefix ke app list..."
        target_user="${SUDO_USER:-root}"
        target_home=$(getent passwd "$target_user" | cut -d: -f6)
        [ -z "$target_home" ] && target_home="$HOME"
        apps_dir="$target_home/.local/share/applications"
        mkdir -p "$apps_dir"
        /usr/local/bin/wine-passthrough-sync-shortcuts --apps-dir "$apps_dir" --desktop || true
        for f in "$apps_dir"/wine-passthrough-lnk-*.desktop; do
            [ -f "$f" ] && chown "$target_user:$(id -gn "$target_user")" "$f" 2>/dev/null || true
        done
        for f in "$target_home"/Desktop/wine-passthrough-lnk-*.desktop; do
            [ -f "$f" ] && chown "$target_user:$(id -gn "$target_user")" "$f" 2>/dev/null || true
        done
        [ -d "$target_home/.local/share/icons/wine-passthrough" ] && chown -R "$target_user:$(id -gn "$target_user")" "$target_home/.local/share/icons/wine-passthrough" 2>/dev/null || true
        sudo -u "$target_user" env HOME="$target_home" update-desktop-database "$apps_dir" 2>/dev/null || true

    fi

    if [ "$SHORTCUTS" -eq 1 ]; then
        echo "==> Membuat entri app list untuk .exe di Downloads/Desktop..."
        target_user="${SUDO_USER:-root}"
        target_home=$(getent passwd "$target_user" | cut -d: -f6)
        [ -z "$target_home" ] && target_home="$HOME"
        for d in "$target_home/Downloads" "$target_home/Desktop"; do
            [ -d "$d" ] || continue
            for exe in "$d"/*.exe "$d"/*.EXE; do
                [ -f "$exe" ] || continue
                sudo -u "$target_user" env HOME="$target_home" /usr/local/bin/wine-passthrough-shortcut "$exe" || true
            done
        done
    fi
    echo "    catatan: prefix dipilih dari /etc/wine-passthrough/prefixes.conf (default /root/.wine)."
else
    if [ -e /proc/sys/fs/binfmt_misc/DOSWin ] && \
       grep -q 'interpreter /usr/bin/wine$' /proc/sys/fs/binfmt_misc/DOSWin 2>/dev/null; then
        echo "catatan: registrasi binfmt lama 'DOSWin' menunjuk ke /usr/bin/wine yang sudah tidak ada."
        echo "         Jalankan ulang dengan --exe-assoc untuk memperbaikinya."
    fi
fi

echo ""
echo "Selesai. Cara pakai: double-click file .exe langsung dari file manager,"
echo "atau cari shortcut-nya di daftar aplikasi Linux setelah installer dijalankan."
echo "  Prefix dipilih otomatis dari /etc/wine-passthrough/prefixes.conf (default /root/.wine)."
echo "  xhost +SI:localuser:root   # sekali per boot, untuk GUI root"
echo "  Manual bila perlu: wine-passthrough /path/ke/aplikasi.exe"
echo "Selalu identifikasi drive target dari serial sebelum START/produksi."
echo "Prefix lama: salinan driver di dalam prefix tidak ikut terupdate otomatis."
echo "  Refresh dengan: sudo env WINEPREFIX=/path/prefix /opt/wine-patched/bin/wineboot --update"
