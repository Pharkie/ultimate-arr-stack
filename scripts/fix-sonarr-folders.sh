#!/bin/bash
set -euo pipefail
#
# Fix Sonarr series folder names to match the configured folder format
#
# When TRaSH naming is enabled, Sonarr expects folders like:
#   "Show Name (2024) [tvdbid-123456]"
# but existing folders may be just "Show Name (2024)".
#
# This causes duplicate folders and entries in Jellyfin when Sonarr downloads
# new episodes into the expected folder while old episodes sit in the old one.
#
# This script:
#   1. Reads Sonarr's configured series folder format
#   2. Computes the expected folder name for each series
#   3. If a series' current path doesn't match, uses Sonarr's API to move it
#      (Sonarr renames the folder on disk AND updates its database atomically)
#
# Usage:
#   ./scripts/fix-sonarr-folders.sh            # dry run (default)
#   ./scripts/fix-sonarr-folders.sh --apply     # actually rename
#
# Prerequisites:
#   - Sonarr running and accessible on localhost:8989
#   - SONARR_API_KEY set in .env (or .env.nas.backup)
#   - python3 and curl available
#
# ⚠️  This script was generated with LLM assistance and human-reviewed.
#     Read and understand it before running. Do not execute scripts you
#     don't understand on your system. Dry run (no --apply) is the default
#     so you can inspect what it would do first.
#

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${SCRIPT_DIR}/.."

# Find API key
SONARR_API_KEY=""
for f in "${REPO_ROOT}/.env" "${REPO_ROOT}/.env.nas.backup"; do
  if [ -f "$f" ]; then
    SONARR_API_KEY=$(sed -n 's/^SONARR_API_KEY=//p' "$f" | tail -n 1 | tr -d "\"'")
    [ -n "$SONARR_API_KEY" ] && break
  fi
done

if [ -z "$SONARR_API_KEY" ]; then
  echo "ERROR: SONARR_API_KEY not found in .env or .env.nas.backup"
  exit 1
fi

APPLY=false
if [ "${1:-}" = "--apply" ]; then
  APPLY=true
fi

SONARR_URL="http://localhost:8989"

echo "=== Sonarr Folder Fixer ==="
if [ "$APPLY" = "false" ]; then
  echo "Mode: DRY RUN (use --apply to rename)"
else
  echo "Mode: APPLYING CHANGES"
fi
echo ""

python3 - "$SONARR_API_KEY" "$SONARR_URL" "$APPLY" << 'PYEOF'
import json, sys, re, urllib.request, urllib.error

KEY = sys.argv[1]
URL = sys.argv[2]
APPLY = sys.argv[3] == "true"

def api_get(path):
    req = urllib.request.Request(
        "%s%s" % (URL, path),
        headers={"X-Api-Key": KEY}
    )
    with urllib.request.urlopen(req) as resp:
        return json.loads(resp.read())

def api_put(path, data, move_files=False):
    url = "%s%s" % (URL, path)
    if move_files:
        url += "?moveFiles=true"
    body = json.dumps(data).encode()
    req = urllib.request.Request(
        url, data=body, method="PUT",
        headers={"X-Api-Key": KEY, "Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req) as resp:
        return json.loads(resp.read())

# Get naming config
naming = api_get("/api/v3/config/naming")
folder_format = naming.get("seriesFolderFormat", "{Series TitleYear}")
print("Configured folder format: %s" % folder_format)
print("")

# Get all series
series_list = api_get("/api/v3/series")

renamed = 0
already_ok = 0
errors = 0

for s in sorted(series_list, key=lambda x: x["title"]):
    current_path = s["path"]
    root_folder = s["rootFolderPath"]
    current_folder = current_path.replace(root_folder, "").strip("/")

    # Sonarr's own answer, so its rules for years, colons and characters a
    # folder can't hold are the ones used.
    try:
        expected_folder = api_get("/api/v3/series/%d/folder" % s["id"]).get("folder")
    except (urllib.error.URLError, ValueError):
        expected_folder = None
    if not expected_folder:
        print("  FAILED: Sonarr gave no folder name for %s" % s["title"])
        errors += 1
        continue
    expected_path = "%s/%s" % (root_folder.rstrip("/"), expected_folder)

    if current_path.rstrip("/") == expected_path:
        already_ok += 1
        continue

    if APPLY:
        print("  Renaming: %s" % current_folder)
        print("        ->  %s" % expected_folder)
        try:
            s["path"] = expected_path
            api_put("/api/v3/series/%d" % s["id"], s, move_files=True)
            renamed += 1
        except urllib.error.HTTPError as e:
            print("    FAILED: HTTP %d" % e.code)
            errors += 1
    else:
        print("  Would rename: %s" % current_folder)
        print("           ->   %s" % expected_folder)
        renamed += 1

print("")
if APPLY:
    print("Summary: %d renamed, %d already correct, %d errors" % (renamed, already_ok, errors))
else:
    print("Summary: %d to rename, %d already correct, %d errors (dry run — use --apply to rename)" % (renamed, already_ok, errors))
if errors:
    sys.exit(1)
PYEOF
