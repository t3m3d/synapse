#!/usr/bin/env bash
# Build and package Synapse on a native Linux aarch64 host.
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: tools/build-linux-aarch64.sh [--bootstrap] [--jobs N] [--no-package]
                                   [--firefox-root PATH]

Run inside an aarch64 Linux machine or VM from a Synapse checkout.
Set SYNAPSE_FIREFOX_ROOT to a dedicated, compatible Firefox source checkout,
or pass --firefox-root. The existing Synapse Linux driver applies the overlay.
--bootstrap runs Gecko's interactive dependency setup before building.
Packages are written under .synapse-build/linux-aarch64/obj-synapse/dist/.
HELP
}

fail() { printf 'Synapse aarch64: %s\n' "$*" >&2; exit 1; }

bootstrap=0
package=1
jobs=
firefox_root=${SYNAPSE_FIREFOX_ROOT:-}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --bootstrap) bootstrap=1; shift ;;
        --no-package) package=0; shift ;;
        --jobs)
            [[ $# -ge 2 ]] || fail '--jobs requires a positive integer'
            jobs=$2
            [[ "$jobs" =~ ^[1-9][0-9]*$ ]] || fail '--jobs requires a positive integer'
            shift 2
            ;;
        --firefox-root)
            [[ $# -ge 2 && -n "$2" ]] || fail '--firefox-root requires a path'
            firefox_root=$2
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; fail "unknown argument: $1" ;;
    esac
done

[[ $(uname -s) == Linux && $(uname -m) == aarch64 ]] ||
    fail 'run this on Linux aarch64 (hardware or a Linux VM)'
[[ -n "$firefox_root" ]] || fail 'set SYNAPSE_FIREFOX_ROOT or pass --firefox-root'
[[ -d "$firefox_root" ]] || fail "Firefox source directory missing: $firefox_root"
export SYNAPSE_FIREFOX_ROOT
SYNAPSE_FIREFOX_ROOT=$(cd -- "$firefox_root" && pwd -P)
[[ -x "$SYNAPSE_FIREFOX_ROOT/mach" && -d "$SYNAPSE_FIREFOX_ROOT/browser" ]] ||
    fail 'Firefox source checkout must contain executable mach and browser/'

workspace=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
[[ "$SYNAPSE_FIREFOX_ROOT" != "$workspace" ]] ||
    fail 'use a dedicated Firefox source checkout'
driver="$workspace/tools/synapse-linux.sh"
[[ -f "$driver" ]] || fail "Synapse Linux driver missing: $driver"
for tool in git rsync python3; do
    command -v "$tool" >/dev/null || fail "required command missing: $tool"
done

state="$workspace/.synapse-build/linux-aarch64"
export MOZBUILD_STATE_PATH="$state/mozbuild"
mkdir -p -- "$MOZBUILD_STATE_PATH"

if [[ $bootstrap == 1 ]]; then
    (cd -- "$SYNAPSE_FIREFOX_ROOT" && ./mach bootstrap)
fi

set -- build
if [[ -n "$jobs" ]]; then set -- "$@" "-j$jobs"; fi
bash "$driver" "$@"

if [[ $package == 1 ]]; then
    bash "$driver" package
fi

printf 'Synapse aarch64 build output: %s\n' "$state/obj-synapse/dist"
