#!/usr/bin/env bats
# scripts/check-network.sh against a stub docker: no daemon needed.

setup() {
    load helpers/setup
    # A copy, so a real .env beside the script can't change the project name
    mkdir -p "$BATS_TEST_TMPDIR/repo/scripts" "$BATS_TEST_TMPDIR/bin"
    cp "$REPO_ROOT/scripts/check-network.sh" "$BATS_TEST_TMPDIR/repo/scripts/"
    # One network per line: NAME SUBNET...
    NETS="$BATS_TEST_TMPDIR/networks"
    export NETS
    cat > "$BATS_TEST_TMPDIR/bin/docker" <<'STUB'
#!/bin/bash
[[ -f "$NETS" ]] || { echo "Cannot connect to the Docker daemon" >&2; exit 1; }
case "$1 $2" in
    "network ls")
        if [[ "$3" == "-q" ]]; then cut -d' ' -f1 "$NETS"; else cat "$NETS"; fi ;;
    "network inspect")
        line=$(grep "^$3 " "$NETS") || exit 1
        if [[ "${4:-}" == "--format" ]]; then echo "$line"; else echo "gluetun "; fi ;;
esac
STUB
    chmod +x "$BATS_TEST_TMPDIR/bin/docker"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    unset COMPOSE_PROJECT_NAME
}

check() { run /bin/bash "$BATS_TEST_TMPDIR/repo/scripts/check-network.sh" </dev/null; }

@test "a network Docker gave 172.20.0.0/16 is named as a conflict" {
    printf '%s\n' 'bridge 172.17.0.0/16' 'photos_default 172.20.0.0/16' > "$NETS"
    check
    assert_failure 1
    assert_output --partial "CONFLICT: Docker network 'photos_default' uses 172.20.0.0/16, which overlaps 172.20.0.0/24."
    refute_output --partial "'bridge'"
}

@test "a network inside this stack's second subnet is a conflict" {
    printf '%s\n' 'wireguard 10.8.1.128/25' > "$NETS"
    check
    assert_failure 1
    assert_output --partial "'wireguard' uses 10.8.1.128/25, which overlaps 10.8.1.0/24."
}

@test "neighbouring subnets, IPv6 and the stack's own networks pass" {
    printf '%s\n' 'bridge 172.17.0.0/16' 'a 172.19.0.0/16' 'b 172.21.0.0/16' \
        'c 172.20.1.0/24' 'd 10.8.0.0/24' 'e 10.8.2.0/24' 'f 192.168.0.0/20 fd00::/64' \
        'host ' 'arr-stack 172.20.0.0/24' 'arr-stack_vpn-net 10.8.1.0/24' > "$NETS"
    check
    assert_success
    assert_output --partial "OK: no other network uses this stack's addresses"
    refute_output --partial "CONFLICT"
}

@test "a vpn-net left by an old project name is a conflict, unless .env names that project" {
    printf '%s\n' 'media_vpn-net 10.8.1.0/24' > "$NETS"
    check
    assert_failure 1
    assert_output --partial "'media_vpn-net'"

    echo 'COMPOSE_PROJECT_NAME=media' > "$BATS_TEST_TMPDIR/repo/.env"
    check
    assert_success
}

@test "Docker not answering is an error, not an all-clear" {
    rm -f "$NETS"
    check
    assert_failure 1
    assert_output --partial "Is Docker running"
    refute_output --partial "OK"
}
