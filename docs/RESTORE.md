# Restore Guide

Step-by-step procedures for restoring from backups. See [Backup & Restore](BACKUP.md) for backup procedures and what's included.

## Prerequisites

> The commands use `/volume1/docker/arr-stack`. Change it to your stack folder.

- A backup tarball from `scripts/arr-backup.sh --tar` (or `--encrypt`)
- Docker installed and the stack repo cloned (see [Setup Guide](SETUP.md))
- SSH access to your NAS

---

## Restore from Volume Backup

These steps restore service configs backed up by `scripts/arr-backup.sh`.

### 1. Transfer Backup to NAS

```bash
# From your local machine:
scp backup.tar.gz user@nas:/tmp/

# Ugreen NAS (if scp to /tmp doesn't work):
cat backup.tar.gz | ssh user@nas "cat > /tmp/backup.tar.gz"
```

### 2. Decrypt (if encrypted)

A backup created with `--encrypt` ends in `.tar.gz.gpg`. Keep that name when you copy it, then decrypt:

```bash
gpg --decrypt /tmp/backup.tar.gz.gpg > /tmp/backup.tar.gz
```

> **Older encrypted backups:** before this was fixed, `--encrypt` with a destination directory or `--usb` saved the encrypted file as `.tar.gz`, and `tar` rejects it ("not in gzip format"). If `file backup.tar.gz` reports `PGP symmetric key encrypted data`, decrypt it as above before extracting.

### 3. Extract

```bash
cd /tmp
tar -xzf backup.tar.gz
ls arr-stack-backup-*/
# Should show dot-env, stack-files/ and a folder for each app, such as gluetun-config/
```

Everything from here runs on the NAS, in one terminal window. Have only one `arr-stack-backup-*` folder in `/tmp`.

### 4. Put Your Settings Files Back

```bash
cd /tmp/arr-stack-backup-*/
cp dot-env /volume1/docker/arr-stack/.env
chmod 600 /volume1/docker/arr-stack/.env
[ ! -d stack-files ] || cp -a stack-files/. /volume1/docker/arr-stack/
```

Only if you use the Cloudflare tunnel, give its files back to the user it runs as, or it can't read them:

```bash
sudo chown -R 65532:65532 /volume1/docker/arr-stack/cloudflared
```

If you had changed a compose file, such as deleting Jellyfin's four `/dev/dri` lines ([Setup, step 3.1](SETUP.md#31-check-two-devices)), make the same change again now: the backup doesn't hold it, and without it the apps won't start.

On a different NAS, open `.env` and check the values that belong to the machine: its IP address, `LAN_INTERFACE`, `MEDIA_ROOT`, `PUID` and `PGID`.

### 5. Create the Apps Without Starting Them

Download the small image the restore uses first. Pi-hole stops in this step, and your NAS may then be unable to look up addresses until it starts again.

```bash
cd /volume1/docker/arr-stack
docker pull alpine

# Stop anything already running (stop, never down)
docker compose -f docker-compose.arr-stack.yml stop
docker compose -f docker-compose.utilities.yml stop

# Create what doesn't exist yet
docker compose -f docker-compose.arr-stack.yml up --no-start
```

Only if you use them, create the extras too:

```bash
# Uptime Kuma, Beszel and the other utilities
docker compose -f docker-compose.utilities.yml up --no-start

# Tailscale
docker compose -f docker-compose.tailscale.yml stop
docker compose -f docker-compose.tailscale.yml up --no-start
```

> If you are connected to the NAS over Tailscale, stopping it cuts you off. Do that part from home.

### 6. Restore the Apps

Paste this whole block. It defines a command, `restore_volume`, and changes nothing yet:

```bash
restore_volume() {
  local name="${1%/}" vol owner=0:0
  vol="arr-stack_$name"
  [ "$name" = tailscale-state ] && vol="tailscale_tailscale-state"
  # Seerr can't correct its files' owner itself; the other apps can
  [ "$name" = seerr-config ] && owner=1000:1000
  # Docker would make an empty folder for a missing one, and restore nothing
  [ -d "$name" ] || { echo "FAILED: no $name folder here"; return; }
  docker volume inspect "$vol" >/dev/null 2>&1 || { echo "Skipping $name: not set up here"; return; }
  echo "Restoring $name..."
  # Old -wal, -shm and -journal files would damage the restored database
  docker run --rm -e OWNER="$owner" -v "$PWD/$name":/source:ro -v "$vol":/dest alpine sh -ec '
    cd /source
    find . -type f | while IFS= read -r f; do rm -f "/dest/$f-wal" "/dest/$f-shm" "/dest/$f-journal"; done
    cp -a . /dest/
    find . | while IFS= read -r f; do chown -h "$OWNER" "/dest/$f"; done' || echo "FAILED: $name"
}
```

Then run it for every app:

```bash
cd /tmp/arr-stack-backup-*/
for dir in */; do
  case "$dir" in stack-files/|sonarr-config/|radarr-config/|jellyfin-config/) continue ;; esac
  restore_volume "$dir"
done
```

Stop if any line says `FAILED`. Then restore [Sonarr and Radarr](#restore-sonarr-and-radarr), using the command-line steps, and [Jellyfin](#restore-jellyfin). Leave out their `start` lines: step 7 starts everything.

### 7. Start Services

```bash
cd /volume1/docker/arr-stack
docker compose -f docker-compose.arr-stack.yml up -d
```

Then start the extras you use: `docker-compose.traefik.yml`, `docker-compose.utilities.yml`, `docker-compose.cloudflared.yml` and `docker-compose.tailscale.yml`, each with its own `docker compose -f ... up -d`.

### 8. Verify

- Check all containers are running: `docker ps`
- Open each app and confirm your settings are back
- Run `./scripts/check-vpn.sh` to verify the VPN is working
- Delete the copy in `/tmp`, which holds your passwords: `rm -r /tmp/arr-stack-backup-* /tmp/backup.tar.gz*`

---

## Restore a Single Volume

To restore one app, such as Seerr, first paste the `restore_volume` block from [step 6](#6-restore-the-apps). Then:

```bash
docker compose -f /volume1/docker/arr-stack/docker-compose.arr-stack.yml stop seerr

cd /tmp/arr-stack-backup-*/
restore_volume seerr-config

docker compose -f /volume1/docker/arr-stack/docker-compose.arr-stack.yml start seerr
```

- **Pi-hole:** run `docker pull alpine` before you stop it.
- **Uptime Kuma and Beszel** are in `docker-compose.utilities.yml`, and **Tailscale** in `docker-compose.tailscale.yml`: use that file in both commands.
- **Sonarr, Radarr and Jellyfin** restore differently, below.

---

## Restore Sonarr and Radarr

The backup holds each app's own backup zip, e.g. `sonarr-config/sonarr_backup_v4.0.20.3014_2026.09.29_06.00.47.zip`, with `config.xml` (API key, port, login settings) and the database (series or movies, quality profiles, custom formats, naming, download clients, indexers). Restore it into the **same version of the app or a newer one**: the version is in the file name, and an older version can't open a newer database.

**From the app's UI** (simplest; the app must be running):

1. Copy the zip to the computer you browse from.
2. In Sonarr, go to *System → Backup → Restore Backup*, choose the zip, and restore. On a fresh install, create the login it asks for first.
3. Sonarr restarts on the restored database. Log in with the account from the backup.

The same for Radarr, with `radarr-config/radarr_backup_*.zip`.

**From the command line** (the app stopped; shown for Sonarr, for Radarr swap `sonarr` for `radarr` throughout):

```bash
cd /tmp/arr-stack-backup-*/
docker compose -f /volume1/docker/arr-stack/docker-compose.arr-stack.yml stop sonarr

# Remove the old database's -wal/-shm first: a leftover -wal would be replayed
# onto the restored database and corrupt it. 1000:1000 is PUID:PGID from .env.
docker run --rm \
  -v "$(pwd)/sonarr-config":/backup:ro \
  -v arr-stack_sonarr-config:/config \
  alpine sh -c 'cd /config && rm -f sonarr.db-wal sonarr.db-shm &&
    unzip -o /backup/sonarr_backup_*.zip config.xml sonarr.db &&
    chown 1000:1000 config.xml sonarr.db'

docker compose -f /volume1/docker/arr-stack/docker-compose.arr-stack.yml start sonarr
```

Posters (`MediaCover/`) are not in the backup; the app downloads them again.

---

## Restore Jellyfin

The backup's `jellyfin-config/` has the same layout as the volume: `config/` (server settings, users), `root/` (library definitions), `plugins/`, and `data/jellyfin.db` (items, users, watch history). Restore it into the **same Jellyfin version or a newer one**: Jellyfin migrates the database forward on start, but an older version can't open a newer one.

```bash
cd /tmp/arr-stack-backup-*/
docker compose -f /volume1/docker/arr-stack/docker-compose.arr-stack.yml stop jellyfin

# Remove the old database's -wal/-shm first: a leftover -wal would be replayed
# onto the restored database and corrupt it.
docker run --rm \
  -v "$(pwd)/jellyfin-config":/backup:ro \
  -v arr-stack_jellyfin-config:/config \
  alpine sh -c 'rm -f /config/data/jellyfin.db-wal /config/data/jellyfin.db-shm &&
    cp -a /backup/. /config/ && cd /backup &&
    find . | while IFS= read -r f; do chown -h 0:0 "/config/$f"; done'

docker compose -f /volume1/docker/arr-stack/docker-compose.arr-stack.yml start jellyfin
```

This copies over what is in the backup and leaves the rest of the volume alone, so an existing `metadata/` folder stays. On a fresh install, images and metadata come back with a library scan (*Dashboard → Libraries → Scan All Libraries*).

To roll back only the database, copy just `data/jellyfin.db` the same way (Jellyfin stopped, `-wal` and `-shm` removed first).

---

## Restore Only `.env` and Config Files

Follow [step 4](#4-put-your-settings-files-back). `git clone` brings back the compose files, but not these.

---

## After Restore

Some services may need post-restore steps:

| Service | Post-restore action |
|---------|-------------------|
| Jellyfin | Run a library scan (Dashboard > Libraries > Scan) to bring back images and metadata; users and watch history come back with the database |
| Sonarr/Radarr | Verify download clients are connected (Settings > Download Clients > Test) |
| Prowlarr | Sync indexers (Settings > Apps > Sync App Indexers) |
| Pi-hole | Download the block lists again: `docker exec pihole pihole -g`. Query history starts from empty |
| qBittorrent | Check categories exist (right-click sidebar) |

If `configure-apps.sh` was used for initial setup, re-running it will fix any missing configuration — it's safe to re-run (idempotent).

---

## Troubleshooting

### "Skipping ...: not set up here"

The app's volume doesn't exist yet. If you use that app, run its `up --no-start` command from [step 5](#5-create-the-apps-without-starting-them), then restore again.

### Permissions errors

Check that Docker is running and your user is in the docker group. If an app says it can't write to its own files, restore it again with the block in step 6, which sets the owner.

### Wrong volume prefix

The compose files pin every volume name to `arr-stack_<volume>`, whatever the project directory is called, so `restore_volume` matches them. Only volumes created under another prefix before the names were pinned differ. Check with:
```bash
docker volume ls | grep config
```
Then change `arr-stack_` in the `restore_volume` block.
