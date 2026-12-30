#!/usr/bin/env bash
# install-apps.sh [--rebuild] [x86|x86_64|arm64|riscv64|metal-x86_64 ...]
# Runs install-zdos.sh of every project beside this folder, for the CPUs
# or editions given, else for all.
# Those with newer sources than their last build are built, with
# --rebuild all (to take in changes of ZDOS's toolkit).
# zig build then puts the apps into the images.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/ports/common.sh"
export ZIGDOS
targets "$@"

installed= disabled= skipped= failed=
for script in "$(dirname "$ZIGDOS")"/*/install-zdos.sh; do
    [ -f "$script" ] || die "no install-zdos.sh in the folders beside $ZIGDOS"
    app=$(basename "$(dirname "$script")")
    # Disabled as ports are, by a line with only exit:
    if grep -qx exit "$script"; then
        disabled="$disabled $app"
        continue
    fi
    echo "=== $app ==="
    status=0
    bash "$script" "$@" </dev/null || status=$?
    case $status in
        0) installed="$installed $app" ;;
        90) skipped="$skipped $app" ;;
        *) failed="$failed $app" ;;
    esac
done

echo
echo "Installed:${installed:- none}"
[ -z "$disabled" ] || echo "Disabled:$disabled"
[ -z "$skipped" ] || echo "Not made for $*:$skipped"
[ -z "$failed" ] || die "failed:$failed"
