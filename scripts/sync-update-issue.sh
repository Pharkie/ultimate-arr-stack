#!/bin/bash
#
# Keep one GitHub issue in step with scripts/report-updates.sh.
#
#   sync-update-issue.sh REPORT EXIT_CODE [--dry-run]
#
# EXIT_CODE is report-updates.sh's:
#   10  something is behind, or couldn't be checked: open the issue, or
#       update it. An update adds a comment as well, because editing an
#       issue's text notifies nobody.
#   0   everything is checked and current: close the issue if one is open.
#   any other: the report did not complete. Change nothing and fail, so an
#       unchecked week can never close the issue.
#
# Needs gh with permission to write issues (GH_TOKEN in the workflow).
# --dry-run reads the issue but prints the changes instead of making them.
#
# ⚠️  This script was generated with LLM assistance and human-reviewed.
#     Read and understand it before running. Do not execute scripts you
#     don't understand on your system. It creates, edits, comments on and
#     closes one issue labelled "updates-available" in the current repo.

set -euo pipefail

report="${1:?usage: sync-update-issue.sh REPORT EXIT_CODE [--dry-run]}"
rc="${2:?usage: sync-update-issue.sh REPORT EXIT_CODE [--dry-run]}"
dry="${3:-}"

LABEL="updates-available"
TITLE="Updates available"

act() {
    if [[ "$dry" == "--dry-run" ]]; then
        echo "would run: $*"
    else
        "$@"
    fi
}

case "$rc" in
    0|10) ;;
    *)
        echo "sync-update-issue: the report did not complete (exit $rc), so the issue is left as it is" >&2
        exit 1
        ;;
esac
[[ -s "$report" ]] || { echo "sync-update-issue: $report is missing or empty" >&2; exit 1; }

num=$(gh issue list --label "$LABEL" --state open --json number --jq '.[0].number // empty')

if [[ "$rc" == 0 ]]; then
    if [[ -n "$num" ]]; then
        act gh issue close "$num" --comment "Every pin is on its newest release now."
    else
        echo "Nothing is behind and no issue is open."
    fi
    exit 0
fi

if [[ -z "$num" ]]; then
    act gh label create "$LABEL" --color FBCA04 --description "Pinned versions with a newer release" --force
    act gh issue create --title "$TITLE" --label "$LABEL" --body-file "$report"
    exit 0
fi

# Compare without carriage returns or trailing blank lines, which GitHub
# may add or drop: only a real change in the list is news.
old=$(gh issue view "$num" --json body --jq .body | tr -d '\r')
new=$(tr -d '\r' < "$report")
if [[ "$old" == "$new" ]]; then
    echo "Issue #$num already lists exactly this."
    exit 0
fi
act gh issue edit "$num" --body-file "$report"
act gh issue comment "$num" --body "The list changed this week; the description above is current."
