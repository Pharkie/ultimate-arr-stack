#!/usr/bin/env bats
# Unit tests for scripts/restart-stack.sh: it recreates only services that
# already have a container, so a part of the stack never set up stays that way.
# `docker` is stubbed; $EXISTING lists the services with a container.

setup() {
    load helpers/setup
    export DOCKER_LOG="$BATS_TEST_TMPDIR/docker.log"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/docker" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$DOCKER_LOG"
case "$*" in
  *"config --services") case "$3" in
      *arr-stack*) printf 'gluetun\nsonarr\n' ;; *traefik*) echo traefik ;;
      *cloudflared*) echo cloudflared ;; *) printf 'duc\nbeszel\n' ;; esac ;;
  *" config") echo "name: arr-stack" ;;
  "ps -aq "*) for s in $EXISTING; do case "$*" in *"service=$s") echo id ;; esac; done ;;
esac
exit 0
STUB
    chmod +x "$BATS_TEST_TMPDIR/bin/docker"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "restarting everything touches only what has containers" {
    export EXISTING="gluetun sonarr beszel"
    run "$REPO_ROOT/scripts/restart-stack.sh"
    assert_success
    run grep ' up ' "$DOCKER_LOG"
    assert_line "compose -f docker-compose.arr-stack.yml up -d --force-recreate gluetun sonarr"
    assert_line "compose -f docker-compose.utilities.yml up -d --force-recreate beszel"
    [ "${#lines[@]}" -eq 2 ]
    run grep -E 'remove-orphans| down' "$DOCKER_LOG"
    assert_failure
}

@test "a part asked for by name that isn't set up is an error, not a first install" {
    export EXISTING="gluetun"
    run "$REPO_ROOT/scripts/restart-stack.sh" traefik
    [ "$status" -eq 1 ]
    assert_output --partial "it has no containers"
    run grep ' up ' "$DOCKER_LOG"
    assert_failure
}
