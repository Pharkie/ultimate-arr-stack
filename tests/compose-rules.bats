#!/usr/bin/env bats
# Rules on what the compose files expose: gluetun's killswitch stays on, the
# published ports are the ones listed here, every service has a healthcheck,
# and every LinuxServer mod's tag exists.
#
# The rules read the rendered model (tests/helpers/compose-architecture.py).
# Each has a negative that breaks one line of a real file and expects the
# specific FAIL line.

# Every way into the NAS. Publishing a new port means adding it here.
ALLOWED_PORTS=(
    gluetun:8082/tcp   # SABnzbd
    gluetun:8085/tcp   # qBittorrent
    gluetun:8191/tcp   # FlareSolverr
    gluetun:9696/tcp   # Prowlarr
    sonarr:8989/tcp
    radarr:7878/tcp
    bazarr:6767/tcp
    seerr:5055/tcp
    jellyfin:8096/tcp
    jellyfin:7359/udp  # apps finding the server on the LAN
    pihole:53/tcp
    pihole:53/udp
    pihole:8081/tcp
    traefik:9090/tcp   # its dashboard, for installs that turned that on
    uptime-kuma:3001/tcp
    beszel:8090/tcp
    duc:8838/tcp
)

# gluetun-recover and duc have nothing to ask; configarr runs once and exits.
NO_HEALTHCHECK=(gluetun-recover duc configarr)

setup() {
    load helpers/setup
}

require_tools() {
    docker compose version &>/dev/null || skip "docker compose CLI not available"
    command -v python3 &>/dev/null || skip "python3 not available"
}

rule() {
    local check="$1"
    shift
    python3 "$TEST_DIR/helpers/compose-architecture.py" "$check" \
        --env-file "$TEST_DIR/fixtures/.env.test" "$@"
}

ports_rule() {
    local args=() p
    for p in "${ALLOWED_PORTS[@]}"; do args+=(--allow "$p"); done
    rule ports "${args[@]}" "$@"
}

healthchecks_rule() {
    local args=() s
    for s in "${NO_HEALTHCHECK[@]}"; do args+=(--without "$s"); done
    rule healthchecks "${args[@]}" "$@"
}

# Copies of all the compose files to break, in $C.
copies() {
    C="$BATS_TEST_TMPDIR/compose"
    mkdir -p "$C"
    # shellcheck disable=SC2046
    cp $(get_compose_files) "$C/"
}

# add_after FILE TEXT NEW: put line NEW after the one line that is exactly TEXT
# apart from its indent, with the same indent.
add_after() {
    python3 - "$@" <<'EOF'
import sys
path, text, new = sys.argv[1:]
lines = open(path).read().split("\n")
hits = [i for i, l in enumerate(lines) if l.strip() == text]
assert len(hits) == 1, "%r matches %d lines" % (text, len(hits))
indent = lines[hits[0]][:len(lines[hits[0]]) - len(text)]
lines.insert(hits[0] + 1, indent + new)
open(path, "w").write("\n".join(lines))
EOF
}

@test "gluetun's killswitch is on" {
    require_tools
    # shellcheck disable=SC2046
    run rule killswitch $(get_compose_files)
    assert_success
}

@test "killswitch rule: turning gluetun's firewall off fails" {
    require_tools
    copies
    add_after "$C/docker-compose.arr-stack.yml" '- VPN_TYPE=${VPN_TYPE}' \
        '- FIREWALL_ENABLED_DISABLING_IT_SHOOTS_YOU_IN_YOUR_FOOT=off'
    run rule killswitch "$C"/*.yml
    assert_failure 1
    assert_line --partial "FAIL docker-compose.arr-stack.yml: gluetun: FIREWALL_ENABLED_DISABLING_IT_SHOOTS_YOU_IN_YOUR_FOOT is 'off'"
}

@test "killswitch rule: letting the internet past the tunnel fails" {
    require_tools
    copies
    sed 's|FIREWALL_OUTBOUND_SUBNETS=|FIREWALL_OUTBOUND_SUBNETS=0.0.0.0/0,|' \
        "$REPO_ROOT/docker-compose.arr-stack.yml" > "$C/docker-compose.arr-stack.yml"
    run rule killswitch "$C"/*.yml
    assert_failure 1
    assert_line --partial "FIREWALL_OUTBOUND_SUBNETS lets 0.0.0.0/0 past the tunnel"
}

@test "killswitch rule: finding no gluetun is a failure" {
    require_tools
    run rule killswitch "$REPO_ROOT/docker-compose.traefik.yml"
    assert_failure 1
}

@test "only the listed ports are published" {
    require_tools
    # shellcheck disable=SC2046
    run ports_rule $(get_compose_files)
    assert_success
}

@test "ports rule: a new port fails, and so does a listed one that has gone" {
    require_tools
    copies
    add_after "$C/docker-compose.arr-stack.yml" '- "8096:8096"     # Web UI' '- "2375:2375"'
    sed 's|"8838:80"|"8839:80"|' "$REPO_ROOT/docker-compose.utilities.yml" > "$C/docker-compose.utilities.yml"
    run ports_rule "$C"/*.yml
    assert_failure 1
    assert_line "FAIL docker-compose.arr-stack.yml: publishes jellyfin:2375/tcp, which is not an allowed port"
    assert_line "FAIL docker-compose.utilities.yml: publishes duc:8839/tcp, which is not an allowed port"
    assert_line "FAIL allowed port duc:8838/tcp is published by nothing"
}

@test "every service has a healthcheck, bar the listed ones" {
    require_tools
    # shellcheck disable=SC2046
    run healthchecks_rule $(get_compose_files)
    assert_success
}

@test "healthcheck rule: a service without one fails, disabled counts as without" {
    require_tools
    cat > "$BATS_TEST_TMPDIR/docker-compose.x.yml" <<'EOF'
name: x
services:
  bare: {image: "alpine:3.20"}
  off: {image: "alpine:3.20", healthcheck: {disable: true}}
  good: {image: "alpine:3.20", healthcheck: {test: ["CMD", "true"]}}
EOF
    run rule healthchecks --without good "$BATS_TEST_TMPDIR/docker-compose.x.yml"
    assert_failure 1
    assert_line "FAIL docker-compose.x.yml: service 'bare' has no healthcheck"
    assert_line "FAIL docker-compose.x.yml: service 'off' has no healthcheck"
    assert_line "FAIL 'good' is listed as having no healthcheck, but it has one or does not exist"
}

# --- LinuxServer mods --------------------------------------------------------

# Every mod in the rendered files, one per line.
mods() {
    local f
    for f in "$@"; do
        docker compose -f "$f" --env-file "$TEST_DIR/fixtures/.env.test" --profile '*' config --format json |
            python3 -c '
import json, sys
for s in json.load(sys.stdin)["services"].values():
    for m in ((s.get("environment") or {}).get("DOCKER_MODS") or "").split("|"):
        if m.strip(): print(m.strip())'
    done
}

# tag_status IMAGE:TAG: prints exists, missing, or "no answer (why)". Mods live
# on ghcr.io or Docker Hub (or lscr.io, which serves LinuxServer's Hub images).
tag_status() {
    local repo="${1%:*}" tag="${1##*:}" registry auth token code
    case "$repo" in
        ghcr.io/*) registry=https://ghcr.io; repo=${repo#ghcr.io/}
                   auth="https://ghcr.io/token?scope=repository:$repo:pull" ;;
        *) repo=${repo#lscr.io/}; repo=${repo#docker.io/}; registry=https://registry-1.docker.io
           auth="https://auth.docker.io/token?service=registry.docker.io&scope=repository:$repo:pull" ;;
    esac
    token=$(curl -s --retry 3 --max-time 30 "$auth" | sed -nE 's/.*"token":"([^"]*)".*/\1/p')
    [[ -n "$token" ]] || { echo "no answer (no token from ${auth%%\?*})"; return; }
    code=$(curl -sI --retry 3 --max-time 30 -o /dev/null -w '%{http_code}' \
        -H "Authorization: Bearer $token" \
        -H "Accept: application/vnd.oci.image.index.v1+json" \
        -H "Accept: application/vnd.oci.image.manifest.v1+json" \
        -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json" \
        -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
        "$registry/v2/$repo/manifests/$tag")
    case "$code" in
        200) echo exists ;;
        404) echo missing ;;
        *) echo "no answer (HTTP $code)" ;;
    esac
}

@test "every LinuxServer mod's tag exists on its registry" {
    require_tools
    command -v curl &>/dev/null || skip "requires curl"
    local mod status found=0 bad=""
    # shellcheck disable=SC2046
    while read -r mod; do
        [[ -n "$mod" ]] || continue
        found=$((found + 1))
        status=$(tag_status "$mod")
        [[ "$status" == exists ]] || bad+="$mod: $status"$'\n'
    done < <(mods $(get_compose_files))
    [[ $found -gt 0 ]] || fail "no DOCKER_MODS found, so nothing was checked"
    [[ -z "$bad" ]] || fail "$bad"
}

@test "mod lookup: a wrong tag is missing, a registry that is down is no answer" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    # A curl that hands out a token, then answers the manifest with $CODE
    cat > "$BATS_TEST_TMPDIR/bin/curl" <<'EOF'
#!/bin/sh
[ "$CODE" = down ] && exit 7
case "$*" in *manifests*) printf '%s' "$CODE" ;; *) echo '{"token":"FAKE"}' ;; esac
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/curl"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    export CODE
    CODE=200; run tag_status ghcr.io/a/b:1; assert_output exists
    CODE=404; run tag_status ghcr.io/a/b:1; assert_output missing
    CODE=503; run tag_status a/b:1; assert_output "no answer (HTTP 503)"
    CODE=down; run tag_status a/b:1; assert_output --partial "no answer (no token"
}
