#!/usr/bin/env bats
# Tests for scripts/configure-apps.sh that need no NAS: its command line, and
# the structural guarantees the Bazarr section makes that no unit test of the
# helpers or the language plan can see.

setup() {
    load helpers/setup
    SCRIPT="$REPO_ROOT/scripts/configure-apps.sh"
}

@test "--help prints the whole header, including what stays manual" {
    run bash "$SCRIPT" --help
    assert_success
    assert_output --partial "What stays manual after this script"
    assert_output --partial "SABnzbd: usenet provider credentials"
    assert_output --partial "--only <section>"
    assert_output --partial "prowlarr, bazarr, seerr or pihole"
    assert_output --partial "SUBTITLE_LANGUAGES"
    refute_output --partial "SCRIPT_DIR="
}

@test "--only rejects an unknown section" {
    run bash "$SCRIPT" --only jellyfin
    assert_failure
    assert_output --partial "Unknown section"
}

# Bazarr gives a series or movie its language profile when it first inserts
# the row, and connecting Sonarr/Radarr starts that sync immediately — so the
# profile and default steps must come before the connections step. Nothing
# else enforces the order: the plan is pure, the helpers are stubbed, and the
# e2e test sees only the settled state. This reads the section's source.
@test "configure_bazarr sets the profile and its defaults before connecting Sonarr/Radarr" {
    local profile_line default_line connect_line
    profile_line=$(grep -n 'languages-profiles=${plan_profiles}' "$SCRIPT" | head -1 | cut -d: -f1)
    default_line=$(grep -n 'settings-general-serie_default_profile=${profile_id}' "$SCRIPT" | head -1 | cut -d: -f1)
    connect_line=$(grep -n '"settings-sonarr-ip=${sonarr_host}"' "$SCRIPT" | head -1 | cut -d: -f1)
    [ -n "$profile_line" ] && [ -n "$default_line" ] && [ -n "$connect_line" ]
    [ "$profile_line" -lt "$default_line" ]
    [ "$default_line" -lt "$connect_line" ]
}

@test "the Bazarr section never restarts the container" {
    run grep -n 'docker restart "\$BAZARR_CONTAINER"' "$SCRIPT"
    assert_failure
}

# Seerr's metadata-provider PUT (v3.4.1) tests its TVDB connection, saves,
# and only then answers 200 — but that is the handler's behaviour, not a
# contract, and a 2xx from a write that stored something else would count as
# configured forever. The section must read the setting back after the write
# and report from that, the way the SABnzbd section does.
@test "the Seerr section reads the metadata setting back after writing it" {
    local read_line put_line readback_line
    read_line=$(grep -n 'api_get "${BASE}/api/v1/settings/metadatas"' "$SCRIPT" | head -1 | cut -d: -f1)
    put_line=$(grep -n 'api_put "${BASE}/api/v1/settings/metadatas"' "$SCRIPT" | head -1 | cut -d: -f1)
    readback_line=$(grep -n 'api_get "${BASE}/api/v1/settings/metadatas"' "$SCRIPT" | sed -n 2p | cut -d: -f1)
    [ -n "$read_line" ] && [ -n "$put_line" ] && [ -n "$readback_line" ]
    [ "$read_line" -lt "$put_line" ]
    [ "$put_line" -lt "$readback_line" ]
}

@test "--only seerr requires only the seerr container, never gluetun" {
    # The section talks to Seerr on the bridge. Demanding gluetun (the
    # default for an unlisted section) would refuse to run it during a VPN
    # outage — the one time nothing else in the stack can be configured.
    run grep -nE '^\s*seerr\)\s+REQUIRED_CONTAINERS="\$\{SEERR_CONTAINER\}"' "$SCRIPT"
    assert_success
}

# Seerr writes its API key at first start, before the setup wizard has made
# the admin user the key acts as, so the key on its own proves nothing: every
# settings call answers 403 until the wizard is done (issue #98). The section
# must ask /settings/public, which needs no key, before its first settings call.
@test "the Seerr section checks the wizard has finished before reading settings" {
    local public_line read_line
    public_line=$(grep -n 'api_get "${BASE}/api/v1/settings/public")' "$SCRIPT" | head -1 | cut -d: -f1)
    read_line=$(grep -n 'api_get "${BASE}/api/v1/settings/metadatas"' "$SCRIPT" | head -1 | cut -d: -f1)
    [ -n "$public_line" ] && [ -n "$read_line" ]
    [ "$public_line" -lt "$read_line" ]
    run grep -n 'if \[\[ "$initialized" == "false" \]\]; then' "$SCRIPT"
    assert_success
}

@test "every curl in the script is bounded" {
    # Each curl invocation must carry a transfer bound: --max-time or -m.
    run bash -c "grep -n 'curl ' '$SCRIPT' | grep -v '^[0-9]*:#' | grep -vE -- '--max-time|-m [0-9]'"
    assert_output ''
}

# SABnzbd 5.2 trusts X-Forwarded-For only from the address configure-apps
# names, so that address must stay Traefik's. If Traefik's static IP moves and
# this doesn't, sabnzbd.lan answers 403 again.
@test "the SABnzbd trusted proxy is Traefik's arr-stack address" {
    local trusted traefik
    trusted=$(sed -n 's/^[[:space:]]*local traefik_ip="\([0-9.]*\)".*/\1/p' "$SCRIPT")
    traefik=$(docker compose -f "$REPO_ROOT/docker-compose.traefik.yml" config --format json 2>/dev/null \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["services"]["traefik"]["networks"]["arr-stack"]["ipv4_address"])' 2>/dev/null) \
        || traefik=$(awk '/^[[:space:]]+arr-stack:/{f=1} f && /ipv4_address:/{print $2; exit}' "$REPO_ROOT/docker-compose.traefik.yml")
    [[ -n "$trusted" ]] || fail "no traefik_ip in configure-apps.sh"
    [[ -n "$traefik" ]] || fail "no arr-stack address for traefik in docker-compose.traefik.yml"
    assert_equal "$trusted" "$traefik"
}

# Issue #99: a fresh SABnzbd lists only its container ID in host_whitelist, so
# Sonarr and Radarr, which reach it as gluetun:8080, got 403 and couldn't add
# it. The SABnzbd section must add gluetun, and run before theirs.
@test "the SABnzbd section adds gluetun to host_whitelist, before Sonarr and Radarr add it" {
    run grep -n "for n in ('gluetun', 'sabnzbd.lan')" "$SCRIPT"
    assert_success
    run grep -n '"mode=set_config" "section=misc" "keyword=host_whitelist"' "$SCRIPT"
    assert_success
    local sab_line sonarr_line
    sab_line=$(grep -n 'configure_sabnzbd; echo' "$SCRIPT" | head -1 | cut -d: -f1)
    sonarr_line=$(grep -n 'configure_arr_service "Sonarr"' "$SCRIPT" | head -1 | cut -d: -f1)
    [ -n "$sab_line" ] && [ -n "$sonarr_line" ]
    [ "$sab_line" -lt "$sonarr_line" ]
}

# --verbose prints why a request failed on stderr. A call ending in
# `>/dev/null 2>&1` threw that away too, so --verbose changed nothing
# (issue #99).
@test "no API call throws away stderr, so --verbose can say why it failed" {
    run grep -nE 'api_(get|post|put) .*2>&1' "$SCRIPT" "$REPO_ROOT/scripts/lib/configure-helpers.sh"
    assert_output ''
}

# ---- The whole script, against stand-ins -------------------------------------
#
# fake_nas CONTAINER...: a copy of the scripts beside an .env, and stand-ins
# for docker, curl and hostname on PATH. Every app answers `[]`, so most steps
# fail; the tests read what was attempted and what was printed. curl's
# arguments go to $ARGS and its standard input to $STDIN.
fake_nas() {
    ROOT="$BATS_TEST_TMPDIR/stack"; BIN="$BATS_TEST_TMPDIR/bin"
    ARGS="$BATS_TEST_TMPDIR/curl-args"; STDIN="$BATS_TEST_TMPDIR/curl-stdin"
    mkdir -p "$ROOT" "$BIN"
    cp -R "$REPO_ROOT/scripts" "$ROOT/scripts"
    printf 'NAS_IP=192.168.1.50\nQBIT_USER=envuser\nQBIT_PASSWORD="EXAMPLE PASSWORD"  # mine\n' > "$ROOT/.env"
    : > "$ARGS"; : > "$STDIN"
    export ARGS STDIN CONTAINERS="$*"
    printf '#!/bin/bash\nexit 1\n' > "$BIN/hostname"
    cat > "$BIN/docker" <<'SH'
#!/bin/bash
case "$*" in
    "ps "*) printf '%s\n' $CONTAINERS ;;
    "inspect "*Health*) echo healthy ;;
    *config.xml) echo '<Config><ApiKey>EXAMPLEARRKEY</ApiKey></Config>' ;;
    *sabnzbd.ini) echo 'api_key = EXAMPLESABKEY' ;;
esac
SH
    cat > "$BIN/curl" <<'SH'
#!/bin/bash
echo "$*" >> "$ARGS"
case " $* " in *" -K - "*|*@-*) { cat; echo; } >> "$STDIN" ;; esac
case "$*" in
    *"-o /dev/null"*) printf 200 ;;
    *http_code*) printf '[]\n200' ;;
    *) printf '[]' ;;
esac
SH
    chmod +x "$BIN"/*
    unset QBIT_USERNAME QBIT_PASSWORD HA_WEBHOOK_URL CAPABLE_PLAYER KEEP_QUALITY_PROFILES
}
CORE="gluetun qbittorrent sonarr radarr prowlarr"

run_script() { cd "$BATS_TEST_TMPDIR" && PATH="$BIN:$PATH" run bash "$ROOT/scripts/configure-apps.sh" "$@"; }

@test "with no hostname -I, NAS_IP comes from .env" {
    fake_nas $CORE
    run_script --only qbittorrent
    assert_output --partial "NAS IP: 192.168.1.50"
    run grep -c 'http://192.168.1.50:8085' "$ARGS"
    refute_output 0
}

@test ".env is found from any folder, and quotes round the password are not part of it" {
    fake_nas $CORE
    run_script --only qbittorrent
    run grep -c 'username=envuser' "$ARGS"
    refute_output 0
    run grep -x 'EXAMPLE PASSWORD' "$STDIN"
    assert_success
}

@test "CAPABLE_PLAYER comes from .env; anything but true or false stops the run" {
    fake_nas $CORE
    run_script --only radarr
    refute_output --partial "CAPABLE_PLAYER"
    echo 'CAPABLE_PLAYER=true  # Plezy' >> "$ROOT/.env"
    run_script --only radarr
    assert_output --partial "CAPABLE_PLAYER: Dolby Vision Profile 5, HDR10+ and DTS 6.1 are not refused"
    echo 'CAPABLE_PLAYER=yes' >> "$ROOT/.env"
    : > "$ARGS"
    run_script --only radarr
    assert_failure
    assert_output --partial "ERROR: CAPABLE_PLAYER must be true or false, got 'yes'"
    [ ! -s "$ARGS" ]
}

@test "KEEP_QUALITY_PROFILES comes from .env, quotes and all" {
    fake_nas $CORE
    echo 'KEEP_QUALITY_PROFILES="My 4K rips"' >> "$ROOT/.env"
    run_script --only radarr
    assert_output --partial "no quality profile called 'My 4K rips' here to leave alone"
}

@test "without python3 the script stops and says so" {
    fake_nas $CORE
    local tool
    for tool in bash awk sed grep cat head tail dirname tr; do ln -s "$(command -v "$tool")" "$BIN/$tool"; done
    run env PATH="$BIN" bash "$ROOT/scripts/configure-apps.sh"
    assert_failure
    assert_output --partial "python3 not found"
}

@test "a full run leaves out Bazarr and Pi-hole when they aren't there; --only insists on them" {
    fake_nas $CORE
    run_script
    refute_output --partial "Required containers not running"
    refute_output --partial "Bazarr"
    refute_output --partial "Pi-hole"
    run_script --only bazarr
    assert_failure
    assert_output --partial "Required containers not running: bazarr"
    run_script --only pihole
    assert_failure
    assert_output --partial "Required containers not running: pihole"
}

@test "no key or password is printed or put on curl's command line" {
    fake_nas $CORE sabnzbd
    run_script --verbose
    refute_output --partial "EXAMPLEA"
    refute_output --partial "EXAMPLES"
    assert_output --partial "Sonarr API key: found"
    run grep -E 'EXAMPLE' "$ARGS"
    assert_output ''
    # They did reach curl, the other way.
    run grep -c 'X-Api-Key: EXAMPLEARRKEY' "$STDIN"
    refute_output 0
    run grep -c 'EXAMPLESABKEY' "$STDIN"
    refute_output 0
}

# macOS and some NAS systems have bash 3.2 and a grep without -P.
@test "the script uses nothing bash 3.2 or BusyBox grep lacks" {
    run grep -nE 'grep -[a-zA-Z]*P|\$\{[a-zA-Z_]+(\^\^|,,)\}' "$SCRIPT" "$REPO_ROOT/scripts/lib/configure-helpers.sh"
    assert_output ''
}
