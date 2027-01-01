#!/bin/bash
#
# Shared helper functions for configure-apps.sh
#
# Sourced by the main script — not meant to be run directly.
# Requires python3 for JSON parsing.

# ============================================
# JSON parsing
# ============================================

# General-purpose JSON extraction via python3
#
# Usage:
#   json_extract "$json" "print(data.get('id',''))"            — extract a value
#   json_extract "$json" "sys.exit(0 if condition else 1)"     — boolean check
#   json_extract "$json" "print(json.dumps(modified))"         — transform JSON
json_extract() {
    local json="$1" expr="$2"
    echo "$json" | python3 -c "
import sys, json
data = json.load(sys.stdin)
$expr
" 2>/dev/null
}

# ============================================
# Output helpers
# ============================================

log()   { echo "[configure] $1"; }
# In a dry run, ok() is reached only after the same state check a real run
# performs, and the write it would have followed was suppressed at the choke
# points (_api_request, bazarr_settings_post, and the few raw curl/docker
# sites in configure-apps.sh). So "Would:" here means "checked, and missing" —
# not "listed unconditionally", which is what the old early-return blocks did.
ok() {
    if [[ "${DRY_RUN:-false}" == "true" ]]; then
        echo "  [dry-run] Would: $1"; WOULD=$((WOULD + 1))
    else
        echo "  ✓ $1"; CONFIGURED=$((CONFIGURED + 1))
    fi
}
skip()  { echo "  - $1 (already configured)"; SKIPPED=$((SKIPPED + 1)); }
fail()  { echo "  ✗ $1"; FAILED=$((FAILED + 1)); }
info()  { echo "  $1"; }
# People paste --verbose output into issues, so secrets in it are masked: a key
# in a URL, and the values an app quotes back from what it was sent.
verbose() { [[ "${VERBOSE:-false}" == "true" ]] && echo "  [verbose] $1" | mask_secrets >&2; return 0; }
mask_secrets() {
    sed -E -e 's/(([Aa][Pp][Ii]_?[Kk][Ee][Yy]|[Tt][Oo][Kk][Ee][Nn]|[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd])=)[^]&"[:space:]]+/\1***/g' \
        -e 's/("([Aa][Pp][Ii]_?[Kk][Ee][Yy]|[Tt][Oo][Kk][Ee][Nn]|[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]|attemptedValue|value)"[[:space:]]*:[[:space:]]*")[^"]*"/\1***"/g'
}

# A value from the stack's .env (ENV_FILE, set by configure-apps.sh), the way
# Docker Compose reads it: the last line for the name wins, matching quotes
# around the value are dropped, and so is a comment after an unquoted one.
# Prints nothing when the file or the name is missing.
env_value() {
    local v
    [[ -f "${ENV_FILE:-}" ]] || return 0
    v=$(sed -n "s/^[[:space:]]*$1=//p" "$ENV_FILE" | tail -n 1 | tr -d '\r')
    case "$v" in
        \"*\"*) v=${v#\"}; v=${v%\"*} ;;
        \'*\'*) v=${v#\'}; v=${v%\'*} ;;
        *) v=$(printf '%s\n' "$v" | sed 's/[[:space:]]\{1,\}#.*$//; s/[[:space:]]*$//') ;;
    esac
    printf '%s\n' "$v"
}

# ============================================
# HTTP helpers
# ============================================

# Every request is bounded. API_TIMEOUT (default 60 s) caps the whole
# transfer, --connect-timeout 5 caps the handshake, and a single call can
# raise its own cap with API_MAX_TIME=<s> in front of it — the Bazarr
# language-profile write does (BAZARR_SCAN_TIMEOUT, default 600 s), because
# Bazarr rescans the whole library inside that request. Before this, one
# hung handler held the script open forever (Bazarr's Sonarr/Radarr SignalR
# restart, 2026-09-10), and the same class exists for every *arr write that
# runs a connection test before answering.
API_TIMEOUT="${API_TIMEOUT:-60}"
BAZARR_SCAN_TIMEOUT="${BAZARR_SCAN_TIMEOUT:-600}"
for _t in API_TIMEOUT BAZARR_SCAN_TIMEOUT; do
    if ! [[ "${!_t}" =~ ^[1-9][0-9]*$ ]]; then
        echo "ERROR: $_t must be a positive integer number of seconds, got '${!_t}'" >&2
        exit 1
    fi
done
unset _t

# Run curl once and expose the result. Sets HTTP_RC (curl's own exit code),
# HTTP_CODE and HTTP_BODY. Returns 0 only when an HTTP exchange completed;
# transport failures — refused, DNS, reset, timeout — return 1 with HTTP_RC
# set, and HTTP_CODE is never trusted on that path. That distinction is the
# whole point: curl still emits "000" for its -w write-out when the connection
# failed, and code that parsed the write-out alone treated "000" as an answer.
#
# Headers and bodies hold API keys and passwords, and every user on the machine
# can read a command line with `ps`. So they go in CURL_CONFIG, built with
# curl_option, which reaches curl on its standard input.
#
# Usage: CURL_CONFIG=$(curl_option header "$h") _curl_capture "$url" [curl args...]
curl_option() {
    printf '%s = "' "$1"
    printf '%s\n' "$2" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | awk 'NR > 1 { printf "\\n" } { printf "%s", $0 }'
    printf '"\n'
}
_curl_capture() {
    local url="$1"; shift
    local max_time="${API_MAX_TIME:-$API_TIMEOUT}"
    local response
    HTTP_RC=0; HTTP_CODE=""; HTTP_BODY=""
    # API_MAX_TIME is read straight from the environment, so it gets the same
    # check the knobs get at load: "0" would tell curl "no limit".
    if ! [[ "$max_time" =~ ^[1-9][0-9]*$ ]]; then
        echo "ERROR: API_MAX_TIME must be a positive integer number of seconds, got '${max_time}'" >&2
        HTTP_RC=2
        return 1
    fi
    response=$(printf '%s\n' "${CURL_CONFIG:-}" | curl -s --connect-timeout 5 --max-time "$max_time" -w '\n%{http_code}' -o - -K - "$@" "$url") || HTTP_RC=$?
    if [[ $HTTP_RC -ne 0 ]]; then
        if [[ $HTTP_RC -eq 28 ]]; then
            verbose "$url → no response within ${max_time}s (curl exit 28)"
        else
            verbose "$url → curl exit ${HTTP_RC}, no HTTP exchange"
        fi
        return 1
    fi
    # The write-out is the last line; everything before it is the body.
    HTTP_CODE=${response##*$'\n'}
    HTTP_BODY=${response%$'\n'*}
    return 0
}

# Usage: body=$(api_get "url" "header1" "header2" ...)
#        body=$(api_post "url" "application/json" '{"k":"v"}' "header1" ...)
#
# Returns 0 on a 2xx and 1 on anything else — never the HTTP status itself.
# The previous version ended with `return "$code"`, and bash reads "000" as
# 0: every write that failed at the transport layer reported ✓ and counted
# as configured. A timeout is a failure like any other here; HTTP_RC says
# which (28) for anyone who needs to know.
_api_request() {
    local method="$1" url="$2"; shift 2
    local config="" content_type="" data="" h
    if [[ "$method" != "GET" ]]; then content_type="$1"; data="$2"; shift 2; fi
    # Dry run: reads go through so state checks are real; writes are reported
    # as done without being sent.
    if [[ "${DRY_RUN:-false}" == "true" && "$method" != "GET" ]]; then return 0; fi
    for h in "$@"; do config+=$(curl_option header "$h")$'\n'; done
    if [[ -n "$content_type" ]]; then config+=$(curl_option header "Content-Type: $content_type")$'\n'; fi
    if [[ -n "$data" ]]; then config+=$(curl_option data-raw "$data")$'\n'; fi
    if ! CURL_CONFIG="$config" _curl_capture "$url" -X "$method"; then return 1; fi
    if [[ "$HTTP_CODE" =~ ^2 ]]; then
        echo "$HTTP_BODY"
        return 0
    fi
    [[ "$method" != "GET" ]] && echo "$HTTP_BODY"
    verbose "$method $url → HTTP $HTTP_CODE"
    verbose "Response: $HTTP_BODY"
    return 1
}

api_get()  { _api_request GET  "$@"; }
api_post() { _api_request POST "$@"; }
api_put()  { _api_request PUT  "$@"; }

# Why an API refused a write, for the end of a ✗ line: ": <reason>", or
# nothing when the body gives none. Sonarr and Radarr answer a failed
# validation with a list of {errorMessage}; others send {message}. A failed
# connection test quotes the URL it tried, SABnzbd's API key included, and
# people paste this output into issues, so keys are masked.
# Usage: resp=$(api_post ...) || fail "Thing: add it$(api_reason "$resp")"
api_reason() {
    local reason
    reason=$(json_extract "$1" "
import re
items = data if isinstance(data, list) else [data]
msgs = [str(i.get('errorMessage') or i.get('message') or '') for i in items if isinstance(i, dict)]
msgs = [re.sub(r'(?i)((?:api_?key|token|password)=)[^&\\s\\]]+', r'\\1***', m) for m in msgs if m]
print('; '.join(dict.fromkeys(msgs))[:300])") || true
    [[ -n "$reason" ]] && echo ": ${reason}"
    return 0
}

# Wait for a service to respond (default 180s wall-clock timeout, override with WAIT_TIMEOUT)
# 180s covers first-boot *arr DB migrations on slower NAS hardware.
# Accepts 2xx, 3xx, and 401 (auth required = service is up)
# Per-curl --max-time prevents one hung connection from eating the entire budget.
wait_for_service() {
    local name="$1" url="$2"
    local timeout=${WAIT_TIMEOUT:-180}
    local start=$SECONDS
    local deadline=$((SECONDS + timeout))
    local last_heartbeat=$SECONDS
    local code=""
    while (( SECONDS < deadline )); do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 --connect-timeout 2 "$url" 2>/dev/null)
        if [[ "$code" =~ ^[23] ]] || [[ "$code" == "401" ]]; then
            return 0
        fi
        if (( SECONDS - last_heartbeat >= 10 )); then
            info "Still waiting for $name ($((SECONDS - start))s/${timeout}s, last HTTP: ${code:-none})..."
            last_heartbeat=$SECONDS
        fi
        sleep 1
    done
    fail "$name not responding after ${timeout}s at $url (last HTTP code: ${code:-none})"
    return 1
}

# ============================================
# qBittorrent auth
# ============================================

# Authenticate to qBittorrent and write session cookie to file.
# Returns 0 on success, 1 on failure.
#
# Usage:
#   qbit_auth "$QBIT_URL" "$QBIT_USERNAME" "$QBIT_PASSWORD" "$COOKIE_FILE"
#
# Note: pause-resume.sh (runs inside Alpine container via /bin/sh) cannot
# source this helper. See that script for its own inline auth implementation.
qbit_auth() {
    local url="$1" username="$2" password="$3" cookie_file="$4"
    local response http_code body
    # The password goes in on standard input, off the command line.
    response=$(printf '%s' "$password" | curl -s -m 20 -w '\n%{http_code}' \
        -c "$cookie_file" \
        --data-urlencode "username=${username}" \
        --data-urlencode "password@-" \
        "${url}/api/v2/auth/login")
    http_code=$(echo "$response" | tail -1)
    body=$(echo "$response" | head -1)

    # qBittorrent answers /auth/login in different ways:
    #   204          5.2 and later: credentials accepted, session cookie issued
    #   401          5.2 and later: credentials rejected
    #   200 "Ok."    before 5.2: credentials accepted, session cookie issued
    #   200 "Fails." before 5.2: credentials rejected
    #   204          any: WebUI\AuthSubnetWhitelist covers the calling IP, so
    #                login was skipped entirely
    #
    # The 204 case is why this used to fail on the NAS: the whitelist covers
    # 10.10.0.0/24, so a perfectly good username and password came back 204
    # with an empty body and the old check — which demanded 200 and "Ok." —
    # reported an authentication failure.
    #
    # Do not read 204 as "credentials are correct". It isn't: a deliberately
    # wrong password returns 204 just the same, because nothing is checked.
    case "$http_code" in
        200) [[ "$body" == "Ok." ]] || return 1 ;;
        204) ;;
        *)   return 1 ;;
    esac

    # So confirm the API is genuinely usable rather than trusting the status
    # code. This is the part that can actually fail — on a 204 the cookie jar
    # is empty, and if the whitelist did not in fact authorise us this call
    # comes back 403 and we report failure instead of sailing on.
    local verify_code
    verify_code=$(curl -s -m 20 -o /dev/null -w '%{http_code}' \
        -b "$cookie_file" "${url}/api/v2/app/version")
    [[ "$verify_code" == "200" ]]
}

# ============================================
# Bazarr settings
# ============================================

# POST settings to Bazarr's /api/system/settings.
#
# Bazarr only accepts flat form keys ("settings-<section>-<field>"). A nested
# JSON body is answered with HTTP 204 and then silently discarded, so a step
# written that way reports success, writes nothing, and runs again — with a
# container restart — on every single run.
#
# Verified on the NAS 2026-08-17:
#   {"sonarr": {"http_timeout": 61}}          → 204, value unchanged (60)
#   settings-sonarr-http_timeout=120          → 204, value changed to 120
#   settings-sonarr-http_timeout=61           → 406, "must is_in [60, 120, ...]"
# The 406 is the tell: flat keys reach Bazarr's validator, a JSON blob never does.
#
# Usage:
#   bazarr_settings_post "$BASE" "$AUTH" "settings-sonarr-ip=sonarr" "settings-sonarr-port=8989"
#
# Returns 0 on a 2xx, 1 on any failure. On a timeout it prints the diagnosis
# itself — naming the bound that applied — so callers keep the plain
# `if bazarr_settings_post …; then ok … else fail …` shape and every call
# site gets the same explanation. The bound is API_TIMEOUT, or API_MAX_TIME
# when a call sets it (the language-profile write sets BAZARR_SCAN_TIMEOUT).
#
# The timeout is there because Bazarr can hold a settings POST open forever.
# save_settings() in app/config.py applies each key in memory, writes
# config.yaml, and then — still inside the request — calls
# sonarr_signalr_client.restart() when use_sonarr or the Sonarr
# ip/port/base_url/ssl/apikey changed (radarr_signalr_client likewise). The
# client's start() is `while not started: try connection.start() except
# ConnectionError: sleep(5)` with no attempt limit, so when Bazarr cannot
# reach Sonarr or Radarr the handler never returns. Seen on the NAS 2026-09-10
# against a throwaway bazarr:1.6.0 with no Sonarr on its network. Because the
# write happens before the restart, a timed-out POST has usually landed and
# the next run compares the live settings and skips — but "usually": the same
# exit fires if the connect itself stalls, when nothing was sent.
#
# Bazarr does NOT restart its process on a settings POST (read from v1.6.0:
# the only restarts on that path are the two SignalR clients). Everything
# this script writes is live as soon as the POST returns, so there is no
# container bounce after the Bazarr section.
bazarr_settings_post() {
    local BASE="$1" AUTH="$2"; shift 2
    local config kv
    config=$(curl_option header "$AUTH")$'\n'
    for kv in "$@"; do config+=$(curl_option data-urlencode "$kv")$'\n'; done

    # Dry run: never sent. A leaked POST would write config.yaml for real.
    if [[ "${DRY_RUN:-false}" == "true" ]]; then return 0; fi

    local max_time="${API_MAX_TIME:-$API_TIMEOUT}"
    if ! CURL_CONFIG="$config" _curl_capture "${BASE}/api/system/settings" -X POST; then
        if [[ $HTTP_RC -eq 28 ]]; then
            info "  Bazarr gave no answer within ${max_time}s. The write may have landed — re-run to check."
            if [[ "${API_MAX_TIME:-}" == "$BAZARR_SCAN_TIMEOUT" && "$max_time" == "$BAZARR_SCAN_TIMEOUT" ]]; then
                info "  This write makes Bazarr rescan the whole library before answering; BAZARR_SCAN_TIMEOUT raises the bound."
            else
                info "  If Bazarr cannot reach Sonarr/Radarr its handler blocks forever restarting its SignalR client; API_TIMEOUT raises the bound."
            fi
        fi
        return 1
    fi
    if [[ "$HTTP_CODE" =~ ^2 ]]; then return 0; fi
    verbose "POST ${BASE}/api/system/settings → HTTP $HTTP_CODE"
    verbose "Response: $HTTP_BODY"
    # A 406 names the field Bazarr's validator rejected — the one diagnostic
    # that has solved every wire-format problem here, so it is not gated on -v.
    if [[ "$HTTP_CODE" == "406" ]]; then info "  Bazarr rejected the settings (406): ${HTTP_BODY:0:200}"; fi
    return 1
}

# The apprise URL for Bazarr's JSON notifier that posts to a Home Assistant
# webhook (HA_WEBHOOK_URL, http[s]://<host>:<port>/api/webhook/<id>) with the
# body every sender uses: {"title", "message", "level"}, as application/json.
#
# The ":" arguments are apprise's payload remaps. ":type=level" renames the
# message type (Bazarr always sends "info") to `level`; an empty value drops
# the key, so `version` and `attachments` go. Checked against the apprise
# 1.11.0 bundled in Bazarr 1.6.2, 2026-11-07: the payload came out as exactly
# {"title", "message", "level": "info"}.
#
# Prints the URL; returns 1 for anything that isn't a webhook URL.
bazarr_ha_notifier_url() {
    local url="$1" scheme rest
    case "$url" in
        http://*)  scheme=json;  rest="${url#http://}" ;;
        https://*) scheme=jsons; rest="${url#https://}" ;;
        *) return 1 ;;
    esac
    [[ "$rest" =~ ^[^/?#]+/api/webhook/[^/?#]+$ ]] || return 1
    echo "${scheme}://${rest}?:type=level&:version=&:attachments="
}

# Where Bazarr's JSON notifier stands against the URL it should have. Prints
#   MATCH        enabled, with exactly this URL
#   OFF          this URL, but switched off (by hand: the script never does)
#   FOREIGN      a URL that isn't a Home Assistant webhook
#   NO_JSON      no JSON notifier in this Bazarr at all
#   <fields>     what differs: "enabled", "url" or both
# and nothing when the settings don't parse.
bazarr_notifier_state() {
    local settings="$1" want="$2"
    WANT="$want" json_extract "$settings" "
import os
want = os.environ['WANT']
rows = [p for p in data['notifications']['providers'] if p.get('name') == 'JSON']
if not rows:
    print('NO_JSON'); sys.exit()
url, enabled = rows[0].get('url') or '', rows[0].get('enabled') is True
if url and '/api/webhook/' not in url:
    print('FOREIGN')
elif url == want:
    print('MATCH' if enabled else 'OFF')
else:
    print(' '.join(([] if enabled else ['enabled']) + ['url']))"
}

# Point Bazarr's notifications at the stack's Home Assistant webhook.
#
# Usage:
#   ensure_bazarr_ha_notifier "$BASE" "$AUTH" "$settings" "$HA_WEBHOOK_URL"
#
# The script owns Bazarr's JSON notifier while it points at a Home Assistant
# webhook, so a stale one is replaced: on one install it was
# json://homeassistant.lan:8123/…, which from inside a container is Traefik's
# macvlan (docs/REFERENCE.md), and every notification was refused. A JSON
# notifier pointed anywhere else is someone's own, and one switched off by
# hand stays off; both are left alone rather than fought on every run.
#
# Bazarr's settings POST updates the notifier row by name and answers 204
# whether or not a row matched, so the result is read back, not trusted.
ensure_bazarr_ha_notifier() {
    local BASE="$1" AUTH="$2" settings="$3" webhook="$4"

    local want host state
    if ! want=$(bazarr_ha_notifier_url "$webhook"); then
        fail "Bazarr: notifications — HA_WEBHOOK_URL is not an http(s)://<host>:<port>/api/webhook/<id> URL"
        return
    fi
    host="${want#*://}"; host="${host%%/*}"

    state=$(bazarr_notifier_state "$settings" "$want")
    case "$state" in
        MATCH)   skip "Bazarr: notifications to Home Assistant at ${host}"; return ;;
        OFF)     info "Bazarr: notifications to Home Assistant are switched off in Bazarr — left off"; return ;;
        FOREIGN) info "Bazarr: notifications — its JSON notifier points somewhere other than a Home Assistant webhook — left alone"; return ;;
        NO_JSON) fail "Bazarr: notifications — this Bazarr has no JSON notifier"; return ;;
        "")      fail "Bazarr: could not compare notification settings"; return ;;
    esac

    local row
    row=$(WANT="$want" python3 -c 'import json, os; print(json.dumps({"name": "JSON", "enabled": True, "url": os.environ["WANT"]}))')
    if ! bazarr_settings_post "$BASE" "$AUTH" "notifications-providers=${row}"; then
        fail "Bazarr: point notifications at Home Assistant"
        return
    fi
    if [[ "${DRY_RUN:-false}" == "true" ]]; then
        ok "Bazarr: point notifications at Home Assistant at ${host} (${state})"
        return
    fi

    local after
    after=$(bazarr_notifier_state "$(api_get "${BASE}/api/system/settings" "$AUTH" || true)" "$want")
    if [[ "$after" == "MATCH" ]]; then
        ok "Bazarr: pointed notifications at Home Assistant at ${host} (${state})"
    else
        fail "Bazarr: notifications — the write was accepted but the notifier reads back as '${after:-unreadable}'"
    fi
}

# ============================================
# Custom formats
# ============================================

# Release titles that mean HDR10+: an explicit tag, or a bare "HDR" from a
# service that streams HDR10+ (Amazon, Apple TV+, Paramount+). The (?<!\[)
# keeps the file's own name out of it. Sonarr and Radarr name a file
# "[HDR10Plus]" from its mediainfo, and a custom format matches the file name
# as well as the release title. If the name matched, a scene "HDR" file would
# score below the release it came from once imported, every other release
# would then look like an upgrade, and each would be downloaded in turn.
HDR10PLUS_TITLE_RE='(?<!\[)\bhdr10(\+|p\b|[ .\-_]?plus\b)|\b(amzn|atvp|pmtp)\b.*\bhdr\b|\bhdr\b.*\b(amzn|atvp|pmtp)\b'

# Release titles that put a dub ahead of English: the dub is named first
# ("iTA-ENG", "Ita.Eng", "[TR-EN]") or the release is marked DUAL. Groups
# name the tracks in their order, so an English-first release ("Eng.Rus",
# "Eng.Fre.Ger...") is left alone. The (?<!^) keeps a film or show called
# "Dual" from matching its own title. A file's own name carries no language,
# so a file scores what its release did.
FOREIGN_DUB_TITLE_RE='\b(ita|tr|tur|spa|esp|fre|fra|ger|rus|ukr|hin|pol|por)[ .\-_]+eng?\b|(?<!^)\bdual\b'

# Remux titles, except those marked as converted to Dolby Vision Profile 8
# (HYBRID, P8, "For LG TVs"). A UHD Blu-ray remux keeps the disc's Profile 7:
# in one library 18 of 22 Dolby Vision remuxes were Profile 7 and this
# scores 20 of the 22 right (the misses: a file with no release name, and a
# Profile 8 BDRemux that Foreign dub first refuses anyway), while 46 of 47
# Dolby Vision Blu-ray encodes were Profile 8 or 10. The Jellyfin Android TV client on a Fire TV can't
# play Profile 7, so Jellyfin transcodes it and tone-maps the picture to SDR.
# The trailing (?![^\[]*\]) skips a "Remux" inside brackets, which is the
# file's own name ("[Remux-2160p]", "[Bluray-2160p Remux]"). A condition
# matches the release title or the file name, so without it a HYBRID remux
# would lose the 8.1 score once renamed and every other 8.1 release of the
# film would look like an upgrade.
REMUX_P7_TITLE_RE='^(?!.*\b(hybrid|p8|dvp8|for[ .\-_]?lg[ .\-_]?tvs?)\b).*\b(bd)?remux\b(?![^\[]*\])'

# Release titles with a DTS 6.1 track: DTS-HD MA 6.1, DTS 6.1 or DTS-ES. The
# track's core is 6.1 too, and the Jellyfin Android TV client on a Fire TV
# stopped at 0 ms on one (it passes DTS through as the core), where a 7.1
# track with a 5.1 core played. The (?<!\[) keeps a file's own "[DTS-HD MA
# 6.1]" name out of it, as with HDR10+, so a file scores what its release did
# and a 6.1 file arriving under a title that hid it can't set off a run of
# re-downloads. check-playback-formats.sh finds those files instead.
DTS_61_TITLE_RE='(?<!\[)\bdts([ .\-_]?(hd|ma|es))*[ .\-_]?6[ .]1\b|(?<!\[)\bdts[ .\-_]?es\b'

# The ids of the quality profiles this script may score: all of them, less the
# ones named in KEEP_QUALITY_PROFILES (comma-separated), which are yours. Fails
# when the list can't be read or is empty; prints nothing when every profile is
# kept.
#
# Usage: ids=$(profile_ids_to_score "$profiles_json")
profile_ids_to_score() {
    KEEP="${KEEP_QUALITY_PROFILES:-}" json_extract "$1" "
import os
keep = {n.strip() for n in os.environ['KEEP'].split(',')} - {''}
for p in data:
    if p.get('name') not in keep:
        print(p['id'])
sys.exit(0 if data else 1)"
}

# Say which profiles KEEP_QUALITY_PROFILES leaves alone in this app. A name
# found nowhere is said too: misspelt, it protects nothing.
#
# Usage: report_kept_profiles "$BASE" "$AUTH" "Radarr"
report_kept_profiles() {
    local BASE="$1" AUTH="$2" name="$3"
    [[ -n "${KEEP_QUALITY_PROFILES:-}" ]] || return 0

    local profiles line
    profiles=$(api_get "${BASE}/api/v3/qualityprofile" "$AUTH") || return 0
    KEEP="$KEEP_QUALITY_PROFILES" json_extract "$profiles" "
import os
have = {p.get('name') for p in data}
for n in dict.fromkeys(n.strip() for n in os.environ['KEEP'].split(',')):
    if n in have:
        print(f\"quality profile '{n}' left as you set it\")
    elif n:
        print(f\"no quality profile called '{n}' here to leave alone\")" | while IFS= read -r line; do
        info "- ${name}: ${line}"
    done
}

# Ensure a custom format exists, with these conditions, and is scored in
# every quality profile not named in KEEP_QUALITY_PROFILES.
#
# Usage:
#   ensure_custom_format "$BASE" "$AUTH" "Sonarr" "Reject ISO" -10000 "$specs_json"
#
# Idempotent on all three: the format is created when absent, its conditions
# are replaced when they differ from these (compared by name, type, negate,
# required and value), and a quality profile is only PUT when its score for
# the format is missing or wrong. The script owns the formats it names, so a
# condition edited by hand in the app is put back. Until conditions were
# compared, a regex changed here never reached a running service, and repo
# and live diverged without a word.
ensure_custom_format() {
    local BASE="$1" AUTH="$2" name="$3" cf_name="$4" cf_score="$5" cf_specs="$6"

    local formats cf_id
    formats=$(api_get "${BASE}/api/v3/customformat" "$AUTH") || true
    if ! json_extract "$formats" "sys.exit(0 if isinstance(data, list) else 1)"; then
        fail "${name}: ${cf_name} custom format (could not read its custom formats)"
        return
    fi
    cf_id=$(json_extract "$formats" "
ids = [c['id'] for c in data if c.get('name') == '''${cf_name}''']
print(ids[0] if ids else '')")

    if [[ -n "$cf_id" ]]; then
        local updated_cf cf_resp
        updated_cf=$(CF_SPECS="$cf_specs" json_extract "$formats" "
import os
want = json.loads(os.environ['CF_SPECS'])
cf = [c for c in data if c.get('id') == ${cf_id}][0]
def value(spec):
    fields = spec.get('fields') or []
    if isinstance(fields, dict):
        return fields.get('value')
    return next((f.get('value') for f in fields if f.get('name') == 'value'), None)
def norm(specs):
    return sorted(repr((s.get('name'), s.get('implementation'), bool(s.get('negate')),
                        bool(s.get('required')), value(s))) for s in specs)
if norm(cf.get('specifications') or []) != norm(want):
    cf['specifications'] = want
    print(json.dumps(cf))")
        if [[ -z "$updated_cf" ]]; then
            skip "${name}: ${cf_name} custom format"
        elif cf_resp=$(api_put "${BASE}/api/v3/customformat/${cf_id}" "application/json" "$updated_cf" "$AUTH"); then
            ok "${name}: updated ${cf_name} custom format's conditions"
        else
            fail "${name}: update ${cf_name} custom format's conditions$(api_reason "$cf_resp")"
        fi
    else
        local cf_payload cf_result
        cf_payload="{\"name\":\"${cf_name}\",\"includeCustomFormatWhenRenaming\":false,\"specifications\":${cf_specs}}"
        if [[ "${DRY_RUN:-false}" == "true" ]]; then
            # No id comes back from a write that was never sent. -1 matches no
            # profile's formatItems, so the loop below reports every profile as
            # needing the score — which is exactly what a real run would do.
            cf_id=-1
        else
            cf_result=$(api_post "${BASE}/api/v3/customformat" "application/json" "$cf_payload" "$AUTH") || true
            cf_id=$(json_extract "$cf_result" "print(data.get('id', ''))")
        fi
        if [[ -n "$cf_id" ]]; then
            ok "${name}: added ${cf_name} custom format"
        else
            fail "${name}: add ${cf_name} custom format$(api_reason "$cf_result")"
            return
        fi
    fi

    local profiles profile_ids
    profiles=$(api_get "${BASE}/api/v3/qualityprofile" "$AUTH") || true
    if ! profile_ids=$(profile_ids_to_score "$profiles"); then
        fail "${name}: score ${cf_name} (could not read its quality profiles)"
        return
    fi

    local pid profile updated_profile resp
    for pid in $profile_ids; do
        if ! profile=$(api_get "${BASE}/api/v3/qualityprofile/${pid}" "$AUTH"); then
            fail "${name}: score ${cf_name} in profile ${pid} (could not read the profile)"
            continue
        fi
        # Skip if already scored correctly
        if json_extract "$profile" "
items = data.get('formatItems', [])
match = [i for i in items if i.get('format') == ${cf_id}]
sys.exit(0 if match and match[0].get('score') == ${cf_score} else 1)"; then
            continue
        fi
        updated_profile=$(json_extract "$profile" "
items = [i for i in data.get('formatItems', []) if i.get('format') != ${cf_id}]
items.insert(0, {'format': ${cf_id}, 'name': '''${cf_name}''', 'score': ${cf_score}})
data['formatItems'] = items
print(json.dumps(data))")
        if resp=$(api_put "${BASE}/api/v3/qualityprofile/${pid}" "application/json" "$updated_profile" "$AUTH"); then
            ok "${name}: scored ${cf_name} at ${cf_score} in profile ${pid}"
        else
            fail "${name}: score ${cf_name} in profile ${pid}$(api_reason "$resp")"
        fi
    done
}

# Raise every quality profile's "Upgrade Until Custom Format Score" to at
# least the given score, except those named in KEEP_QUALITY_PROFILES.
#
# Usage:
#   ensure_cutoff_format_score "$BASE" "$AUTH" "Sonarr" 500
#
# Only ever raises. A profile already set higher (configarr's until_score,
# say) is left alone, so this never fights a deliberate choice.
ensure_cutoff_format_score() {
    local BASE="$1" AUTH="$2" name="$3" cutoff="$4"

    local profiles profile_ids
    profiles=$(api_get "${BASE}/api/v3/qualityprofile" "$AUTH") || true
    if ! profile_ids=$(profile_ids_to_score "$profiles"); then
        fail "${name}: upgrade until custom format score ${cutoff} (could not read its quality profiles)"
        return
    fi

    local pid profile updated_profile resp raised=0
    for pid in $profile_ids; do
        if ! profile=$(api_get "${BASE}/api/v3/qualityprofile/${pid}" "$AUTH"); then
            fail "${name}: profile ${pid}'s upgrade-until custom format score (could not read the profile)"
            raised=1
            continue
        fi
        if json_extract "$profile" "sys.exit(0 if data.get('cutoffFormatScore', 0) >= ${cutoff} else 1)"; then
            continue
        fi
        raised=1
        updated_profile=$(json_extract "$profile" "
data['cutoffFormatScore'] = ${cutoff}
print(json.dumps(data))")
        if resp=$(api_put "${BASE}/api/v3/qualityprofile/${pid}" "application/json" "$updated_profile" "$AUTH"); then
            ok "${name}: profile ${pid} upgrades until custom format score ${cutoff}"
        else
            fail "${name}: raise profile ${pid}'s upgrade-until custom format score to ${cutoff}$(api_reason "$resp")"
        fi
    done
    if [[ $raised -eq 0 ]]; then
        skip "${name}: upgrade until custom format score ${cutoff}"
    fi
}

# Set Settings → Media Management → "Propers and Repacks" to "Do not Prefer".
#
# Usage:
#   ensure_propers_not_preferred "$BASE" "$AUTH" "Sonarr"
#
# Any other mode compares a release's revision before its custom format score,
# so a PROPER outranks every score. The Repack/Proper formats scored in
# configure_arr_service rank repacks instead. Any other value is replaced,
# because no other mode lets those scores decide.
ensure_propers_not_preferred() {
    local BASE="$1" AUTH="$2" name="$3"

    local mm updated resp
    mm=$(api_get "${BASE}/api/v3/config/mediamanagement" "$AUTH") || true
    if ! json_extract "$mm" "sys.exit(0 if 'downloadPropersAndRepacks' in data else 1)"; then
        fail "${name}: read media management settings"
        return
    fi
    if json_extract "$mm" "sys.exit(0 if data['downloadPropersAndRepacks'] == 'doNotPrefer' else 1)"; then
        skip "${name}: propers and repacks ranked by score (Do not Prefer)"
        return
    fi
    updated=$(json_extract "$mm" "
data['downloadPropersAndRepacks'] = 'doNotPrefer'
print(json.dumps(data))")
    if resp=$(api_put "${BASE}/api/v3/config/mediamanagement" "application/json" "$updated" "$AUTH"); then
        ok "${name}: propers and repacks ranked by score (Do not Prefer)"
    else
        fail "${name}: set propers and repacks to Do not Prefer$(api_reason "$resp")"
    fi
}

# ============================================
# Delay profile
# ============================================

# Give Usenet a 30-minute head start over torrents.
#
# Usage:
#   ensure_delay_profile "$BASE" "$AUTH" "Sonarr"
#
# Sonarr and Radarr come with one delay profile, id 1: both protocols on,
# Usenet preferred, no delays, no tags. It is changed only while it still
# looks like that; any other delays or preference are the user's choice. A new
# profile is no use here: both apps refuse one without tags.
ensure_delay_profile() {
    local BASE="$1" AUTH="$2" name="$3"

    local delays state updated resp
    delays=$(api_get "${BASE}/api/v3/delayprofile" "$AUTH") || true
    state=$(json_extract "$delays" "
p = [d for d in data if d.get('id') == 1][0]
delay = (p['usenetDelay'], p['torrentDelay'])
usenet_first = (p['preferredProtocol'] == 'usenet' and p['enableUsenet'] and p['enableTorrent'] and not p.get('tags'))
if usenet_first and delay == (0, 0): print('DEFAULT')
elif usenet_first and delay == (0, 30): print('MATCH')
else: print('Usenet %d min, torrents %d min' % delay)")
    case "$state" in
        "")    fail "${name}: could not read its delay profile" ;;
        MATCH) skip "${name}: delay profile (Usenet 0, torrents 30 min)" ;;
        DEFAULT)
            updated=$(json_extract "$delays" "
p = [d for d in data if d.get('id') == 1][0]
p['torrentDelay'] = 30
print(json.dumps(p))")
            if resp=$(api_put "${BASE}/api/v3/delayprofile/1" "application/json" "$updated" "$AUTH"); then
                ok "${name}: set delay profile (Usenet 0, torrents 30 min)"
            else
                fail "${name}: set delay profile$(api_reason "$resp")"
            fi ;;
        *) info "- ${name}: delay profile left as you set it (${state})" ;;
    esac
}

# ============================================
# Download clients
# ============================================

# True when a refused connection test found warnings and nothing worse.
only_warnings() {
    json_extract "$1" "sys.exit(0 if isinstance(data, list) and data and all(f.get('isWarning') for f in data) else 1)"
}

# check_writable NAME PATH: can the app, as the user it runs as, use its media
# folder? The app's API calls a folder it can't open "accessible", because that
# only means it exists. Without -u this would ask as root, which can open it.
check_writable() {
    local container rc=0
    container=$(tr '[:upper:]' '[:lower:]' <<< "$1")
    docker exec -u abc "$container" sh -c '[ -r "$1" ] && [ -w "$1" ] && [ -x "$1" ]' sh "$2" >/dev/null 2>&1 || rc=$?
    case "$rc" in
        0) verbose "$1 can write to $2" ;;
        1) fail "$1 can't write to $2, so it can't add anything there. See \"Can't Write to Its Media Folder\" in docs/TROUBLESHOOTING.md" ;;
        *) fail "$1: could not check that it can write to $2" ;;
    esac
}

# Add qBittorrent or SABnzbd to an app, or test the one that is there.
#
# Usage:
#   ensure_download_client "$BASE/api/v3" "$AUTH" "Sonarr" qBittorrent \
#       '{"host":"gluetun","port":8085,...}'
#
# The fields are everything but the login, which comes from QBIT_USERNAME and
# QBIT_PASSWORD, or SABNZBD_API_KEY.
#
# An existing client is tested through the app, because one that is there but
# can't log in is not "already configured". Its password is replaced only when
# the test fails and QBIT_PASSWORD was given for this run
# (QBIT_PASSWORD_GIVEN), and only if the new one passes the same test.
#
# A password qBittorrent made up for one session (QBIT_PASSWORD_TEMPORARY) is
# never stored: it stops working when qBittorrent restarts.
ensure_download_client() {
    local API="$1" AUTH="$2" name="$3" client="$4" fields="$5"

    local clients existing
    clients=$(api_get "${API}/downloadclient" "$AUTH") || true
    existing=$(DC_CLIENT="$client" json_extract "$clients" "
import os
print(json.dumps(next((c for c in data if (c.get('name') or '').lower() == os.environ['DC_CLIENT'].lower()), None)))")
    if [[ -z "$existing" ]]; then
        fail "${name}: ${client} download client (could not read its download clients)"
        return
    fi

    local payload resp
    if [[ "$existing" == "null" ]]; then
        if [[ "$client" == "qBittorrent" ]] && { [[ -z "${QBIT_PASSWORD:-}" ]] || ${QBIT_PASSWORD_TEMPORARY:-false}; }; then
            fail "${name}: qBittorrent not added. Set your own password in qBittorrent, then run: QBIT_PASSWORD='yourpassword' ./scripts/configure-apps.sh"
            return
        fi
        payload=$(DC_CLIENT="$client" DC_FIELDS="$fields" DC_USER="${QBIT_USERNAME:-}" DC_PASS="${QBIT_PASSWORD:-}" DC_KEY="${SABNZBD_API_KEY:-}" python3 -c '
import json, os
e = os.environ
torrent = e["DC_CLIENT"] == "qBittorrent"
fields = json.loads(e["DC_FIELDS"])
fields.update({"username": e["DC_USER"], "password": e["DC_PASS"]} if torrent else {"apiKey": e["DC_KEY"]})
implementation = "QBittorrent" if torrent else "Sabnzbd"
print(json.dumps({
    "enable": True, "protocol": "torrent" if torrent else "usenet", "priority": 1,
    "name": e["DC_CLIENT"], "implementation": implementation, "configContract": implementation + "Settings",
    "categories": [], "tags": [],
    "fields": [{"name": k, "value": v} for k, v in fields.items()]}))')
        if resp=$(api_post "${API}/downloadclient" "application/json" "$payload" "$AUTH"); then
            ok "${name}: added ${client} download client"
        else
            fail "${name}: add ${client} download client$(api_reason "$resp")"
        fi
        return
    fi

    if json_extract "$existing" "sys.exit(0 if data.get('enable') is False else 1)"; then
        info "- ${name}: ${client} download client is switched off, left alone"
        return
    fi
    # The test can add a missing category to qBittorrent, so not in a dry run.
    if [[ "${DRY_RUN:-false}" == "true" ]]; then
        skip "${name}: ${client} download client, connection not tested in a dry run"
        return
    fi
    if resp=$(api_post "${API}/downloadclient/test" "application/json" "$existing" "$AUTH") || only_warnings "$resp"; then
        skip "${name}: ${client} download client"
        return
    fi

    local why
    why=$(api_reason "$resp")
    if [[ "$client" != "qBittorrent" ]]; then
        fail "${name}: ${client} download client is there but its connection test failed${why}"
        return
    fi
    if ! ${QBIT_PASSWORD_GIVEN:-false}; then
        fail "${name}: qBittorrent download client is there but its connection test failed${why}. If you changed qBittorrent's password, run: QBIT_PASSWORD='yourpassword' ./scripts/configure-apps.sh"
        return
    fi
    # A client that logs in with an API key has no password to repair.
    payload=$(DC_USER="${QBIT_USERNAME:-}" DC_USER_GIVEN="${QBIT_USERNAME_GIVEN:-false}" DC_PASS="$QBIT_PASSWORD" json_extract "$existing" "
import os
fields = {f['name']: f for f in data['fields']}
if fields.get('apiKey', {}).get('value'): sys.exit(1)
fields['password']['value'] = os.environ['DC_PASS']
if os.environ['DC_USER_GIVEN'] == 'true' or not fields['username'].get('value'):
    fields['username']['value'] = os.environ['DC_USER']
print(json.dumps(data))")
    if [[ -z "$payload" ]]; then
        fail "${name}: qBittorrent download client is there but its connection test failed${why}"
    elif ! resp=$(api_post "${API}/downloadclient/test" "application/json" "$payload" "$AUTH") && ! only_warnings "$resp"; then
        fail "${name}: qBittorrent download client fails its connection test with this QBIT_PASSWORD too$(api_reason "$resp")"
    # forceSave: it has just been tested, and a warning would refuse the save.
    elif resp=$(api_put "${API}/downloadclient/$(json_extract "$existing" "print(data['id'])")?forceSave=true" "application/json" "$payload" "$AUTH"); then
        ok "${name}: gave its qBittorrent download client the new password"
    else
        fail "${name}: give its qBittorrent download client the new password$(api_reason "$resp")"
    fi
}

# ============================================
# qBittorrent preferences
# ============================================

# Never let through in a torrent; see configure_qbittorrent.
QBIT_EXCLUDED_NAMES='*.exe *.scr *.bat *.cmd *.com *.msi *.lnk *.vbs *.ps1 *.jar'

# What to change in qBittorrent's preferences, as the JSON its API takes, or
# MATCH. Prints nothing when they can't be read.
#
# Two things are always enforced: the VPN interface, and the blocked file
# names, with any of the user's own kept. The rest are set once, on the first
# run, and only where qBittorrent's own default is still there. None of the
# blocked names being there is what marks a first run: after it, a setting
# back at its default is someone's choice.
qbit_preference_changes() {
    QBIT_EXCLUDED_NAMES="$QBIT_EXCLUDED_NAMES" json_extract "$1" "
import os
if 'current_network_interface' not in data: sys.exit(1)
change = {}
if data['current_network_interface'] != 'tun0':
    change.update(current_network_interface='tun0', current_interface_address='')
want = os.environ['QBIT_EXCLUDED_NAMES'].split()
have = [n for n in (data.get('excluded_file_names') or '').splitlines() if n.strip()]
lower = [n.strip().lower() for n in have]
missing = [n for n in want if n not in lower]
if missing or not data.get('excluded_file_names_enabled'):
    change.update(excluded_file_names_enabled=True, excluded_file_names='\n'.join(have + missing))
if len(missing) == len(want):
    for key, default, value in (
            ('auto_tmm_enabled', False, True), ('upnp', True, False),
            ('max_active_downloads', 3, 5), ('max_active_torrents', 5, 10), ('max_active_uploads', 3, 5)):
        if data.get(key) == default: change[key] = value
    if data.get('max_inactive_seeding_time_enabled') is False:
        change.update(max_inactive_seeding_time_enabled=True, max_inactive_seeding_time=30)
print(json.dumps(change) if change else 'MATCH')"
}

# ============================================
# Prowlarr's FlareSolverr proxy
# ============================================

# Prowlarr sends an indexer through FlareSolverr only when the two share a
# tag, and an untagged proxy is switched off. So the proxy gets one, called
# flaresolverr; the user puts it on each indexer that needs it.
#
# Usage: ensure_flaresolverr_proxy "$BASE" "$AUTH"
ensure_flaresolverr_proxy() {
    local BASE="$1" AUTH="$2"

    local proxies proxy
    proxies=$(api_get "${BASE}/api/v1/indexerProxy" "$AUTH") || true
    proxy=$(json_extract "$proxies" "
print(json.dumps(next((p for p in data if p.get('implementation') == 'FlareSolverr' or (p.get('name') or '').lower() == 'flaresolverr'), None)))")
    if [[ -z "$proxy" ]]; then
        fail "Prowlarr: FlareSolverr proxy (could not read its indexer proxies)"
        return
    fi
    if json_extract "$proxy" "sys.exit(0 if data and data.get('tags') else 1)"; then
        skip "Prowlarr: FlareSolverr proxy"
        return
    fi

    local tags tag_id resp payload
    tags=$(api_get "${BASE}/api/v1/tag" "$AUTH") || true
    if ! tag_id=$(json_extract "$tags" "print(next((t['id'] for t in data if t.get('label') == 'flaresolverr'), ''))"); then
        fail "Prowlarr: FlareSolverr proxy (could not read its tags)"
        return
    fi
    if [[ -z "$tag_id" ]]; then
        if [[ "${DRY_RUN:-false}" == "true" ]]; then
            tag_id=0
        else
            resp=$(api_post "${BASE}/api/v1/tag" "application/json" '{"label":"flaresolverr"}' "$AUTH") || true
            tag_id=$(json_extract "$resp" "print(data['id'])")
            if [[ -z "$tag_id" ]]; then
                fail "Prowlarr: add the flaresolverr tag$(api_reason "$resp")"
                return
            fi
        fi
    fi

    if [[ "$proxy" == "null" ]]; then
        payload='{"name":"FlareSolverr","implementation":"FlareSolverr","configContract":"FlareSolverrSettings","fields":[{"name":"host","value":"http://localhost:8191"},{"name":"requestTimeout","value":60}],"tags":['"$tag_id"']}'
        if resp=$(api_post "${BASE}/api/v1/indexerProxy" "application/json" "$payload" "$AUTH"); then
            ok "Prowlarr: added FlareSolverr proxy, with the tag flaresolverr"
        else
            fail "Prowlarr: add FlareSolverr proxy$(api_reason "$resp")"
        fi
        return
    fi
    payload=$(json_extract "$proxy" "data['tags'] = [${tag_id}]; print(json.dumps(data))")
    if resp=$(api_put "${BASE}/api/v1/indexerProxy/$(json_extract "$proxy" "print(data['id'])")" "application/json" "$payload" "$AUTH"); then
        ok "Prowlarr: gave its FlareSolverr proxy the tag flaresolverr"
    else
        fail "Prowlarr: give its FlareSolverr proxy a tag$(api_reason "$resp")"
    fi
}

# ============================================
# Shared Sonarr/Radarr configuration
# ============================================

# Configure an *arr service (Sonarr or Radarr)
#
# Arguments:
#   $1 = name              — "Sonarr" or "Radarr"
#   $2 = port              — 8989 or 7878
#   $3 = api_key           — API key for the service
#   $4 = root_path         — /data/media/tv or /data/media/movies
#   $5 = category          — qBit category: "tv" or "movies"
#   $6 = naming_check      — field to check: "renameEpisodes" or "renameMovies"
#   $7 = metadata_fields   — JSON array of metadata field objects
#   $8 = naming_payload    — full JSON payload for naming config
#
# Requires globals: NAS_IP, DRY_RUN, SABNZBD_RUNNING, SABNZBD_API_KEY, and the
#                   QBIT_* ones ensure_download_client reads
configure_arr_service() {
    local name="$1"
    local port="$2"
    local api_key="$3"
    local root_path="$4"
    local category="$5"
    local naming_check="$6"
    local metadata_fields="$7"
    local naming_payload="$8"

    log "Configuring ${name}..."

    if [[ -z "$api_key" ]]; then
        fail "${name}: no API key, skipping"
        return
    fi

    local BASE="http://${NAS_IP}:${port}"
    local AUTH="X-Api-Key: ${api_key}"

    if ! wait_for_service "$name" "${BASE}/api/v3/health"; then return; fi

    # Derive category field names from category
    local cat_field priority_recent priority_older
    if [[ "$category" == "tv" ]]; then
        cat_field="tvCategory"
        priority_recent="recentTvPriority"
        priority_older="olderTvPriority"
    else
        cat_field="movieCategory"
        priority_recent="recentMoviePriority"
        priority_older="olderMoviePriority"
    fi

    # --- Root folder ---
    local roots
    roots=$(api_get "${BASE}/api/v3/rootfolder" "$AUTH") || true
    if json_extract "$roots" "sys.exit(0 if any(r.get('path') == '${root_path}' for r in data) else 1)"; then
        skip "${name}: root folder ${root_path}"
    else
        local root_resp
        if root_resp=$(api_post "${BASE}/api/v3/rootfolder" "application/json" "{\"path\":\"${root_path}\"}" "$AUTH"); then
            ok "${name}: added root folder ${root_path}"
        else
            fail "${name}: add root folder ${root_path}$(api_reason "$root_resp")"
        fi
    fi
    check_writable "$name" "$root_path"

    # --- Download client: qBittorrent ---
    # Sonarr/Radarr sit on the bridge; the clients listen inside gluetun's
    # namespace, so they are reached by gluetun's name, never `localhost`
    # (docs/UPGRADING.md, v1.7.22 → v1.7.23). Prowlarr, which shares that namespace,
    # is the one that uses localhost — see configure_prowlarr.
    ensure_download_client "${BASE}/api/v3" "$AUTH" "$name" qBittorrent \
        "{\"host\":\"gluetun\",\"port\":8085,\"${cat_field}\":\"${category}\",\"${priority_recent}\":0,\"${priority_older}\":0,\"initialState\":0,\"sequentialOrder\":false,\"firstAndLast\":false}"

    # --- Download client: SABnzbd (if running) ---
    if $SABNZBD_RUNNING && [[ -n "$SABNZBD_API_KEY" ]]; then
        ensure_download_client "${BASE}/api/v3" "$AUTH" "$name" SABnzbd \
            "{\"host\":\"gluetun\",\"port\":8080,\"${cat_field}\":\"${category}\",\"${priority_recent}\":-100,\"${priority_older}\":-100}"
    fi

    # --- NFO Metadata ---
    local metadata
    metadata=$(api_get "${BASE}/api/v3/metadata" "$AUTH") || true
    local meta_id
    meta_id=$(json_extract "$metadata" "
xbmc = [m for m in data if m.get('implementation') == 'XbmcMetadata']
print(xbmc[0]['id'] if xbmc else '')")
    if [[ -n "$meta_id" ]]; then
        local meta_enabled
        meta_enabled=$(json_extract "$metadata" "
xbmc = [m for m in data if m.get('implementation') == 'XbmcMetadata']
print(str(xbmc[0].get('enable', False)).lower() if xbmc else 'false')")
        if [[ "$meta_enabled" == "true" ]]; then
            skip "${name}: NFO metadata"
        else
            local meta_payload="{\"enable\":true,\"name\":\"Kodi (XBMC) / Emby\",\"id\":${meta_id},\"fields\":${metadata_fields},\"implementation\":\"XbmcMetadata\",\"configContract\":\"XbmcMetadataSettings\"}"
            local meta_resp
            if meta_resp=$(api_put "${BASE}/api/v3/metadata/${meta_id}" "application/json" "$meta_payload" "$AUTH"); then
                ok "${name}: enabled NFO metadata"
            else
                fail "${name}: enable NFO metadata$(api_reason "$meta_resp")"
            fi
        fi
    fi

    # --- Naming ---
    local naming
    naming=$(api_get "${BASE}/api/v3/config/naming" "$AUTH") || true
    local rename_enabled
    rename_enabled=$(json_extract "$naming" "print(str(data.get('${naming_check}', False)).lower())")
    # The PUT is validated as a whole config, so the TRaSH formats are laid
    # over what the app holds rather than sent alone. Sent alone they had no
    # id, and Sonarr also wants specialsFolderFormat, so both apps answered
    # 400 on every install still on default naming (issue #99). An install
    # renamed by hand was skipped, which is why this went unseen.
    if [[ "$rename_enabled" == "true" ]]; then
        skip "${name}: TRaSH naming (already customised)"
    else
        local merged_naming naming_resp
        merged_naming=$(json_extract "[${naming:-null}, ${naming_payload}]" "cur, new = data; assert isinstance(cur, dict) and cur.get('id'); cur.update(new); print(json.dumps(cur))")
        if [[ -z "$merged_naming" ]]; then
            fail "${name}: set TRaSH naming scheme (could not read its current naming config)"
        elif naming_resp=$(api_put "${BASE}/api/v3/config/naming" "application/json" "$merged_naming" "$AUTH"); then
            ok "${name}: set TRaSH naming scheme"
        else
            fail "${name}: set TRaSH naming scheme$(api_reason "$naming_resp")"
        fi
    fi

    report_kept_profiles "$BASE" "$AUTH" "$name"

    # --- Custom Format: Reject ISO ---
    ensure_custom_format "$BASE" "$AUTH" "$name" "Reject ISO" -10000 \
        '[{"name":"ISO","implementation":"ReleaseTitleSpecification","negate":false,"required":true,"fields":[{"name":"value","value":"\\.iso$"}]}]'

    # --- Custom Formats: Dolby Vision profile handling ---
    #
    # Profile 5 encodes its base layer as IPT-PQ-C2, which is meaningless
    # unless a player applies the Dolby Vision RPU. Players that don't (the
    # Jellyfin Android TV client among them) render it with a green/magenta
    # cast — sharp picture, badly wrong colour. Profile 8.1 carries a standard
    # HDR10 base layer, so it degrades cleanly on any HDR10 display.
    #
    # Release titles are the only signal available here: *arr custom formats
    # cannot inspect the Dolby Vision configuration record. "DV" with no HDR
    # token means Profile 5; "DV" plus an HDR token means 8.1. Disc sources are
    # excluded from the penalty because UHD Blu-ray Dolby Vision is Profile 7,
    # whose base layer is HDR10-compatible — penalising those would trade good
    # remuxes for worse WEB rips.
    #
    # With minFormatScore at 0 the -1000 is a functional reject, not just a
    # preference: Profile 5 releases are refused and the next-best release is
    # taken instead.
    #
    # Profile 7 isn't penalised, but nor does it earn the 8.1 score: a remux
    # title says "DV HDR10" too, and with the bonus every Profile 7 remux
    # outscored a plain HDR10 one. Played on a Fire TV in the Jellyfin client,
    # the HDR10 remux direct-plays in HDR while the Profile 7 remux is
    # transcoded and tone-mapped to SDR (Coraline, Zootopia, The Lighthouse,
    # 2026-11-10). A remux marked as converted to 8.1 keeps the score.
    local dv_token='{"name":"Dolby Vision","implementation":"ReleaseTitleSpecification","negate":false,"required":true,"fields":[{"name":"value","value":"\\b(dv|dovi|dolby[ .\\-_]?vision)\\b"}]}'
    local hdr_yes='{"name":"HDR10 base layer","implementation":"ReleaseTitleSpecification","negate":false,"required":true,"fields":[{"name":"value","value":"\\bhdr|\\bhlg\\b|\\bpq\\b"}]}'
    local hdr_no='{"name":"No HDR10 fallback","implementation":"ReleaseTitleSpecification","negate":true,"required":true,"fields":[{"name":"value","value":"\\bhdr|\\bhlg\\b|\\bpq\\b"}]}'
    local disc_no='{"name":"Not a disc source","implementation":"ReleaseTitleSpecification","negate":true,"required":true,"fields":[{"name":"value","value":"\\b(blu-?ray|remux|bdrip|bdremux)\\b"}]}'
    local remux_p7_no="{\"name\":\"Not a Profile 7 remux\",\"implementation\":\"ReleaseTitleSpecification\",\"negate\":true,\"required\":true,\"fields\":[{\"name\":\"value\",\"value\":\"${REMUX_P7_TITLE_RE//\\/\\\\}\"}]}"

    # CAPABLE_PLAYER=true says the player handles Profile 5, HDR10+ and DTS 6.1
    # (an mpv-based Jellyfin client on a Dolby Vision box does), so none of the
    # three is refused. Profile 5 then scores above plain HDR10, because it
    # plays as Dolby Vision, and below 8.1, which any other player can show
    # too. The other two score 0: no reason to refuse them or to seek them.
    # The formats stay, so switching back only changes their scores.
    local dv81_score=500 dv5_score=-1000 hdr10p_score=-1000 dts61_score=-1000
    if [[ "${CAPABLE_PLAYER:-}" == "true" ]]; then
        dv5_score=100 hdr10p_score=0 dts61_score=0
    fi
    ensure_custom_format "$BASE" "$AUTH" "$name" "DV (Profile 5)" "$dv5_score" \
        "[${dv_token},${hdr_no},${disc_no}]"
    ensure_custom_format "$BASE" "$AUTH" "$name" "DV HDR10 (Profile 8.1)" "$dv81_score" \
        "[${dv_token},${hdr_yes},${remux_p7_no}]"

    # --- Custom Format: HDR10+ with no Dolby Vision ---
    #
    # HDR10+ sits on an HDR10 base layer, yet a display with HDR10 and no
    # HDR10+ doesn't get direct play: Jellyfin transcodes it, and on a Fire
    # TV Cube driving an LG BX that froze within seconds. With Dolby Vision
    # alongside, the player takes the DV and plays it.
    #
    # Titles rarely say so. Of 68 HDR10+-only files in one library, 2 titles
    # said HDR10+ and 66 said "HDR", so the streaming service is the second
    # signal: Amazon's "HDR" was HDR10+ 36 times in 37, Apple TV+'s and
    # Paramount+'s every time, Netflix's never. Scene titles name no service
    # and split 27 HDR10+ to 25 HDR10, so they are left alone, because
    # refusing them would refuse good HDR10 too. The Dolby Vision upgrade
    # below is the way out for those. Against that library this refuses 40 of
    # the 68 and one HDR10 file (an Amazon WEBRip re-encode), and nothing else.
    local dv_no='{"name":"No Dolby Vision","implementation":"ReleaseTitleSpecification","negate":true,"required":true,"fields":[{"name":"value","value":"\\b(dv|dovi|dolby[ .\\-_]?vision)\\b"}]}'
    local hdr10p_yes="{\"name\":\"HDR10+\",\"implementation\":\"ReleaseTitleSpecification\",\"negate\":false,\"required\":true,\"fields\":[{\"name\":\"value\",\"value\":\"${HDR10PLUS_TITLE_RE//\\/\\\\}\"}]}"
    ensure_custom_format "$BASE" "$AUTH" "$name" "HDR10+ (no DV)" "$hdr10p_score" \
        "[${hdr10p_yes},${dv_no}]"

    # --- Custom Format: DTS 6.1 ---
    #
    # X-Men: The Last Stand as a DTS-HD MA 6.1 remux stopped at 0 ms in the
    # Jellyfin Android TV client on a Fire TV, every time, though ffmpeg
    # decoded the whole track clean. The client passes DTS through as the
    # core, and this core is 6.1. A DTS-HD MA 7.1 film, with a 5.1 core,
    # played. With minFormatScore at 0 the -1000 refuses the release, and the
    # next one is taken: for that film, a DD 5.1 encode of the same disc.
    local dts61="{\"name\":\"DTS 6.1\",\"implementation\":\"ReleaseTitleSpecification\",\"negate\":false,\"required\":true,\"fields\":[{\"name\":\"value\",\"value\":\"${DTS_61_TITLE_RE//\\/\\\\}\"}]}"
    ensure_custom_format "$BASE" "$AUTH" "$name" "DTS 6.1" "$dts61_score" \
        "[${dts61}]"

    # --- Custom Format: foreign dub ahead of the English track ---
    #
    # Italian, Turkish and Brazilian groups (CYBER, NAHOM, MeM, TURG,
    # TOSSATO, BiOMA) re-release English films and shows with their own dub
    # as the first and default audio track, their forced subtitles on by
    # default and, at times, English subtitles OCR'd badly from the disc. A
    # player starts it in Italian. Against one library the title regex
    # matched 25 of 192 films and 59 of 1,408 episodes, and every one of
    # them came with a dub as the default track (12 episodes had since been
    # fixed by hand).
    #
    # Quality is ranked before score, so without this a dual-audio "BDRemux"
    # beats every English encode, and ties with a proper English remux at
    # score 0. In Sonarr most of the 59 were grabbed as upgrades, because the
    # group had rebuilt the Dolby Vision 8.1 picture and scored +500. With
    # minFormatScore at 0 the -1000 refuses the release outright, the 8.1
    # ones too: playing in English counts for more than the picture.
    #
    # It goes by title, not by the Language condition. In Radarr that
    # condition reads a file's languages from its mediainfo, which takes in
    # the extra dubs on ordinary English remuxes too (46 of the 192 films),
    # so every remux would score -1000 against an English-only release and
    # be upgraded again and again.
    #
    # Sonarr gets it too. It was once left out on the grounds that a
    # foreign-language show leads with its original track, but these groups
    # put their own dub first whatever the show's language: a Korean show in
    # that library had a file that started in French.
    local dub_first="{\"name\":\"Dub named before English, or DUAL\",\"implementation\":\"ReleaseTitleSpecification\",\"negate\":false,\"required\":true,\"fields\":[{\"name\":\"value\",\"value\":\"${FOREIGN_DUB_TITLE_RE//\\/\\\\}\"}]}"
    ensure_custom_format "$BASE" "$AUTH" "$name" "Foreign dub first" -1000 \
        "[${dub_first}]"

    # --- Custom Format: 4K remux (Radarr) ---
    #
    # A Fire TV Cube 3rd gen has a 10/100 Ethernet port, and Kodi on it
    # stalls on 4K remuxes. In one library the 25 4K remuxes averaged 43 to
    # 95 Mbps (median 62), with peaks above that, where the median 4K Blu-ray
    # encode was 21 Mbps. Twelve of the 25 also kept the disc's Dolby Vision
    # Profile 7, which the Jellyfin Android TV client can't play: Jellyfin
    # transcodes it and tone-maps the picture to SDR.
    #
    # Radarr ranks quality before score, and Remux-2160p ranks above
    # Bluray-2160p, so a remux beat every encode whatever the formats scored,
    # and a mild negative score would change nothing. With minFormatScore at
    # 0 the -1000 refuses them outright, Dolby Vision 8.1 remuxes (+500)
    # included.
    #
    # Unticking Remux-2160p in the profile would refuse them too. A format is
    # used because it is safe on any profile (Radarr rejects a profile whose
    # cutoff, or only allowed quality, is no longer allowed), and it is how
    # this script refuses every other release the client can't play.
    #
    # It matches the parsed quality, so a file already on disk from a 4K
    # remux scores -1000 too. Nothing replaces it on its own: every encode
    # ranks below Remux-2160p, and a lower quality is never an upgrade. An
    # encode grabbed from the film's interactive search is refused at import
    # for the same reason, so it goes in by Manual Import, which replaces
    # the remux and deletes it.
    #
    # CAPABLE_PLAYER doesn't lift this one: it says what the player can decode,
    # not what its network port can carry. To take 4K remuxes, make a profile
    # for them and name it in KEEP_QUALITY_PROFILES.
    #
    # Radarr only. Sonarr's Bluray-2160p Remux needs a Source condition in
    # place of Radarr's Quality Modifier.
    if [[ "$name" == "Radarr" ]]; then
        ensure_custom_format "$BASE" "$AUTH" "$name" "Remux 2160p" -1000 \
            '[{"name":"2160p","implementation":"ResolutionSpecification","negate":false,"required":true,"fields":[{"name":"value","value":2160}]},{"name":"Remux","implementation":"QualityModifierSpecification","negate":false,"required":true,"fields":[{"name":"value","value":5}]}]'
    fi

    # --- Keep upgrading until a file scores as Dolby Vision 8.1 ---
    #
    # The score above only ranks releases at grab time. Profiles are created
    # with an "Upgrade Until Custom Format Score" of 0, so a file that meets
    # the quality cutoff at score 0 is finished: when a Profile 8.1 release
    # turns up later, nothing replaces it. That stranded HDR10+-only 4K WEB
    # files, which a display with HDR10 but no HDR10+ can't direct-play.
    # Jellyfin transcodes or remuxes them instead, and on a Fire TV playback
    # froze within seconds, while the same episode as DV + HDR10+
    # direct-played.
    #
    # The format above refuses the releases whose titles give them away. The
    # rest say only "HDR", and their HDR10+ metadata shows up in the file's
    # own mediainfo only after import. For those, upgrading on the Dolby
    # Vision score is the lever that works.
    #
    # It can't loop. An upgrade must raise the score, and the only formats
    # scored above 0 are 8.1, the repack formats below and, with
    # CAPABLE_PLAYER, Profile 5, which all score less than 8.1 does. So a file climbs at most a few steps, and an 8.1 file sits
    # at the cutoff and stays there. A file scores at least what its release
    # did (the formats match the stored release title as well as the file
    # name), so importing never drops it back below a release it came from.
    ensure_cutoff_format_score "$BASE" "$AUTH" "$name" "$dv81_score"

    # --- Propers and repacks: ranked by score, below Dolby Vision 8.1 ---
    #
    # The default "Prefer and Upgrade" compares a release's revision before
    # any custom format score. For an episode of an Apple TV+ show Sonarr
    # grabbed a scene PROPER titled only "HDR" (score 0: a scene title names
    # no service, so the HDR10+ format above can't judge it) over seven Dolby
    # Vision 8.1 releases at 500. Had it imported, no 8.1 release could
    # replace it: a lower revision is refused before scores are compared, so
    # the cutoff above never gets a say. "Do not Prefer" with the repacks
    # scored is the TRaSH set-up: a repack beats its own release and loses to
    # 8.1. Score the formats first, so repacks are never left with no
    # preference at all.
    ensure_custom_format "$BASE" "$AUTH" "$name" "Repack/Proper" 5 \
        '[{"name":"Repack/Proper/Rerip","implementation":"ReleaseTitleSpecification","negate":false,"required":true,"fields":[{"name":"value","value":"\\b(Repack|Proper|Rerip)\\b"}]},{"name":"Not Higher Version Repack/Proper","implementation":"ReleaseTitleSpecification","negate":true,"required":true,"fields":[{"name":"value","value":"\\b((repack|proper)[23])\\b|\\bREAL\\.(REAL\\.)?(PROPER|REPACK)\\b"}]}]'
    ensure_custom_format "$BASE" "$AUTH" "$name" "Repack2" 6 \
        '[{"name":"Repack/Proper 2 or REAL.PROPER/REPACK","implementation":"ReleaseTitleSpecification","negate":false,"required":true,"fields":[{"name":"value","value":"\\b((repack|proper)2)\\b|\\b(REAL\\.(PROPER|REPACK))\\b"}]},{"name":"Not Repack/Proper 3","implementation":"ReleaseTitleSpecification","negate":true,"required":true,"fields":[{"name":"value","value":"\\b((repack|proper)3)\\b|\\bREAL\\.(REAL\\.)(PROPER|REPACK)\\b"}]}]'
    ensure_custom_format "$BASE" "$AUTH" "$name" "Repack3" 7 \
        '[{"name":"Repack/Proper 3 or REAL.REAL.PROPER/REPACK","implementation":"ReleaseTitleSpecification","negate":false,"required":true,"fields":[{"name":"value","value":"\\b((repack|proper)3)\\b|\\b(REAL\\.REAL\\.(PROPER|REPACK))\\b"}]}]'
    ensure_propers_not_preferred "$BASE" "$AUTH" "$name"

    # --- Delay profile (if SABnzbd running — prefer Usenet) ---
    if $SABNZBD_RUNNING; then ensure_delay_profile "$BASE" "$AUTH" "$name"; fi
}
