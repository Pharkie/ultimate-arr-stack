#!/bin/bash
# Secret detection for pre-commit hook
#
# Reads what git would commit (the index), not the files on disk: a key that
# is staged and then deleted from the file is still in the commit. Every
# tracked file is scanned, not only the staged ones.
#
# Each match is judged by its own value, so a placeholder elsewhere in the
# file cannot excuse a real key. Values are never printed, only file and line.
# tests/pre-commit-checks.bats has a must-catch case for every pattern here.

# Not scanned: the one fixture that holds a fake key on purpose.
_SECRET_EXEMPT=(':(top,exclude)tests/fixtures/compose-with-secrets.yml')

# NAME=value, NAME: value and NAME = value, with or without quotes
_SECRET_SEP="[\"']?[[:space:]]*[:=][[:space:]]*[\"']?"

# A value that is plainly a stand-in.
_is_placeholder() {
    printf '%s\n' "$1" | grep -qiE 'your|here|example|placeholder|xxxx|change.?me|mypassword|-test$'
}

# A value that only names where the secret lives: $VAR, ${VAR}, $(cmd),
# <your key>, a format string.
_is_reference() {
    case "$1" in
        ''|'$'*|'<'*|'{'*|'['*|'('*|'\'*|'%'*|'...'*) return 0 ;;
    esac
    return 1
}

# _scan LABEL ERE [value]: report every match of ERE in the index. With
# "value", the match is NAME<sep>VALUE and only VALUE is judged.
# Returns 1 if it reported anything, 2 if git could not search.
_scan() {
    local label="$1" regex="$2" kind="${3:-}" out rc=0 line file num value found=0
    out=$(git grep --cached --full-name -InoE -e "$regex" -- ':/' "${_SECRET_EXEMPT[@]}" 2>&1) || rc=$?
    if [[ $rc -gt 1 ]]; then
        echo "    ERROR: the search for \"$label\" did not run: $out"
        return 2
    fi
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        file=${line%%:*}; line=${line#*:}
        num=${line%%:*}; value=${line#*:}
        if [[ "$kind" == value ]]; then
            value=$(printf '%s\n' "$value" | sed -E "s/^(<ApiKey>|[^:=\"']*${_SECRET_SEP})//")
            _is_reference "$value" && continue
        fi
        _is_placeholder "$value" && continue
        echo "    ERROR: Possible $label in $file:$num"
        found=1
    done <<< "$out"
    return $found
}

check_secrets() {
    local errors=0 sep="$_SECRET_SEP"

    # WireGuard keys: 32 bytes of base64. The provider's .conf spells them
    # PrivateKey and PresharedKey.
    _scan "WireGuard private key" \
        "(PRIVATE_KEY|PRESHARED_KEY|PrivateKey|PresharedKey)${sep}[A-Za-z0-9+/]{42,43}=" value || errors=1

    _scan "Cloudflare API token" "CF_DNS_API_TOKEN${sep}[A-Za-z0-9_-]{35,}" value || errors=1

    # Cloudflare tunnel tokens are base64 JSON with no dots in them; a JWT has dots.
    _scan "Cloudflare tunnel token or JWT" "(TOKEN|token)([\"']?[[:space:]]*[:=]|[[:space:]])[[:space:]]*[\"']?eyJ[A-Za-z0-9_+/=.-]{20,}" || errors=1

    # Compose files double each $
    _scan "bcrypt password hash" '[$][$]?2[aby][$][$]?[0-9]{2}[$][$]?[A-Za-z0-9./]{50,}' || errors=1

    _scan "private key block" \
        '^[[:space:]]*-----BEGIN (RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----' || errors=1

    _scan "Tailscale key" 'tskey-[a-z]+-[A-Za-z0-9-]{10,}' || errors=1

    # Anyone holding one of these URLs can post to it
    _scan "webhook or push URL" '/api/(push|webhook)/[A-Za-z0-9_-]{16,}' || errors=1

    _scan "API key or secret" \
        "([A-Z_]*(PASSWORD|PASSWD|_PASS|SECRET|API_KEY|APIKEY|AUTHKEY|BESZEL_KEY|_TOKEN)|api_key|apikey|apiKey)${sep}[A-Za-z0-9+/=_-]{30,}|<ApiKey>[A-Za-z0-9]{30,}" value || errors=1

    _scan "auth token" \
        "(Authorization|Bearer|TOKEN):[[:space:]]*(Bearer[[:space:]]+)?[A-Za-z0-9._-]{20,}" value || errors=1

    _scan "password" \
        "([A-Z_]+_(PASSWORD|PASSWD|PASS)|OPENVPN_USER)=[^[:space:]]{8,}" value || errors=1

    return $errors
}
