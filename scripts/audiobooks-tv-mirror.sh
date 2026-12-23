#!/bin/bash
set -euo pipefail
#
# Mirror every audiobook as a .m4a hardlink, so the Jellyfin TV app can play it.
#
# ⚠️  This script was generated with LLM assistance and human-reviewed.
#     Read and understand it before running. Do not execute scripts you
#     don't understand on your system. It creates and removes hardlinks
#     under ONE directory (audiobooks-tv/) and touches nothing else.
#
# THE PROBLEM IT SOLVES
#
# Jellyfin classifies a .m4b file as an AudioBook item — in any library type,
# Books or Music alike — and the Android TV app cannot browse or play
# AudioBook items. It plays Audio. A .m4b is byte-for-byte a .m4a (the
# extension is only a "remember my position" hint to Apple players), so a
# hardlink under the .m4a name gives a Music-type library a plain audio track
# the TV plays, costs no disk, and leaves the original — and the web's Books
# library with its chapter list — untouched. Hardlinks need one filesystem;
# on this stack /data is one volume, which the TRaSH layout already relies on.
#
# Sources: media/audiobooks, and the two `other` download lanes. Target:
# media/audiobooks-tv/<book folder>/<name>.m4a. When two books would share that
# name ("Disc 1/01"), each gets its whole path instead ("Author - Book - Disc
# 1"). A link whose source has been
# deleted (link count 1) is pruned, and its folder removed if empty.
#
# Usage:
#   ./scripts/audiobooks-tv-mirror.sh [--dry-run] [DATA_ROOT]
#   DATA_ROOT defaults to $MEDIA_ROOT, then MEDIA_ROOT in the stack's .env,
#   then /volume1/data.
#
# Cron, on the NAS (Jellyfin's real-time monitor picks new links up itself):
#   */15 * * * * /volume1/docker/arr-stack/scripts/audiobooks-tv-mirror.sh >> /volume1/docker/arr-stack/logs/audiobooks-tv-mirror.log 2>&1

DRY_RUN=false
if [[ "${1:-}" == "--dry-run" ]]; then DRY_RUN=true; shift; fi
# Cron sets no MEDIA_ROOT, so read it from .env
ENV_FILE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.env"
if [[ -z "${1:-}" && -z "${MEDIA_ROOT:-}" && -f "$ENV_FILE" ]]; then
    MEDIA_ROOT=$(sed -n 's/^MEDIA_ROOT=//p' "$ENV_FILE" | tail -n 1 | tr -d "\"'")
fi
DATA_ROOT="${1:-${MEDIA_ROOT:-/volume1/data}}"

SOURCES=(media/audiobooks usenet/complete/other torrents/other)
DEST="$DATA_ROOT/media/audiobooks-tv"

linked=0 unchanged=0 pruned=0

add_book() {  # source root, file.m4b
    local src="$2" rel book
    rel="${src#"$1"/}"
    if [[ "$rel" == */* ]]; then
        rel="${rel%/*}"
        book="${rel##*/}"
    else
        # Directly in a source root, so no book folder: use its name.
        rel="${rel%.m4b}"
        book="$rel"
    fi
    srcs+=("$src")
    dests+=("$book/$(basename "${src%.m4b}").m4a")
    full+=("${rel//\// - }/$(basename "${src%.m4b}").m4a")
}

link_one() {  # src.m4b, path under DEST
    local src="$1" dest="$DEST/$2"
    if [[ -e "$dest" && "$dest" -ef "$src" ]]; then
        unchanged=$((unchanged + 1)); return
    fi
    echo "link: $dest"
    if ! $DRY_RUN; then
        mkdir -p "$(dirname "$dest")"
        ln -f "$src" "$dest"
    fi
    linked=$((linked + 1))
}

srcs=() dests=() full=()
found_root=false
for s in "${SOURCES[@]}"; do
    [[ -d "$DATA_ROOT/$s" ]] || continue
    found_root=true
    while IFS= read -r -d '' f; do add_book "$DATA_ROOT/$s" "$f"; done < <(find "$DATA_ROOT/$s" -type f -name '*.m4b' -print0)
done
if ! $found_root; then
    echo "ERROR: none of these folders exists under $DATA_ROOT: ${SOURCES[*]}" >&2
    echo "       Set MEDIA_ROOT in .env, or give the folder on the command line." >&2
    exit 1
fi

# Names wanted by more than one file. The same file hardlinked in two places
# (a download and its library copy) is one book, not a clash.
if [[ ${#srcs[@]} -gt 0 ]]; then
    dupes=$(printf '%s\n' "${dests[@]}" | sort | uniq -d)
    for i in "${!srcs[@]}"; do
        clash=false
        if [[ -n "$dupes" ]] && grep -qxF -- "${dests[$i]}" <<< "$dupes"; then
            for k in "${!srcs[@]}"; do
                if [[ "${dests[$k]}" == "${dests[$i]}" && ! "${srcs[$k]}" -ef "${srcs[$i]}" ]]; then clash=true; break; fi
            done
        fi
        if $clash; then
            # Two different files at the same path in two source folders: the
            # first source wins, every run
            for ((k = 0; k < i; k++)); do
                [[ "${full[$k]}" == "${full[$i]}" ]] && continue 2
            done
            # The shared name can only ever hold one of them: drop it
            old="$DEST/${dests[$i]}"
            if [[ -e "$old" && "${full[$i]}" != "${dests[$i]}" ]] && ! $DRY_RUN; then
                rm -f "$old"
                rmdir "$(dirname "$old")" 2>/dev/null || true
            fi
            link_one "${srcs[$i]}" "${full[$i]}"
        else
            link_one "${srcs[$i]}" "${dests[$i]}"
        fi
    done
fi

# Prune links whose source is gone: a hardlink with a link count of 1 is the
# only remaining name for that data, i.e. the .m4b was deleted.
if [[ -d "$DEST" ]]; then
    while IFS= read -r -d '' f; do
        echo "prune: $f (source deleted)"
        if ! $DRY_RUN; then
            rm -f "$f"
            rmdir "$(dirname "$f")" 2>/dev/null || true
        fi
        pruned=$((pruned + 1))
    done < <(find "$DEST" -type f -name '*.m4a' -links 1 -print0)
fi

echo "audiobooks-tv: ${linked} linked, ${unchanged} unchanged, ${pruned} pruned$($DRY_RUN && echo ' (dry run — nothing written)')"
