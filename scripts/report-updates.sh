#!/bin/bash
#
# Which pinned versions have a newer release: every image in the compose
# files, and every GitHub Action pinned by commit SHA in .github/workflows.
# Writes a Markdown report to stdout.
#
# .github/workflows/updates.yml runs this every Monday and keeps one issue
# open while anything is behind (scripts/sync-update-issue.sh). It runs
# locally too, from anywhere in the repo; the Actions part needs gh.
#
# Exit codes:
#   0   everything is checked and current
#   10  at least one newer version is available, or a pin couldn't be
#       checked. An unchecked pin keeps the issue open, listed under "Not
#       checked", so a lookup that fails every week can't fall behind unseen.
#   1   the check could not run: no network, nothing to check, or no image
#       lookup answered. A check that saw nothing is not "all current", so
#       this must fail the workflow rather than close the issue.
#
# ⚠️  This script was generated with LLM assistance and human-reviewed.
#     Read and understand it before running. Do not execute scripts you
#     don't understand on your system. It only reads: Docker Hub, GHCR,
#     GitHub's API and this repository's files. It changes nothing.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=scripts/lib/check-image-versions.sh
source "$SCRIPT_DIR/lib/check-image-versions.sh"

# A cache of its own: the hook's 24-hour cache could replay an old answer.
_IMAGE_CACHE=$(mktemp)
trap 'rm -f "$_IMAGE_CACHE"' EXIT

repo_root=$(get_repo_root)
raw=$(check_image_versions)

if [[ "$raw" == *"No internet connectivity"* ]]; then
    echo "report-updates: cannot reach Docker Hub, nothing was checked" >&2
    exit 1
fi
total=$(sed -n 's/.*Checking \([0-9][0-9]*\) pinned images.*/\1/p' <<< "$raw")
if [[ -z "$total" || "$total" -eq 0 ]]; then
    echo "report-updates: no pinned images found in $repo_root" >&2
    echo "$raw" >&2
    exit 1
fi
checked=$(sed -n 's/.*across \([0-9][0-9]*\) images.*/\1/p; s/.*All \([0-9][0-9]*\) checked images.*/\1/p' <<< "$raw")
if [[ -z "$checked" || "$checked" -eq 0 ]]; then
    echo "report-updates: none of the $total image lookups answered" >&2
    echo "$raw" >&2
    exit 1
fi

# "UPDATE: <name> <tag> → <newest> available" → table rows, with the file.
image_rows=()
while read -r name tag _ newest _; do
    [[ -z "$name" ]] && continue
    file=$(grep -lE "(image:[[:space:]]*|DOCKER_MODS[=:][^[:space:]]*)([^[:space:]|]*/)?${name}:${tag}([[:space:]|\"']|$)" \
           "$repo_root"/docker-compose*.yml 2>/dev/null | head -1)
    image_rows+=("| ${name} | \`${tag}\` | \`${newest}\` | ${file:+\`$(basename "$file")\`} |")
done < <(sed -n 's/.*UPDATE: //p' <<< "$raw")

skip_lines=()
while IFS= read -r line; do
    [[ -n "$line" ]] && skip_lines+=("- \`${line%% not checked - *}\`: ${line#* not checked - }")
done < <(sed -n 's/.*SKIP: \(.* not checked - .*\)/\1/p' <<< "$raw")

# GitHub Actions: "uses: owner/repo[/path]@<40-hex sha> # vX.Y.Z".
action_rows=()
actions_checked=0
pins=$(sed -nE 's/^[[:space:]]*-?[[:space:]]*uses:[[:space:]]*([^@[:space:]]+)@([0-9a-f]{40})[[:space:]]*#[[:space:]]*(v?[0-9][^[:space:]]*).*/\1 \3/p' \
       "$repo_root"/.github/workflows/*.y*ml 2>/dev/null | sort -u)
if [[ -n "$pins" ]] && ! command -v gh > /dev/null 2>&1; then
    skip_lines+=("- GitHub Actions: gh is not installed, so no action was checked")
elif [[ -n "$pins" ]]; then
    while read -r action pinned; do
        repo=$(cut -d/ -f1-2 <<< "$action")
        if ! newest=$(gh api "repos/${repo}/releases/latest" --jq .tag_name 2> /dev/null) || [[ -z "$newest" ]]; then
            skip_lines+=("- \`${action}@${pinned}\`: GitHub did not give its latest release")
            continue
        fi
        actions_checked=$((actions_checked + 1))
        if _is_newer "$pinned" "$newest"; then
            action_rows+=("| ${action} | \`${pinned}\` | \`${newest}\` |")
        fi
    done <<< "$pins"
fi

if [[ ${#image_rows[@]} -eq 0 && ${#action_rows[@]} -eq 0 ]]; then
    echo "All ${checked} images and ${actions_checked} GitHub Actions checked are on their newest release."
    [[ ${#skip_lines[@]} -eq 0 ]] && exit 0
    echo
    echo "### Not checked"
    echo
    echo "These couldn't be checked this week. The issue stays open until a week checks them."
    echo
    printf '%s\n' "${skip_lines[@]}"
    exit 10
fi

echo "These pins have a newer release. Each bump is tested on the NAS before it reaches \`main\` (CLAUDE.md, \"Deploying to the NAS\"); read the release notes of a major version first."
if [[ ${#image_rows[@]} -gt 0 ]]; then
    echo
    echo "### Images"
    echo
    echo "| Image | Pinned | Newest | File |"
    echo "|---|---|---|---|"
    printf '%s\n' "${image_rows[@]}"
fi
if [[ ${#action_rows[@]} -gt 0 ]]; then
    echo
    echo "### GitHub Actions"
    echo
    echo "Pin the release's commit SHA, with the version in the trailing comment (CONTRIBUTING.md, \"Pinning policy\")."
    echo
    echo "| Action | Pinned | Newest |"
    echo "|---|---|---|"
    printf '%s\n' "${action_rows[@]}"
fi
if [[ ${#skip_lines[@]} -gt 0 ]]; then
    echo
    echo "### Not checked"
    echo
    echo "These couldn't be checked this week. The issue stays open until a week checks them."
    echo
    printf '%s\n' "${skip_lines[@]}"
fi
exit 10
