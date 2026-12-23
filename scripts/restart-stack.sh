#!/bin/bash
#
# Safe stack restart - NEVER uses 'down' which kills Pi-hole DNS
#
# Recreates the containers you already have, and only those: a part of the
# stack you never set up is left alone.
#
# Usage:
#   ./scripts/restart-stack.sh             # Restart everything that is set up
#   ./scripts/restart-stack.sh arr         # Restart arr-stack only
#   ./scripts/restart-stack.sh traefik     # Restart traefik only
#   ./scripts/restart-stack.sh cloudflared # Restart cloudflared only
#   ./scripts/restart-stack.sh utilities   # Restart utilities only
#

set -euo pipefail
cd "$(dirname "$0")/.."

# The services of a compose file that have a container, running or stopped
existing_services() {
    local file="$1" project services svc ids
    project=$(docker compose -f "$file" config | sed -n 's/^name: *//p' | tr -d "\"'")
    services=$(docker compose -f "$file" config --services)
    for svc in $services; do
        ids=$(docker ps -aq --filter "label=com.docker.compose.project=$project" \
            --filter "label=com.docker.compose.service=$svc")
        if [ -n "$ids" ]; then echo "$svc"; fi
    done
}

# restart_compose FILE NAME MISSING_OK. A file with no containers is skipped;
# with MISSING_OK false (asked for by name) that is an error.
restart_compose() {
    local file="$1" name="$2" missing_ok="$3" services
    services=$(existing_services "$file")
    if [ -z "$services" ]; then
        echo "Skipping $name: it has no containers. To set it up: docker compose -f $file up -d"
        [ "$missing_ok" = true ]
        return
    fi
    echo "♻️  Restarting $name..."
    # Unquoted: one word per service
    # shellcheck disable=SC2086
    docker compose -f "$file" up -d --force-recreate $services
    echo "✅ $name restarted"
}

case "${1:-all}" in
    arr|arr-stack)
        restart_compose docker-compose.arr-stack.yml "arr-stack" false
        ;;
    traefik)
        restart_compose docker-compose.traefik.yml "traefik" false
        ;;
    cloudflared|tunnel)
        restart_compose docker-compose.cloudflared.yml "cloudflared" false
        ;;
    utilities|utils)
        restart_compose docker-compose.utilities.yml "utilities" false
        ;;
    all)
        restart_compose docker-compose.traefik.yml "traefik" true
        restart_compose docker-compose.arr-stack.yml "arr-stack" true
        restart_compose docker-compose.cloudflared.yml "cloudflared" true
        restart_compose docker-compose.utilities.yml "utilities" true
        echo ""
        echo "✅ Everything that is set up has been restarted"
        ;;
    *)
        echo "Usage: $0 [arr|traefik|cloudflared|utilities|all]"
        exit 1
        ;;
esac
