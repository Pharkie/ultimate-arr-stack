#!/bin/bash
set -euo pipefail
#
# Remove stuck/stalled items from Sonarr and Radarr download queues
#
# Torrents frequently stall (dead seeders, stuck metadata, failed imports)
# and sit in queues indefinitely. This script identifies stuck items,
# removes them (with blocklist to prevent re-grabbing the same release),
# and triggers fresh searches for better alternatives.
#
# Usage:
#   ./scripts/queue-cleanup.sh                # dry run (default)
#   ./scripts/queue-cleanup.sh --apply        # actually remove stuck items
#   ./scripts/queue-cleanup.sh --apply -v     # remove with verbose output
#
# Cron (Thursday 2am):
#   0 2 * * 4 /volume1/docker/arr-stack/scripts/queue-cleanup.sh --apply >> /volume1/docker/arr-stack/logs/queue-cleanup.log 2>&1
#   (cron needs the full path: change /volume1/docker/arr-stack to yours)
#
# Prerequisites:
#   - Sonarr and Radarr running and accessible on localhost
#   - python3 and curl available
#
# What gets removed:
#   - Downloads stalled with no connections
#   - Torrents stuck downloading metadata
#   - Failed imports (completed but can't import, for over 24 hours)
#   - Downloads with errors (missing files, not available, etc.)
#   - Items at 0% progress for more than 24 hours
#
# What is NEVER removed:
#   - Downloads that are still making progress, however slow. A part-finished
#     one goes only once it has been stalled for over 24 hours.
#   - Healthy downloads (trackedDownloadStatus == "ok" with progress)
#   - Downloads waiting for a manual import because Sonarr/Radarr matched
#     them by ID. These are good files; the report lists them instead.
#   - Finished downloads that couldn't be imported because of this NAS: a full
#     disk, a missing folder, permissions. The report lists them instead.
#
# Exit status: 1 when a queue could not be read, so nothing was checked there.
#
# After removal, a fresh search is triggered for each affected
# series (Sonarr) or movie (Radarr) to find better-seeded releases.
#
# ⚠️  This script was generated with LLM assistance and human-reviewed.
#     Read and understand it before running. Do not execute scripts you
#     don't understand on your system. Dry run (no --apply) is the default
#     so you can inspect what it would do first.
#

# Derive stack directory from script location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAS_STACK_DIR="$(dirname "$SCRIPT_DIR")"

# Cron hands the script no environment and nothing else loads .env, so read
# the alert webhook from it here. Without this, alerts never went anywhere.
if [ -z "${HA_WEBHOOK_URL:-}" ] && [ -f "$NAS_STACK_DIR/.env" ]; then
  HA_WEBHOOK_URL=$(sed -n 's/^HA_WEBHOOK_URL=//p' "$NAS_STACK_DIR/.env" | tail -n 1 | tr -d "\"'")
fi
LOG_FILE="$NAS_STACK_DIR/logs/queue-cleanup.log"
MAX_LOG_LINES=1000

# --- Parse arguments ---
APPLY=false
VERBOSE=false
for arg in "$@"; do
  case "$arg" in
    --apply) APPLY=true ;;
    --verbose|-v) VERBOSE=true ;;
    --help|-h)
      sed -n '2,/^$/{ s/^# //; s/^#//; p }' "$0"
      exit 0
      ;;
  esac
done

# --- Output helpers ---
log()  { echo "[queue-cleanup] $1"; }
ok()   { echo "  ✓ $1"; }
skip() { echo "  - $1"; }
fail() { echo "  ✗ $1"; }
info() { echo "  $1"; }
verbose() { $VERBOSE && echo "  [verbose] $1" || true; }

# --- Timestamp ---
echo ""
echo "========================================"
echo "Queue Cleanup — $(date '+%Y-%m-%d %H:%M:%S')"
if $APPLY; then
  echo "Mode: APPLYING (removing stuck items)"
else
  echo "Mode: DRY RUN (use --apply to remove)"
fi
echo "========================================"

# --- Discover API keys from running containers ---
get_api_key() {
  local container="$1"
  if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -q "^${container}$"; then
    return 1
  fi
  # sed rather than grep -P, which BSD grep lacks, so the tests run on macOS.
  docker exec "$container" cat /config/config.xml 2>/dev/null \
    | sed -n 's:.*<ApiKey>\([^<]*\)</ApiKey>.*:\1:p' || return 1
}

SONARR_KEY=$(get_api_key sonarr) || true
RADARR_KEY=$(get_api_key radarr) || true

if [[ -z "$SONARR_KEY" ]] && [[ -z "$RADARR_KEY" ]]; then
  log "ERROR: Could not get API keys for Sonarr or Radarr. Are the containers running?"
  exit 1
fi

# The python below writes the Home Assistant notice here, since only it knows
# what the run found.
NOTICE_FILE=$(mktemp)
trap 'rm -f "$NOTICE_FILE"' EXIT

# --- Main cleanup logic (python3 for JSON processing) ---
PY_STATUS=0
python3 - "$APPLY" "$VERBOSE" "$SONARR_KEY" "$RADARR_KEY" "$NOTICE_FILE" "$NAS_STACK_DIR" << 'PYEOF' || PY_STATUS=$?
import json, re, sys, subprocess, time
from datetime import datetime, timezone

APPLY = sys.argv[1] == "true"
VERBOSE = sys.argv[2] == "true"
SONARR_KEY = sys.argv[3]
RADARR_KEY = sys.argv[4]
NOTICE_FILE = sys.argv[5]
NAS_STACK_DIR = sys.argv[6]

SERVICES = []
if SONARR_KEY:
    SERVICES.append({
        "name": "Sonarr",
        "port": 8989,
        "key": SONARR_KEY,
        "id_field": "seriesId",
        "search_cmd": "SeriesSearch",
        "search_key": "seriesId",
    })
if RADARR_KEY:
    SERVICES.append({
        "name": "Radarr",
        "port": 7878,
        "key": RADARR_KEY,
        "id_field": "movieId",
        "search_cmd": "MoviesSearch",
        "search_key": "movieIds",
    })

total_removed = 0
total_searches = 0
waiting = []  # (app, title) left for a manual import
local_faults = []  # (app, title, reason) this NAS could not import
unread = []  # apps whose queue could not be read

def api_get(port, path, key):
    url = f"http://localhost:{port}{path}"
    if "?" in url:
        url += f"&apikey={key}"
    else:
        url += f"?apikey={key}"
    # None for any failure: no answer, an error status, or a page that isn't JSON
    try:
        result = subprocess.run(
            ["curl", "-s", "-f", url],
            capture_output=True, text=True, timeout=30
        )
        return json.loads(result.stdout) if result.returncode == 0 else None
    except (ValueError, subprocess.TimeoutExpired):
        return None

def curl_ok(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=30).returncode == 0
    except subprocess.TimeoutExpired:
        return False

def api_delete(port, path, key):
    url = f"http://localhost:{port}{path}"
    if "?" in url:
        url += f"&apikey={key}"
    else:
        url += f"?apikey={key}"
    return curl_ok(
        ["curl", "-s", "-f", "-X", "DELETE", url]
    )

def api_post_json(port, path, key, data):
    url = f"http://localhost:{port}{path}?apikey={key}"
    return curl_ok(
        ["curl", "-s", "-f", "-X", "POST",
         "-H", "Content-Type: application/json",
         "-d", json.dumps(data), url]
    )

# How long a download may sit stalled before the sweep removes it. Long enough
# that a torrent briefly losing its peers is left alone, short enough that a
# dead one does not survive to the next weekly run.
STALL_GRACE_HOURS = 24

def item_age_hours(record):
    """Hours since the item was added, or None if it carries no timestamp."""
    added_str = record.get("added", "")
    if not added_str:
        return None
    try:
        added = datetime.fromisoformat(added_str.replace("Z", "+00:00"))
        return (datetime.now(timezone.utc) - added).total_seconds() / 3600
    except (ValueError, TypeError):
        return None

# Sonarr and Radarr word this "...release was matched to series by ID..." and
# "...matched to movie by ID...".
MATCHED_BY_ID = re.compile(r"matched to (series|movie) by id", re.IGNORECASE)

def needs_manual_import(record):
    """True for a finished download that Sonarr/Radarr grabbed by ID but won't
    import on its own.

    An ID search lets the indexer say which show or film a release is, so a
    release whose name Sonarr can't recognise still gets grabbed (Netflix
    releases of a Korean show under its romanised title, say). When it
    finishes, Sonarr refuses to import it without a human, on purpose, in case
    the indexer was wrong. The file is usually fine, and Sonarr has already
    sent a "Needs manual import" notice. Removing it here would blocklist a
    good release and throw the download away, so leave it and report it.
    """
    if record.get("trackedDownloadState") != "importBlocked":
        return False
    return any(MATCHED_BY_ID.search(m)
               for sm in record.get("statusMessages", [])
               for m in sm.get("messages", []))

# What Sonarr and Radarr say when the import failed on this machine's side. The
# download is fine and they retry it themselves, so removing and blocklisting
# it would throw a good file away because, say, the disk was full.
LOCAL_FAULT = re.compile(
    r"free space|root folder missing|permission|access to the path|access denied"
    r"|recycle bin|not a valid local path|remote path mapping|not accessible"
    r"|path does not exist|locked file|disk full|no space left|read-only file system"
    r"|^failed to import (episode|movie)\b(?!.*destination already exists)", re.IGNORECASE)

def local_fault(record):
    """The message naming a fault on this NAS, or None."""
    if record.get("trackedDownloadState") not in ("importBlocked", "importPending", "importing"):
        return None
    messages = [m for sm in record.get("statusMessages", []) for m in sm.get("messages", [])]
    messages.append(record.get("errorMessage") or "")
    return next((m for m in messages if LOCAL_FAULT.search(m)), None)

def is_stuck(record):
    """Determine if a queue record is stuck and should be removed."""
    status = record.get("status", "")
    tracked_status = record.get("trackedDownloadStatus", "")
    tracked_state = record.get("trackedDownloadState", "")
    error_msg = (record.get("errorMessage", "") or "").lower()
    size = record.get("size", 0)
    sizeleft = record.get("sizeleft", 0)

    # Error-based: stalled, unavailable, missing, etc.
    #
    # Sonarr surfaces a stalled torrent as status="warning" with
    # trackedDownloadStatus="ok" -- gating this on tracked_status alone meant the
    # keyword test never ran for the single most common stall. Check both fields.
    # "not on your server" covers usenet grabs whose articles are past retention;
    # those arrive as status="failed" and carry no `added` timestamp, so no
    # age-based rule below can ever reach them.
    if tracked_status == "warning" or status in ("warning", "failed"):
        error_keywords = ["stall", "no connections", "not available",
                          "no files found", "import failed", "missing",
                          "not on your server"]
        if any(kw in error_msg for kw in error_keywords):
            age = item_age_hours(record)
            # A torrent can stall briefly and recover. Only cull one that has
            # been stalled long enough to be genuinely dead -- except usenet
            # failures, which are terminal immediately and have no timestamp.
            if status == "failed" or age is None or age > STALL_GRACE_HOURS:
                suffix = f" for {age:.0f}h" if age is not None else ""
                return "error", f"{error_msg.strip()}{suffix}"

    # Stuck imports (completed download but can't import)
    if tracked_state == "importing" and tracked_status == "warning":
        return "import_stuck", "completed but stuck importing"

    # Import blocked (already imported, not an upgrade, etc.)
    if tracked_state == "importBlocked":
        # Give Sonarr and Radarr, which keep retrying these, a day first
        age = item_age_hours(record)
        if age is not None and age <= STALL_GRACE_HOURS:
            return None, None
        msgs = []
        for sm in record.get("statusMessages", []):
            msgs.extend(sm.get("messages", []))
        reason = "; ".join(msgs[:2]) if msgs else "import blocked"
        return "import_blocked", reason

    # Import pending with warnings (e.g. executable files, not an upgrade)
    if tracked_state == "importPending" and tracked_status == "warning":
        msgs = []
        for sm in record.get("statusMessages", []):
            msgs.extend(sm.get("messages", []))
        all_msgs = " ".join(msgs).lower()
        # "potentially dangerous" covers .scr/.lnk padding, which Sonarr words
        # differently from the ".exe" case ("Found potentially dangerous file
        # with extension: .scr"). Without it those releases download to 100%,
        # refuse to import, and sit in the queue forever -- several had been
        # stuck for over a month.
        # "upgrade for existing" rather than "not an upgrade": Sonarr's actual
        # wording is "Not a quality revision upgrade for existing episode
        # file(s)", which the narrower phrase never matched -- one completed
        # 2160p grab sat in the queue for 49 days because of it, holding disk
        # in /data/usenet/complete for a file Sonarr already had as good.
        if ("executable" in all_msgs or "upgrade for existing" in all_msgs
                or "not an upgrade" in all_msgs
                or "potentially dangerous" in all_msgs):
            reason = "; ".join(msgs[:2]) if msgs else "import pending with warnings"
            return "import_warning", reason

    # Stuck downloading metadata (no peers at all)
    if "downloading metadata" in error_msg:
        return "metadata", "stuck downloading metadata"

    # Age-based: 0% progress for 24+ hours
    if size > 0 and sizeleft == size:
        added_str = record.get("added", "")
        if added_str:
            try:
                added = datetime.fromisoformat(added_str.replace("Z", "+00:00"))
                age_hours = (datetime.now(timezone.utc) - added).total_seconds() / 3600
                if age_hours > 24:
                    return "stale", f"0% progress for {age_hours:.0f}h"
            except (ValueError, TypeError):
                pass
    elif size == 0:
        # No size info at all — likely metadata-only, check age
        added_str = record.get("added", "")
        if added_str:
            try:
                added = datetime.fromisoformat(added_str.replace("Z", "+00:00"))
                age_hours = (datetime.now(timezone.utc) - added).total_seconds() / 3600
                if age_hours > 24:
                    return "stale", f"no size info for {age_hours:.0f}h"
            except (ValueError, TypeError):
                pass

    # Partially-downloaded stalls. The age rules above only fire at exactly 0%
    # (sizeleft == size) or with no size at all, so anything that grabbed a few
    # percent and then lost every peer matched no branch and survived every
    # weekly sweep indefinitely -- one title sat at 32% for 45 days this way.
    if 0 < sizeleft < size:
        age = item_age_hours(record)
        if age is not None and age > STALL_GRACE_HOURS:
            pct = (1 - sizeleft / size) * 100
            if record.get("status") == "warning" or "stall" in error_msg:
                return "stalled", f"stalled at {pct:.0f}% for {age:.0f}h"

    return None, None

for svc in SERVICES:
    print(f"\n--- {svc['name']} (port {svc['port']}) ---")

    # Paginate through queue
    all_records = []
    page = 1
    while True:
        data = api_get(svc["port"], f"/api/v3/queue?page={page}&pageSize=50", svc["key"])
        if data is None:
            print(f"  ✗ Failed to fetch queue")
            unread.append(svc["name"])
            break
        records = data.get("records", [])
        all_records.extend(records)
        total_records = data.get("totalRecords", 0)
        if page * 50 >= total_records:
            break
        page += 1

    if svc["name"] in unread:
        # Part of a queue is no basis for removing anything
        continue
    print(f"  Queue size: {len(all_records)} items")

    stuck_items = []
    for record in all_records:
        if needs_manual_import(record):
            # A season pack is one queue record per episode; list it once.
            entry = (svc["name"], record.get("title", "unknown"))
            if entry not in waiting:
                waiting.append(entry)
                print(f"  - Left for manual import: {entry[1][:70]}")
            continue
        fault = local_fault(record)
        if fault:
            entry = (svc["name"], record.get("title", "unknown"), fault.rstrip("."))
            if entry not in local_faults:
                local_faults.append(entry)
                print(f"  - Left alone, this NAS could not import it: {entry[1][:70]}")
                print(f"    Reason: {fault}")
            continue
        reason_type, reason_msg = is_stuck(record)
        if reason_type:
            stuck_items.append((record, reason_type, reason_msg))

    if not stuck_items:
        print(f"  - No stuck items found")
        continue

    print(f"  Found {len(stuck_items)} stuck item(s):")

    removed_ids = set()   # queue IDs successfully removed
    search_targets = set()  # unique series/movie IDs to re-search
    removed_count = 0

    for record, reason_type, reason_msg in stuck_items:
        title = record.get("title", "unknown")[:70]
        qid = record.get("id")
        target_id = record.get(svc["id_field"])

        if APPLY:
            success = api_delete(
                svc["port"],
                f"/api/v3/queue/{qid}?removeFromClient=true&blocklist=true",
                svc["key"]
            )
            if success:
                print(f"  ✓ Removed: {title}")
                print(f"    Reason: {reason_msg}")
                removed_ids.add(qid)
                removed_count += 1
                if target_id:
                    search_targets.add(target_id)
                time.sleep(0.5)
            else:
                print(f"  ✗ Failed to remove: {title}")
        else:
            print(f"  [dry-run] Would remove: {title}")
            print(f"    Reason: {reason_msg}")
            removed_count += 1
            if target_id:
                search_targets.add(target_id)

        if VERBOSE:
            pct = 0
            if record.get("size", 0) > 0:
                pct = round((1 - record.get("sizeleft", 0) / record["size"]) * 100, 1)
            print(f"    [verbose] Status: {record.get('status')} | "
                  f"Tracked: {record.get('trackedDownloadStatus')} | "
                  f"State: {record.get('trackedDownloadState')} | "
                  f"Progress: {pct}% | Type: {reason_type}")

    # Trigger re-searches
    if search_targets:
        action = "Triggering" if APPLY else "Would trigger"
        print(f"\n  {action} searches for {len(search_targets)} {svc['name'].lower()} item(s):")
        for target_id in sorted(search_targets):
            if svc["search_key"] == "movieIds":
                payload = {"name": svc["search_cmd"], svc["search_key"]: [target_id]}
            else:
                payload = {"name": svc["search_cmd"], svc["search_key"]: target_id}

            if APPLY:
                success = api_post_json(svc["port"], "/api/v3/command", svc["key"], payload)
                status = "queued" if success else "FAILED"
                print(f"    ✓ Search {svc['id_field']}={target_id}: {status}")
            else:
                print(f"    [dry-run] Search {svc['id_field']}={target_id}")

    total_removed += removed_count
    total_searches += len(search_targets)

# --- Summary ---
print(f"\n{'=' * 40}")
mode = "APPLIED" if APPLY else "DRY RUN"
print(f"Summary ({mode}): {total_removed} items removed, {total_searches} searches triggered")
if not APPLY and total_removed > 0:
    print("Run with --apply to actually remove stuck items")
if waiting:
    print(f"Left for manual import: {len(waiting)} (Activity → Queue in Sonarr/Radarr)")
if local_faults:
    print(f"Left because this NAS could not import them: {len(local_faults)}")
if unread:
    print(f"NOT CHECKED: {', '.join(unread)} (its queue could not be read)")

# The weekly report. A download still waiting for a manual import is worth a
# push (warning); anything else is a routine note for the HA panel (info).
if waiting:
    n = len(waiting)
    names = [t for _, t in waiting]
    shown = ", ".join(names[:3]) + (f" and {n - 3} more" if n > 3 else "")
    apps = " / ".join(sorted({a for a, _ in waiting}))
    downloads, them = ("download", "it") if n == 1 else ("downloads", "them")
    notice = {
        "title": f"Still needs manual import: {n} {downloads}",
        "message": f"The weekly cleanup left {n} {downloads} waiting for a manual "
                   f"import: {shown}. Open {apps} → Activity → Queue and import {them}.",
        "level": "warning",
    }
else:
    notice = {
        "title": "Queue Cleanup",
        "message": f"Weekly queue cleanup completed. Check {NAS_STACK_DIR}/logs/queue-cleanup.log for details.",
        "level": "info",
    }
if local_faults:
    n = len(local_faults)
    text = (f"{n} finished {'download' if n == 1 else 'downloads'} could not be imported because of "
            f"the NAS, and {'was' if n == 1 else 'were'} left alone: "
            + "; ".join(f"{t} ({why})" for _, t, why in local_faults[:3])
            + (f"; and {n - 3} more" if n > 3 else "")
            + ". Check free space, folder permissions and that the media folder is there.")
    if waiting:
        notice["message"] += " " + text
    else:
        notice = {"title": f"The NAS could not import {n} {'download' if n == 1 else 'downloads'}",
                  "message": text, "level": "warning"}
if unread:
    text = f"The weekly cleanup could not read the queue in {' or '.join(unread)}, so nothing was checked there."
    if waiting or local_faults:
        notice["message"] += " " + text
    else:
        notice = {"title": "Queue cleanup could not run", "message": text + " Check that it is running.",
                  "level": "warning"}
with open(NOTICE_FILE, "w") as f:
    json.dump(notice, f, ensure_ascii=False)
sys.exit(3 if unread else 0)
PYEOF

# 3 means a queue could not be read; anything else is a crash before the notice
if [[ "$PY_STATUS" -ne 0 && "$PY_STATUS" -ne 3 ]]; then
  echo '{"title":"Queue cleanup could not run","message":"The weekly cleanup stopped with an error. See logs/queue-cleanup.log in the stack folder.","level":"warning"}' > "$NOTICE_FILE"
fi

# --- Optional: HA webhook notification ---
if $APPLY && [[ -n "${HA_WEBHOOK_URL:-}" ]]; then
  curl -s -m 10 -X POST "$HA_WEBHOOK_URL" \
    -H "Content-Type: application/json" \
    --data-binary "@$NOTICE_FILE" || true
fi

# --- Trim log file ---
if [[ -f "$LOG_FILE" ]]; then
  LINES=$(wc -l < "$LOG_FILE" 2>/dev/null || echo 0)
  if [[ "$LINES" -gt "$MAX_LOG_LINES" ]]; then
    TMPLOG=$(mktemp)
    tail -n "$MAX_LOG_LINES" "$LOG_FILE" > "$TMPLOG" && mv "$TMPLOG" "$LOG_FILE"
  fi
fi

if [[ "$PY_STATUS" -ne 0 ]]; then exit 1; fi
