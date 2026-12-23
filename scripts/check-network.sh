#!/bin/bash
# Check that Docker's networks leave room for this stack's, and optionally
# clean up an orphaned one.
#
# Run this before the first deployment, or after a failed attempt.
# Usage: ./scripts/check-network.sh
# Exits 1 if another network is using this stack's addresses.

set -euo pipefail

# Color output (disabled if not interactive)
if [[ -t 1 ]]; then
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    RED='\033[0;31m'
    NC='\033[0m'
else
    GREEN='' YELLOW='' RED='' NC=''
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# The two subnets docker-compose.arr-stack.yml creates
ARR_SUBNET="172.20.0.0/24"
VPN_SUBNET="10.8.1.0/24"

# Compose names the second network after the project (see `name:` in the file)
PROJECT="${COMPOSE_PROJECT_NAME:-}"
if [[ -z "$PROJECT" && -r "$SCRIPT_DIR/../.env" ]]; then
    PROJECT=$(sed -n 's/^COMPOSE_PROJECT_NAME=//p' "$SCRIPT_DIR/../.env" | tail -n 1 | tr -d "\"'\r")
fi
PROJECT="${PROJECT:-arr-stack}"

# cidr_range A.B.C.D/N: prints the first and last address as numbers
cidr_range() {
    local ip="${1%/*}" bits="${1#*/}" a b c d size n
    IFS=. read -r a b c d <<< "$ip"
    n=$(( (a << 24) + (b << 16) + (c << 8) + d ))
    size=$(( 1 << (32 - bits) ))
    n=$(( n - n % size ))
    echo "$n $(( n + size - 1 ))"
}

# overlaps CIDR CIDR
overlaps() {
    local s1 e1 s2 e2
    read -r s1 e1 <<< "$(cidr_range "$1")"
    read -r s2 e2 <<< "$(cidr_range "$2")"
    (( s1 <= e2 && s2 <= e1 ))
}

# Listed first, so that a Docker that isn't answering stops the script here
# instead of looking like a host with no networks.
if ! NETWORK_IDS=$(docker network ls -q); then
    echo "ERROR: can't list Docker's networks. Is Docker running, and may this user use it (try sudo)?" >&2
    exit 1
fi

echo ""
echo "Checking Docker networks..."
echo ""

CONFLICTS=0
for id in $NETWORK_IDS; do
    info=$(docker network inspect "$id" --format '{{.Name}}{{range .IPAM.Config}} {{.Subnet}}{{end}}')
    name="${info%% *}"
    for subnet in ${info#"$name"}; do
        [[ "$subnet" =~ ^[0-9.]+/[0-9]+$ ]] || continue   # IPv6
        for want in "$ARR_SUBNET" "$VPN_SUBNET"; do
            # This stack's own networks, from an earlier deployment
            [[ "$name" == "arr-stack" && "$subnet" == "$ARR_SUBNET" ]] && continue
            [[ "$name" == "${PROJECT}_vpn-net" && "$subnet" == "$VPN_SUBNET" ]] && continue
            if overlaps "$subnet" "$want"; then
                echo -e "${RED}CONFLICT${NC}: Docker network '$name' uses $subnet, which overlaps $want."
                echo "          This stack needs $want, so it won't start (\"Pool overlaps\")."
                CONFLICTS=$((CONFLICTS + 1))
            fi
        done
    done
done

if [[ "$CONFLICTS" -gt 0 ]]; then
    echo ""
    echo "To fix it, for each network named above:"
    echo "  - nothing uses it any more: docker network rm NAME"
    echo "  - another compose project uses it: run 'docker compose down' in that project's"
    echo "    folder, start this stack, then start that project again. Docker gives it"
    echo "    different addresses, unless its compose file asks for these ones."
    echo ""
else
    echo -e "${GREEN}OK${NC}: no other network uses this stack's addresses ($ARR_SUBNET, $VPN_SUBNET)"
fi

# Check if arr-stack exists
if docker network inspect arr-stack &>/dev/null; then
    # Check if it's being used
    CONTAINERS=$(docker network inspect arr-stack -f '{{range .Containers}}{{.Name}} {{end}}' 2>/dev/null || true)
    if [[ -z "$CONTAINERS" ]]; then
        echo -e "${YELLOW}WARNING${NC}: arr-stack network exists but has no containers attached."
        echo "         This may be orphaned from a previous deployment."
        echo ""
        if [[ -t 0 ]]; then
            read -p "Remove it? [y/N] " -n 1 -r
            echo
            if [[ $REPLY =~ ^[Yy]$ ]]; then
                docker network rm arr-stack
                echo -e "${GREEN}OK${NC}: Removed arr-stack"
            else
                echo "Skipped. You can remove it manually with: docker network rm arr-stack"
            fi
        else
            echo "Run interactively to remove, or use: docker network rm arr-stack"
        fi
    else
        echo -e "${GREEN}OK${NC}: arr-stack exists with containers: $CONTAINERS"
    fi
else
    echo -e "${GREEN}OK${NC}: arr-stack doesn't exist (will be created on deploy)"
fi

# Check for other potentially orphaned networks
echo ""
echo "All Docker networks:"
docker network ls --format "table {{.Name}}\t{{.Driver}}\t{{.Scope}}"

echo ""
echo "Tip: To clean up all unused networks: docker network prune"
echo ""

[[ "$CONFLICTS" -eq 0 ]] || exit 1
