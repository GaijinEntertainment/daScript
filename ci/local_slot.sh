#!/usr/bin/env bash
# A self-hosted runner's local cache slot: a folder under DASCI_CACHE, the runner's own disk.
#
# Usage: bash ci/local_slot.sh restore|save <slot> <path>...
#   <slot>  the slot's folder under DASCI_CACHE, e.g. daslang/extended-linux-64-core
#   <path>  a workspace folder; its last component may be a glob (.cache/daslang/_anon_*)
#
# restore copies every slot entry a path names back into the path's folder; a slot or entry
# that does not exist yet restores nothing. save copies the paths that exist into a fresh copy
# of the slot and swaps it in whole, so a job that dies mid-copy leaves the last good slot.
set -euo pipefail

mode=${1:?mode}
slot=${2:?slot}
shift 2
if [ -z "${DASCI_CACHE:-}" ]; then
    echo "local_slot: DASCI_CACHE is not set - not a self-hosted runner" >&2
    exit 1
fi
root=$DASCI_CACHE
if command -v cygpath >/dev/null 2>&1; then
    root=$(cygpath -u "$root")
fi
dst="$root/$slot"

case "$mode" in
    restore)
        for p in "$@"; do
            dir=$(dirname "$p")
            pat=$(basename "$p")
            mkdir -p "$dir"
            for e in "$dst"/$pat; do
                if [ -e "$e" ]; then cp -a "$e" "$dir/"; fi
            done
        done
        ;;
    save)
        rm -rf "$dst.new" "$dst.old"
        mkdir -p "$dst.new"
        for p in "$@"; do
            for e in $p; do
                if [ -e "$e" ]; then cp -a "$e" "$dst.new/"; fi
            done
        done
        if [ -d "$dst" ]; then mv "$dst" "$dst.old"; fi
        mv "$dst.new" "$dst"
        rm -rf "$dst.old"
        du -sh "$dst" 2>/dev/null || true
        ;;
    *)
        echo "local_slot: mode is restore or save, not '$mode'" >&2
        exit 2
        ;;
esac
