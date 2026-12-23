#!/bin/bash
# Does a fresh install work? Starts the real docker-compose.arr-stack.yml from
# .env.example with empty volumes, runs scripts/configure-apps.sh twice, backs
# up, starts again from empty volumes and restores with the commands in
# docs/RESTORE.md. Fails unless:
#   - every container becomes healthy
#   - the first run configures something and has no failures
#   - the second run configures nothing and has no failures
#   - a films folder Radarr can't write to is reported
#   - after the restore every container is healthy again, Pi-hole knows a .lan
#     name, and a third run finds nothing to configure
#
# WARNING: generated with LLM assistance and human-reviewed. Read it before you
# run it. It uses the stack's real container and volume names and deletes them
# at the end, so it refuses to start on a machine that has any of them. Never
# run it on your NAS.
#
# What it can't cover: the VPN (a placeholder container stands in for gluetun,
# see override.yml), hardware transcoding, Jellyfin's and Seerr's own setup
# pages, and anything that needs a real indexer or Usenet account.
#
# Needs Linux, docker compose, python3, git and about 10 GB of disk. CI runs it
# on every pull request. On a Mac, run it inside a Linux VM such as Colima:
#   colima ssh --profile NAME -- /path/to/tests/fresh-install/run.sh
#
# Usage: tests/fresh-install/run.sh
#   SCRIPTS_REF=<commit>  take scripts/ from that commit, to see whether this
#                         test would have caught a bug that is since fixed

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"

die() { echo "ERROR: $*" >&2; exit 2; }

[[ "$(uname -s)" == Linux ]] || die "this needs Linux; see the top of the script for how to run it on a Mac"
for tool in docker python3 git curl; do
    command -v "$tool" >/dev/null || die "$tool is not installed"
done
docker compose version >/dev/null 2>&1 || die "docker compose is not installed"

# A copy of the tracked files, so nothing here touches the checkout.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/arr-fresh-install.XXXXXX")"
trap 'find "$WORK" -delete' EXIT   # replaced once there are containers to clean up
git -C "$REPO" ls-files -z -- ':!tests' | tar -C "$REPO" --null -T - -cf - | tar -C "$WORK" -xf -
if [[ -n "${SCRIPTS_REF:-}" ]]; then
    git -C "$REPO" archive "$SCRIPTS_REF" scripts | tar -C "$WORK" -xf -
    echo "scripts/ is from $SCRIPTS_REF"
fi
cp "$HERE/override.yml" "$WORK/override.yml"
cd "$WORK"

# .env as SETUP.md has you make it, with a data folder of our own. NAS_IP is
# only where Pi-hole's port 53 is published; a spare loopback address keeps it
# clear of any DNS server this machine runs. The VPN key stays the placeholder.
sed -e "s|^NAS_IP=.*|NAS_IP=127.0.0.2|" -e "s|^MEDIA_ROOT=.*|MEDIA_ROOT=$WORK/data|" .env.example > .env
mkdir -p data/media/{tv,movies} data/torrents/{tv,movies} data/usenet/{incomplete,complete/{tv,movies}}

compose() { docker compose -f docker-compose.arr-stack.yml -f override.yml "$@"; }

# Stop before touching anything if this machine has a stack already.
compose config --format json > model.json
existing="$(
    docker ps -a --format 'container {{.Names}}'
    docker volume ls --format 'volume {{.Name}}'
    docker network ls --format 'network {{.Name}}'
)"
clash="$(python3 - "$existing" <<'EOF'
import json, sys
model = json.load(open("model.json"))
ours = {"container " + s["container_name"] for s in model["services"].values()}
ours |= {"volume " + v["name"] for v in model["volumes"].values()}
ours |= {"network " + n["name"] for n in model["networks"].values()}
print("\n".join(sorted(ours & set(sys.argv[1].splitlines()))))
EOF
)"
if [[ -n "$clash" ]]; then
    echo "$clash" >&2
    die "this machine already has the above. This test would delete them, so it stops here."
fi

cleanup() {
    local rc=$?
    set +e
    if [[ $rc -ne 0 ]]; then
        echo ""
        echo "=== containers ==="
        compose ps -a
        echo "=== last log lines ==="
        compose logs --no-color --tail 25
    fi
    # compose needs an .env, and a restore that failed may not have put it back.
    [[ -f .env ]] || cp before/.env .env
    # Everything named here was created by this run: the check above made sure.
    compose down --volumes --timeout 10 >/dev/null 2>&1 || echo "WARNING: could not remove the test stack"
    docker run --rm -v "$WORK:/work" alpine:3.20 find /work -mindepth 1 -delete
    cd / && rmdir "$WORK"
    exit "$rc"
}
trap cleanup EXIT

echo "=== pull ==="
pulled=false
for attempt in 1 2 3 4; do
    if compose pull --quiet && docker pull -q alpine; then pulled=true; break; fi
    echo "pull failed (attempt $attempt)"
    sleep $((attempt * 15))
done
$pulled || die "could not pull the images after 4 attempts"

# The containers run as PUID:PGID from .env, as they do on a NAS.
docker run --rm -v "$WORK/data:/data" alpine:3.20 chown -R 1000:1000 /data

echo "=== start, and wait for every container to be healthy ==="
compose up -d --wait --wait-timeout 600

# docs/APP-CONFIG-QUICK.md, step 1: swap qBittorrent's temporary password for
# your own. The script refuses to give the temporary one to the other apps.
QBIT_PASSWORD="your-password-$RANDOM$RANDOM"
export QBIT_PASSWORD
temporary="$(docker logs qbittorrent 2>&1 | sed -n 's/.*temporary password is provided.*: \([^[:space:]]*\).*/\1/p' | tail -n 1)"
docker exec qbittorrent sh -ec '
    api=http://localhost:8085/api/v2
    curl -sf -o /dev/null -c /tmp/cookie --data-urlencode "username=admin" --data-urlencode "password=$1" "$api/auth/login"
    curl -sf -b /tmp/cookie --data-urlencode "json={\"web_ui_password\":\"$2\"}" "$api/app/setPreferences"
    rm -f /tmp/cookie' sh "$temporary" "$QBIT_PASSWORD" \
    || { echo "FAILED: could not set qBittorrent's password"; exit 1; }

# configure RUN: runs the script as a user would, leaves its summary in $SUMMARY.
configure() {
    local rc=0
    echo ""
    echo "=== configure-apps.sh, run $1 ==="
    ./scripts/configure-apps.sh --verbose 2>&1 | tee "run-$1.log" || rc=$?
    SUMMARY="$(grep '^Summary: ' "run-$1.log" || true)"
    [[ $rc -eq 0 ]] || { echo "FAILED: run $1 exited $rc. ${SUMMARY:-It printed no summary.}"; exit 1; }
    [[ "$SUMMARY" == *", 0 failed" ]] || { echo "FAILED: run $1: ${SUMMARY:-no summary}"; exit 1; }
}

configure 1
[[ "$SUMMARY" != "Summary: 0 configured,"* ]] || { echo "FAILED: run 1 configured nothing on an empty install"; exit 1; }
configure 2
[[ "$SUMMARY" == "Summary: 0 configured,"* ]] || { echo "FAILED: run 2 should have nothing left to do. $SUMMARY"; exit 1; }

# Radarr's own API calls a folder it can't open accessible, so ask for proof
# that configure-apps.sh notices.
echo ""
echo "=== a films folder Radarr can't write to ==="
docker run --rm -v "$WORK/data/media:/media" alpine:3.20 chmod 000 /media/movies
if ./scripts/configure-apps.sh > locked.log 2>&1 || ! grep "Radarr can't write to /data/media/movies" locked.log; then
    cat locked.log
    echo "FAILED: configure-apps.sh did not report the locked folder"
    exit 1
fi
docker run --rm -v "$WORK/data/media:/media" alpine:3.20 chmod 755 /media/movies

echo ""
echo "=== back up ==="
sed "s/TRAEFIK_LAN_IP/192.168.1.11/g" pihole/dnsmasq.d/02-local-dns.conf.example > pihole/dnsmasq.d/02-local-dns.conf
mkdir backup before
ARR_BACKUP_STAGING_ROOT="$WORK/backup" ./scripts/arr-backup.sh --tar

echo ""
echo "=== start from nothing, and restore as docs/RESTORE.md says ==="
compose down --volumes --timeout 10
mv .env pihole/dnsmasq.d/02-local-dns.conf before/
tar -xzf backup/arr-stack-backup-*.tar.gz -C backup

# guide HEADING N: the Nth bash block under HEADING, with this run's folders.
# Its docker compose lines are left out: they would miss override.yml.
guide() {
    python3 - "$1" "$2" "$WORK" <<'EOF'
import re, sys
heading, n, work = sys.argv[1:]
section = open("docs/RESTORE.md").read().split("\n" + heading + "\n", 1)[1]
section = re.split(r"(?m)^##+ ", section)[0]
block = re.findall(r"```bash\n(.*?)```", section, re.S)[int(n) - 1]
block = re.sub(r"(?m)^docker compose .*\n", "", block)
print(block.replace("/tmp/", work + "/backup/").replace("/volume1/docker/arr-stack", work))
EOF
}
guide "### 4. Put Your Settings Files Back" 1 > restore-files.sh
{ guide "### 6. Restore the Apps" 1
  guide "### 6. Restore the Apps" 2
  guide "## Restore Sonarr and Radarr" 1
  guide "## Restore Sonarr and Radarr" 1 | sed 's/sonarr/radarr/g'
  guide "## Restore Jellyfin" 1; } > restore-apps.sh
bash -e restore-files.sh
compose up --no-start
bash -e restore-apps.sh 2>&1 | tee restore.log
if grep -q FAILED restore.log; then echo "FAILED: the restore, above"; exit 1; fi
compose up -d --wait --wait-timeout 600

answer="$(docker exec pihole dig +short sonarr.lan @127.0.0.1)"
[[ "$answer" == 192.168.1.11 ]] || { echo "FAILED: Pi-hole did not get its .lan names back: '$answer'"; exit 1; }
configure 3
[[ "$SUMMARY" == "Summary: 0 configured,"* ]] || { echo "FAILED: the restore lost settings. $SUMMARY"; exit 1; }

echo ""
echo "PASSED: a fresh install starts, configures cleanly, a second run changes nothing, and a restore brings it all back."
