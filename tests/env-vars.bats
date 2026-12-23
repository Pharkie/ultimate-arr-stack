#!/usr/bin/env bats
# Environment variable coverage tests

setup() {
    load helpers/setup
}

@test "all compose variables are documented in .env.example" {
    local env_example="$REPO_ROOT/.env.example"
    [[ -f "$env_example" ]] || skip ".env.example not found"

    # Extract vars from .env.example (including commented ones)
    local documented_vars
    documented_vars=$(grep -E '^[# ]*[A-Z_][A-Z0-9_]*=' "$env_example" | \
        sed -E 's/^[# ]*([A-Z_][A-Z0-9_]*)=.*/\1/' | sort -u)

    # Extract all ${VAR} from compose files
    local missing=""
    for f in $(get_compose_files); do
        while IFS= read -r var; do
            [[ -z "$var" ]] && continue
            if ! echo "$documented_vars" | grep -qx "$var"; then
                missing+="  $var (in $(basename "$f"))\n"
            fi
        done < <(grep -oE '\$\{[A-Z_][A-Z0-9_]*' "$f" | sed 's/\${//' | sort -u)
    done

    if [[ -n "$missing" ]]; then
        fail "Variables not in .env.example:\n$missing"
    fi
}

@test ".env.example has no real secret values" {
    local env_example="$REPO_ROOT/.env.example"
    [[ -f "$env_example" ]] || skip ".env.example not found"

    # Check for patterns that look like real secrets (not placeholders)
    # WireGuard keys: 44 chars base64 ending in =
    if grep -E 'WIREGUARD_PRIVATE_KEY=[A-Za-z0-9+/]{43}=' "$env_example" | \
       grep -qvE '(your|here|example|placeholder|xxx)'; then
        fail ".env.example contains what looks like a real WireGuard key"
    fi

    # JWT tokens
    if grep -qE '=eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+' "$env_example"; then
        fail ".env.example contains what looks like a JWT token"
    fi

    # Long random-looking strings in password fields
    if grep -E '(PASSWORD|SECRET)=[A-Za-z0-9+/]{30,}' "$env_example" | \
       grep -qvE '(your|here|example|placeholder|xxx|bcrypt)'; then
        fail ".env.example contains what looks like a real password"
    fi
}

@test "every VPN variable in .env.example reaches gluetun" {
    # .env.example and the setup guide say filling in .env is enough. OPENVPN_USER
    # and OPENVPN_PASSWORD were in the one and not passed by the other, so no
    # OpenVPN provider could work. Each variable gets a value of its own, which
    # must turn up in the rendered service, whatever name gluetun has for it.
    docker compose version &>/dev/null || skip "docker compose CLI not available"
    local env_file="$BATS_TEST_TMPDIR/vpn.env" vars v missing="" rendered

    # Commented-out ones too. VPN_CHECK_PUSH_URL belongs to scripts/check-vpn.sh.
    vars=$(grep -oE '^(# ?)?(VPN|OPENVPN|WIREGUARD)_[A-Z0-9_]*=' "$REPO_ROOT/.env.example" \
        | tr -d '#= ' | grep -vx VPN_CHECK_PUSH_URL | sort -u)
    for v in VPN_TYPE OPENVPN_USER OPENVPN_PASSWORD WIREGUARD_PRESHARED_KEY; do
        grep -qx "$v" <<< "$vars" || fail "$v not found in .env.example, so nothing was checked for it"
    done

    cp "$TEST_DIR/fixtures/.env.test" "$env_file"
    for v in $vars; do echo "$v=EXAMPLE-$v-VALUE" >> "$env_file"; done
    rendered=$(docker compose -f "$REPO_ROOT/docker-compose.arr-stack.yml" \
        --env-file "$env_file" config --format json \
        | python3 -c 'import json,sys; print("\n".join(json.load(sys.stdin)["services"]["gluetun"]["environment"].values()))')
    for v in $vars; do
        grep -qx "EXAMPLE-$v-VALUE" <<< "$rendered" || missing+=" $v"
    done
    [[ -z "$missing" ]] || fail "in .env.example but never passed to gluetun:$missing"
}
