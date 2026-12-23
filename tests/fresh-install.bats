#!/usr/bin/env bats
# tests/fresh-install/run.sh uses the stack's real container and volume names
# and deletes them when it is done, so on a machine that has a stack it must
# stop before it starts or removes anything. docker is faked here; CI runs the
# script for real.

setup() {
    load helpers/setup
    BIN="$BATS_TEST_TMPDIR/bin"
    export CALLS="$BATS_TEST_TMPDIR/calls" TMPDIR="$BATS_TEST_TMPDIR/tmp"
    mkdir -p "$BIN" "$TMPDIR"
    : > "$CALLS"
    printf '#!/bin/sh\necho Linux\n' > "$BIN/uname"
    # Answers the questions; anything else is recorded and fails.
    cat > "$BIN/docker" <<'EOF'
#!/bin/sh
case "$*" in
    "compose version") ;;
    *" config --format json") echo '{"services":{"g":{"container_name":"gluetun"}},"volumes":{"v":{"name":"arr-stack_sonarr-config"}},"networks":{"n":{"name":"arr-stack"}}}' ;;
    "ps -a "*) echo "container $HAS_CONTAINER" ;;
    "volume ls "*) echo "volume $HAS_VOLUME" ;;
    "network ls "*) echo "network bridge" ;;
    *) echo "$*" >> "$CALLS"; exit 1 ;;
esac
EOF
    chmod +x "$BIN"/*
}

@test "fresh-install test refuses to run where a stack exists, and touches nothing" {
    local has
    for has in "gluetun other" "other arr-stack_sonarr-config"; do
        HAS_CONTAINER="${has% *}" HAS_VOLUME="${has#* }" PATH="$BIN:$PATH" run "$REPO_ROOT/tests/fresh-install/run.sh"
        assert_failure 2
        assert_output --partial "it stops here"
    done
    run cat "$CALLS"
    assert_output ""
    run ls -A "$TMPDIR"
    assert_output ""
}

@test "and gets as far as pulling the images on a machine without one" {
    printf '#!/bin/sh\n' > "$BIN/sleep"; chmod +x "$BIN/sleep"
    HAS_CONTAINER=other HAS_VOLUME=other PATH="$BIN:$PATH" run "$REPO_ROOT/tests/fresh-install/run.sh"
    assert_failure
    run cat "$CALLS"
    assert_output --partial "pull --quiet"
}
