#!/bin/bash
# Installs ZDOS onto a mounted USB stick or SD card (becomes C:). The
# file systems aren't checked: ZDOS boots from FAT; C: may be FAT or
# Minix.
#   ./install.sh BOOT_PARTITION [C_PARTITION]            (a release folder)
#   ./install.sh STICK BOOT_PARTITION [C_PARTITION]      (the ZDOS
#       folder, after zig build)
# Sticks: metal-x86_64, metal-rpi4u, metal-riscv64, uefi-x86_64,
# uefi-rpi4u, uefi-riscv64.
# C: on a second partition, not FAT: its files are made root's, so
# run it as root.
set -e
here=$(cd "$(dirname "$0")" && pwd)
files=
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
    case $edition in
        metal-rpi4u) built=metal-arm64 ;;
        uefi-rpi4u) built=uefi-arm64 ;;
        *) built=$edition ;;
    esac
    [ -f "$here/build/$built/files.txt" ] || { echo "build/$built/files.txt missing: run zig build first"; exit 1; }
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

# What goes where, a line each: /its/place<TAB>file (none: a folder)
places() {
    if [ -n "$files" ]; then
        (cd "$files" && find . -type d | sed '1d; s/^\.//; s/$/	/' && find -L . -type f) | awk -v root="$files" '
            /^\.\// { print substr($0, 2) "\t" root substr($0, 2); next } { print }'
    else
        awk -F'\t' -v here="$here/" '$2 != "" && $2 !~ /^\// { $2 = here $2 } { print $1 "\t" $2 }' "$here/build/$built/files.txt"
    fi
}
if [ -z "$files" ]; then
    case $edition in *rpi4u) places | grep -q '^/RPI_EFI\.fd' || { echo "No Raspberry Pi 4 firmware: see docs/ARM64.md, then run zig build"; exit 1; } ;; esac
fi

# Drive C: folders; the rest is for the firmware (\EFI, the Pi's files)
system_dirs="APPS GAMES PROGRAMS LIBS SYSTEM DATA SCRIPTS TEMP DOCS CONF"

# COPYING
# size<TAB>time<TAB>name of the files named on standard input
if stat -c %s / >/dev/null 2>&1; then
    stats() { tr '\n' '\0' | xargs -0 stat -L -c '%s	%Y	%n' 2>/dev/null || true; }
else
    stats() { tr '\n' '\0' | xargs -0 stat -L -f '%z	%m	%N' 2>/dev/null || true; }
fi

# Straight from where they are, those not there yet or changed (by size
# and time, to 2 s on FAT). One at a time, else files written together
# interleave their clusters. The last close of a file (on FAT mounted
# with "flush", as desktops do, a 0.1 s wait) is left to a sleep that
# holds it too.
# copy <target> <boot, system, or all>
copy() {
    local dest=$1 list todo=() line to from n=0
    list=$(places | awk -F'\t' -v part="$2" -v dirs=" $system_dirs " -v dest="$dest" '
        { split($1, p, "/"); c = index(dirs, " " p[2] " ") > 0 }
        part == "all" || c == (part == "system") { print dest $0 }')
    awk -F'\t' '{ d = $1; if ($2 != "") sub("/[^/]*$", "", d) } !seen[d]++ { print d }' <<< "$list" | tr '\n' '\0' | xargs -0 mkdir -p
    while IFS= read -r line; do
        todo+=("$line")
    done < <(awk -F'\t' '
        FILENAME == ARGV[1] { size[$3] = $1; time[$3] = $2; next }
        $2 == "" { next }
        !($2 in size) { print "missing\t" $2; next }
        { d = time[$1] - time[$2] }
        !($1 in size) || size[$1] != size[$2] || d > 2 || d < -2 { print }' \
        <(awk -F'\t' '$2 != "" { print $1; print $2 }' <<< "$list" | stats) <(cat <<< "$list"))
    for line in "${todo[@]}"; do
        [ "${line%%$'\t'*}" != missing ] || { echo "${line#*$'\t'} missing: run zig build"; exit 1; }
    done
    echo "Copying to $dest ..."
    for line in "${todo[@]}"; do
        to=${line%%$'\t'*} from=${line#*$'\t'}
        exec 3> "$to"
        cat "$from" >&3
        sleep 1 &
        exec 3>&-
        touch -c -r "$from" "$to" # -c: not opened, no wait
        n=$((n + 1))
        printf '\r  %d of %d files' $n ${#todo[@]}
    done
    wait
    printf '\r  %d of %d files copied\n' $n ${#todo[@]}
}

if [ "$SYSTEM" = "$DEST" ]; then
    echo "Installing to $DEST ..."
    copy "$DEST" all
else
    echo "Installing to $DEST, drive C: to $SYSTEM ..."
    copy "$DEST" boot
    copy "$SYSTEM" system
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
