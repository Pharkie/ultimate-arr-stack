#!/usr/bin/env bats
# Tests for scripts/lib/sabnzbd-xff.awk, which configure-apps.sh runs on
# sabnzbd.ini with SABnzbd stopped. It must change two lines of [misc] and
# nothing else: the file holds every setting SABnzbd has.

setup() {
    load helpers/setup
    AWK="$REPO_ROOT/scripts/lib/sabnzbd-xff.awk"
    INI="$BATS_TEST_TMPDIR/sabnzbd.ini"
}

edit() { awk -v ip=172.20.0.2 -f "$AWK" "$INI"; }

@test "an upgraded 5.1 file: verify turned on, Traefik added to the empty list" {
    printf '%s\n' '__version__ = 19' '[misc]' 'host_whitelist = abc, sabnzbd.lan, gluetun' \
        'verify_xff_header = 0' 'local_ranges = ,' 'xff_trusted_hosts = ,' '[logging]' 'log_level = 1' > "$INI"
    run edit
    assert_success
    assert_line --index 3 'verify_xff_header = 1'
    assert_line --index 5 'xff_trusted_hosts = 172.20.0.2,'
    assert_line --index 2 'host_whitelist = abc, sabnzbd.lan, gluetun'
    assert_line --index 4 'local_ranges = ,'
    assert_equal "${#lines[@]}" 8
}

@test "hosts already listed are kept" {
    printf '%s\n' '[misc]' 'verify_xff_header = 1' 'xff_trusted_hosts = 10.0.0.5, 10.0.0.6' > "$INI"
    run edit
    assert_line --index 2 'xff_trusted_hosts = 10.0.0.5,10.0.0.6,172.20.0.2,'
}

@test "Traefik already listed: not added twice" {
    printf '%s\n' '[misc]' 'verify_xff_header = 1' 'xff_trusted_hosts = 172.20.0.2,' > "$INI"
    run edit
    assert_line --index 2 'xff_trusted_hosts = 172.20.0.2,'
}

@test "keys missing from [misc] are added at its end, before the next section" {
    printf '%s\n' '[misc]' 'port = 8080' '[servers]' 'verify_xff_header = 0' > "$INI"
    run edit
    assert_line --index 2 'verify_xff_header = 1'
    assert_line --index 3 'xff_trusted_hosts = 172.20.0.2,'
    assert_line --index 4 '[servers]'
    assert_line --index 5 'verify_xff_header = 0'
}

@test "keys missing from a [misc] that ends the file are added at the end" {
    printf '%s\n' '[misc]' 'port = 8080' > "$INI"
    run edit
    assert_line --index 2 'verify_xff_header = 1'
    assert_line --index 3 'xff_trusted_hosts = 172.20.0.2,'
}

@test "the same key names in other sections are left alone" {
    printf '%s\n' '[misc]' 'verify_xff_header = 0' 'xff_trusted_hosts = ,' '[other]' 'verify_xff_header = 0' 'xff_trusted_hosts = 1.2.3.4' > "$INI"
    run edit
    assert_line --index 4 'verify_xff_header = 0'
    assert_line --index 5 'xff_trusted_hosts = 1.2.3.4'
}

@test "an already-right file comes out byte for byte the same" {
    printf '%s\n' '[misc]' 'verify_xff_header = 1' 'xff_trusted_hosts = 172.20.0.2,' '[logging]' 'x = 1' > "$INI"
    run bash -c "awk -v ip=172.20.0.2 -f '$AWK' '$INI' | cmp - '$INI'"
    assert_success
}
