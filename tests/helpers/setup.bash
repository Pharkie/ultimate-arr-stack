#!/bin/bash
# Shared test helpers for BATS tests

# Resolve paths
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/.." && pwd)"

# Load BATS helpers
load "$TEST_DIR/bats-support/load"
load "$TEST_DIR/bats-assert/load"

# All compose files in the repo
get_compose_files() {
    local files=()
    for f in "$REPO_ROOT"/docker-compose*.yml; do
        [[ -f "$f" ]] && files+=("$f")
    done
    echo "${files[@]}"
}

# Extract all static IPs from compose files
get_all_ips() {
    for f in $(get_compose_files); do
        grep -oE 'ipv4_address:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' "$f" 2>/dev/null | \
            sed -E 's/ipv4_address:[[:space:]]*//'
    done
}

# Extract all image references from compose files
get_all_images() {
    for f in $(get_compose_files); do
        grep -E '^[[:space:]]+image:[[:space:]]' "$f" 2>/dev/null | \
            sed -E 's/^[[:space:]]+image:[[:space:]]*//'
    done
}
