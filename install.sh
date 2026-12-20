#!/bin/bash
# Installs ZDOS onto a mounted USB stick or SD card (becomes C:). The
# file systems aren't checked: ZDOS boots from FAT; C: may be FAT or
# Minix.
#   ./install.sh BOOT_PARTITION [C_PARTITION]            (a release folder)
#   ./install.sh STICK BOOT_PARTITION [C_PARTITION]      (the sources,
#       after zig build usb-STICK)
# Sticks: metal-x86_64, metal-rpi4u, metal-riscv64, uefi-x86_64,
# uefi-rpi4u, uefi-riscv64.
# C: on a second partition, not FAT: its files are made root's, so
# run it as root.
set -e
here=$(cd "$(dirname "$0")" && pwd)
sticks="metal-x86_64 metal-rpi4u metal-riscv64 uefi-x86_64 uefi-rpi4u uefi-riscv64"

# FILES TO COPY
# A release folder: edition.txt says the stick (older ones: the files
# do; x86_64 and rpi4u were the UEFI editions):
if [ -d "$here/files" ]; then
    files=$here/files
    if [ -f "$here/edition.txt" ]; then
        edition=$(tr -d ' \r\n' < "$here/edition.txt")
    elif [ -f "$files/RPI_EFI.fd" ]; then
        edition=uefi-rpi4u
    else
        edition=uefi-x86_64
    fi
    case "$edition" in x86_64 | rpi4u) edition=uefi-$edition ;; esac
    [ "$1" != "$edition" ] || shift
    case " $sticks " in *" $1 "*) echo "This folder holds the $edition edition: $0 <folder where the stick or card is mounted>"; exit 1 ;; esac
else
    edition=$1
    case " $sticks " in *" $edition "*) shift ;; *) echo "Usage: $0 metal-x86_64|metal-rpi4u|metal-riscv64|uefi-x86_64|uefi-rpi4u|uefi-riscv64 <folder where the stick or card is mounted> [<folder of drive C:>]"; exit 1 ;; esac
    files=$here/build/usb-$edition/files
    case $edition in
        metal-x86_64) built=metal-x86_64/BOOTX64.EFI ;;
        metal-rpi4u) built=metal-arm64/BOOTAA64.EFI ;;
        metal-riscv64) built=metal-riscv64/BOOTRISCV64.EFI ;;
        uefi-x86_64) built=uefi-x86_64/BOOTX64.EFI ;;
        uefi-rpi4u) built=uefi-arm64/BOOTAA64.EFI ;;
        uefi-riscv64) built=uefi-riscv64/BOOTRISCV64.EFI ;;
    esac
    boot=$files/EFI/BOOT/${built##*/}
    [ -f "$boot" ] || { echo "build/usb-$edition missing: run zig build usb-$edition first"; exit 1; }
    [ ! "$here/build/$built" -nt "$boot" ] || { echo "build/usb-$edition is older than the build: run zig build usb-$edition"; exit 1; }
fi

# TARGETS
DEST=${1%/}
[ -n "$DEST" ] || { echo "Usage: $0 [$edition] <folder where the stick or card is mounted> [<folder of drive C:>]"; exit 1; }
[ -d "$DEST" ] || { echo "$DEST is not a folder"; exit 1; }
DEST=$(cd "$DEST" && pwd)
SYSTEM=$DEST
if [ -n "$2" ]; then
    [ -d "$2" ] || { echo "$2 is not a folder"; exit 1; }
    SYSTEM=$(cd "${2%/}" && pwd)
fi
# Not this computer's own ESP: its BOOTX64.EFI is the firmware's
# fallback loader.
if [ "$(uname)" != Darwin ]; then
    case "$(findmnt -n -o TARGET --target "$DEST")" in
        /boot | /boot/efi | /efi) echo "$DEST is this computer's EFI System Partition, not a stick or card"; exit 1 ;;
    esac
fi

# A C: other than FAT (Minix): its files root's
unix_c=""
if [ "$SYSTEM" != "$DEST" ] && [ "$(uname)" != Darwin ]; then
    case "$(stat -f -c %T "$SYSTEM")" in
        msdos | vfat | fat) ;;
        *) unix_c=yes ;;
    esac
    [ -z "$unix_c" ] || [ "$(id -u)" = 0 ] || { echo "Drive C: not on FAT: run it as root (sudo), its files must be root's"; exit 1; }
fi

# Drive C: folders; the rest is for the firmware (\EFI, the Pi's files)
system_dirs="APPS GAMES PROGRAMS LIBS SYSTEM DATA SCRIPTS TEMP DOCS CONF"

# COPYING
# The files of files/ not there yet (or changed, by size and time),
# one at a time, else files written together interleave their
# clusters. The last close of a file (on FAT mounted with "flush", as
# desktops do, a 0.1 s wait) is left to a sleep that holds it too.
# copy <target> <top folder or file of files/...>
copy() {
    local to=$1 list total n=0 f top
    shift
    list=$(mktemp)
    for top in "$@"; do
        if command -v rsync >/dev/null; then
            # times to 2 s on FAT:
            (cd "$files" && rsync -rt --modify-window=1 --dry-run --out-format='%n' "$top" "$to/") | grep -v '/$' >> "$list" || true
        else
            (cd "$files" && find "$top" -type f) >> "$list"
        fi
        (cd "$files" && find "$top" -type d) | while IFS= read -r f; do mkdir -p "$to/$f"; done
    done
    total=$(wc -l < "$list" | tr -d ' ')
    echo "Copying to $to ..."
    while IFS= read -r f; do
        exec 3> "$to/$f"
        cat "$files/$f" >&3
        sleep 1 &
        exec 3>&-
        touch -c -r "$files/$f" "$to/$f" # -c: not opened, no wait
        n=$((n + 1))
        printf '\r  %d of %d files' $n $total
    done < "$list"
    wait
    printf '\r  %d of %d files copied\n' $total $total
    rm -f "$list"
}

if [ "$SYSTEM" = "$DEST" ]; then echo "Installing to $DEST ..."; else echo "Installing to $DEST, drive C: to $SYSTEM ..."; fi
boot_tops=() system_tops=()
for f in "$files"/*; do
    f=${f##*/}
    case " $system_dirs " in
        *" $f "*) system_tops+=("$f") ;;
        *) boot_tops+=("$f") ;;
    esac
done
if [ "$SYSTEM" = "$DEST" ]; then
    copy "$DEST" "${boot_tops[@]}" "${system_tops[@]}"
else
    copy "$DEST" "${boot_tops[@]}"
    copy "$SYSTEM" "${system_tops[@]}"
fi
mkdir -p "$SYSTEM/TEMP" # TEMP= in SYSTEM.CFG; older release folders lack it
if [ -n "$unix_c" ]; then
    for d in $system_dirs; do
        [ -e "$SYSTEM/$d" ] || continue
        chown -R 0:0 "$SYSTEM/$d"
        find "$SYSTEM/$d" -type d -exec chmod 755 {} +
        find "$SYSTEM/$d" -type f -exec chmod 644 {} +
        find "$SYSTEM/$d" -type f \( -iname '*.app' \) -exec chmod 755 {} +
    done
    chmod 1777 "$SYSTEM/TEMP"
fi

# Most of it is still in memory: written out now, with what is
# left shown (Linux: all dirty pages, these among them)
echo "Writing to the stick or card ..."
sync &
sync_pid=$!
if [ -r /proc/meminfo ]; then
    while kill -0 $sync_pid 2>/dev/null; do
        left=$(awk '/^(Dirty|Writeback):/ { k += $2 } END { print int(k / 1024) }' /proc/meminfo)
        printf '\r  %d MB left   ' "$left"
        sleep 1
    done
    echo
fi
wait $sync_pid
echo "Done. Unmount it before taking it out."
boot_file=BOOTX64.EFI
[ "${edition%rpi4u}" = "$edition" ] || boot_file=BOOTAA64.EFI
[ "${edition%riscv64}" = "$edition" ] || boot_file=BOOTRISCV64.EFI
echo "Optional, in ZDOS: ATTRIB +S \\EFI\\BOOT\\$boot_file (protects it from renaming and moving)"
exit 0
