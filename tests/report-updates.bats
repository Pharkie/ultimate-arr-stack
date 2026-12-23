#!/usr/bin/env bats
# scripts/report-updates.sh and scripts/sync-update-issue.sh: the weekly
# check that replaced Renovate. Each test proves a guard can FAIL, not only
# that a happy run passes: a check that couldn't see must never close the
# issue as "all current".

setup() {
    load helpers/setup
    T=$(mktemp -d)
    mkdir -p "$T/bin" "$T/repo/.github/workflows"
    git -C "$T/repo" init -q
    # Docker Hub stub: the connectivity probe answers unless "offline"
    # exists; a tags listing comes from hub.json, or fails if hub.fail exists.
    cat > "$T/bin/curl" <<STUB
#!/bin/bash
url="\${@: -1}"
case "\$url" in
    https://hub.docker.com) [[ -f "$T/offline" ]] && exit 7; exit 0 ;;
esac
[[ -f "$T/hub.fail" ]] && exit 7
cat "$T/hub.json"
STUB
    # gh stub: logs every call; "releases/latest" answers from gh.latest.
    cat > "$T/bin/gh" <<STUB
#!/bin/bash
echo "gh \$*" >> "$T/gh.log"
case "\$*" in
    "api repos/"*"/releases/latest"*) [[ -f "$T/gh.latest" ]] || exit 1; cat "$T/gh.latest" ;;
    "issue list"*) cat "$T/issue.num" 2>/dev/null ;;
    "issue view"*) cat "$T/issue.body" 2>/dev/null ;;
esac
exit 0
STUB
    chmod +x "$T/bin/curl" "$T/bin/gh"
}

teardown() {
    rm -rf "$T"
}

hub_tags() {
    local out='{"count":0,"next":null,"previous":null,"results":[' sep='' t
    for t in "$@"; do out+="$sep{\"name\":\"$t\"}"; sep=','; done
    echo "$out]}" > "$T/hub.json"
}

pin_image() {
    printf 'services:\n  x:\n    image: %s\n' "$1" > "$T/repo/docker-compose.example.yml"
}

report() {
    run bash -c "cd '$T/repo' && PATH='$T/bin':\"\$PATH\" '$REPO_ROOT/scripts/report-updates.sh'"
}

sync() {
    printf '%s\n' "$1" > "$T/report.md"
    run bash -c "PATH='$T/bin':\"\$PATH\" '$REPO_ROOT/scripts/sync-update-issue.sh' '$T/report.md' '$2'"
}

@test "report-updates: an image behind is a table row with its file, exit 10" {
    pin_image example/app:1.2.0
    hub_tags 1.3.0 1.2.0
    report
    assert_equal "$status" 10
    assert_output --partial '| app | `1.2.0` | `1.3.0` | `docker-compose.example.yml` |'
}

# A LinuxServer mod is pinned like an image and must be checked like one.
@test "report-updates: a DOCKER_MODS pin behind is a row with its file" {
    printf 'services:\n  x:\n    image: example/app:1.3.0\n    environment:\n      - DOCKER_MODS=example/mod:1.2.0\n' \
        > "$T/repo/docker-compose.example.yml"
    hub_tags 1.3.0 1.2.0
    report
    assert_equal "$status" 10
    assert_output --partial '| mod | `1.2.0` | `1.3.0` | `docker-compose.example.yml` |'
}

@test "report-updates: everything current is exit 0" {
    pin_image example/app:1.3.0
    hub_tags 1.3.0 1.2.0
    report
    assert_success
    assert_output --partial "All 1 images and 0 GitHub Actions checked are on their newest release."
}

@test "report-updates: no image lookup answering is exit 1, never 'current'" {
    pin_image example/app:1.2.0
    touch "$T/hub.fail"
    report
    assert_equal "$status" 1
    assert_output --partial "none of the 1 image lookups answered"
    refute_output --partial "newest release"
}

@test "report-updates: no network is exit 1" {
    pin_image example/app:1.2.0
    hub_tags 1.3.0
    touch "$T/offline"
    report
    assert_equal "$status" 1
    assert_output --partial "cannot reach Docker Hub"
}

@test "report-updates: nothing pinned is exit 1" {
    hub_tags 1.3.0
    report
    assert_equal "$status" 1
    assert_output --partial "no pinned images found"
}

@test "report-updates: a SHA-pinned action behind its latest release is a row" {
    pin_image example/app:1.3.0
    hub_tags 1.3.0
    printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@%s # v7.0.1\n' \
        "$(printf 'a%.0s' {1..40})" > "$T/repo/.github/workflows/ci.yml"
    echo v7.1.0 > "$T/gh.latest"
    report
    assert_equal "$status" 10
    assert_output --partial '| actions/checkout | `v7.0.1` | `v7.1.0` |'
}

# A pin that can't be checked must keep the issue open: with exit 0 it was
# listed only in the job's step summary, and a lookup failing every week
# would fall behind unseen.
@test "report-updates: an action GitHub won't describe is not checked, and keeps the issue open (exit 10)" {
    pin_image example/app:1.3.0
    hub_tags 1.3.0
    printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@%s # v7.0.1\n' \
        "$(printf 'a%.0s' {1..40})" > "$T/repo/.github/workflows/ci.yml"
    report
    assert_equal "$status" 10
    assert_output --partial "### Not checked"
    assert_output --partial "GitHub did not give its latest release"
}

@test "sync-update-issue: updates and no open issue creates one" {
    sync "| app | 1.2.0 | 1.3.0 |" 10
    assert_success
    run cat "$T/gh.log"
    assert_output --partial "issue create --title Updates available --label updates-available"
}

@test "sync-update-issue: the same list again changes nothing" {
    echo 7 > "$T/issue.num"
    printf '| app | 1.2.0 | 1.3.0 |\r\n' > "$T/issue.body"
    sync "| app | 1.2.0 | 1.3.0 |" 10
    assert_success
    assert_output --partial "already lists exactly this"
    run cat "$T/gh.log"
    refute_output --partial "issue edit"
    refute_output --partial "issue comment"
}

@test "sync-update-issue: a changed list edits the issue and comments, so watchers hear of it" {
    echo 7 > "$T/issue.num"
    echo "| app | 1.1.0 | 1.2.0 |" > "$T/issue.body"
    sync "| app | 1.2.0 | 1.3.0 |" 10
    assert_success
    run cat "$T/gh.log"
    assert_output --partial "issue edit 7 --body-file"
    assert_output --partial "issue comment 7"
}

@test "sync-update-issue: all current closes the open issue" {
    echo 7 > "$T/issue.num"
    sync "All current." 0
    assert_success
    run cat "$T/gh.log"
    assert_output --partial "issue close 7"
}

@test "sync-update-issue: a report that didn't complete changes nothing and fails" {
    echo 7 > "$T/issue.num"
    sync "" 1
    assert_failure
    assert_output --partial "did not complete"
    [[ ! -f "$T/gh.log" ]]
}
