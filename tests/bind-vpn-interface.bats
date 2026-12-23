#!/usr/bin/env bats
# qbittorrent/custom-services.d/bind-vpn-interface, with curl and sleep stubbed.

setup() {
    load helpers/setup
    BIN="$BATS_TEST_TMPDIR/bin"; mkdir -p "$BIN"
    export POLLS="$BATS_TEST_TMPDIR/polls" WRITES="$BATS_TEST_TMPDIR/writes" OPENS_AT
    : > "$POLLS"; : > "$WRITES"
    # The first OPENS_AT - 1 reads answer 403, the rest 200 with no binding.
    cat > "$BIN/curl" <<'SH'
#!/bin/bash
case "$*" in
    *setPreferences*|*reannounce*) echo "$*" >> "$WRITES"; exit 0 ;;
esac
echo x >> "$POLLS"
if [ "$(wc -l < "$POLLS")" -lt "$OPENS_AT" ]; then printf 403; exit 0; fi
echo '{"current_network_interface":""}' > /tmp/.qbprefs
printf 200
SH
    # Ends the script after a few rounds.
    cat > "$BIN/sleep" <<'SH'
#!/bin/bash
[ "$1" = infinity ] && kill "$PPID"
[ "$(wc -l < "$POLLS")" -ge 5 ] && kill "$PPID"
exit 0
SH
    chmod +x "$BIN"/*
}

@test "refused by qBittorrent, it says so once, keeps trying, and binds when let in" {
    OPENS_AT=4
    PATH="$BIN:$PATH" run bash "$REPO_ROOT/qbittorrent/custom-services.d/bind-vpn-interface"
    [ "$(grep -c 'wants a password' <<< "$output")" -eq 1 ]
    assert_output --partial "binding corrected: <unset> -> tun0"
    run cat "$WRITES"
    assert_output --partial '"current_network_interface":"tun0"'
}
