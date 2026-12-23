# Contributing

For contributors, forks, and anyone wanting to understand the project internals.

---

## Project Structure

```
ultimate-arr-stack/
├── docker-compose.traefik.yml      # Traefik reverse proxy
├── docker-compose.arr-stack.yml    # Main media stack (Jellyfin)
├── docker-compose.utilities.yml    # Optional utilities (monitoring, disk usage)
├── docker-compose.cloudflared.yml  # Cloudflare tunnel
├── traefik/                        # Traefik configuration
│   ├── traefik.yml.example         # Static config template (copy & customize)
│   ├── traefik.yml                 # Your config (gitignored)
│   └── dynamic/
│       ├── tls.yml                 # TLS settings (generic, no customization needed)
│       ├── vpn-services.yml.example    # Jellyfin routing template
│       ├── vpn-services.yml        # Your routing config (gitignored)
│       └── utilities.yml           # Utilities routing (generic)
├── .env.example                    # Environment template
├── .env                            # Your configuration (gitignored)
├── .env.e2e.example                # E2E test env template
├── .env.e2e                        # Your E2E test config (gitignored)
├── docs/                           # Documentation
│   ├── SETUP.md                    # Complete setup guide
│   ├── REFERENCE.md                # Quick reference (IPs, ports, commands)
│   ├── BACKUP.md                   # Backup & restore guide
│   ├── UPGRADING.md                # How to upgrade the stack
│   ├── HOME-ASSISTANT.md           # Home Assistant integration
│   └── LEGAL.md                    # Legal notice
├── .claude/
│   ├── instructions.md             # AI assistant instructions
│   ├── config.local.md.example     # Private config template
│   └── config.local.md             # Your private config (gitignored)
├── scripts/                        # Pre-commit hooks
└── README.md
```

---

## Architecture

### Network Topology

```
Internet → Cloudflare Tunnel (or Router Port Forward 80→8080, 443→8443)
                            │
                            ▼
           Traefik (listening on 8080/8443 on NAS)
                            │
                            ├─► Jellyfin, Seerr, Sonarr, Radarr, Bazarr (Direct)
                            │
                            └─► Gluetun (VPN Gateway)
                                    │
                                    └─► qBittorrent, SABnzbd, Prowlarr, FlareSolverr
                                        (their traffic leaves through the VPN)
```

### Multi-File Architecture

This project uses **separate Docker Compose files** for each layer:

| File | Layer | Purpose |
|------|-------|---------|
| `docker-compose.traefik.yml` | Infrastructure | Reverse proxy, SSL, networking |
| `docker-compose.cloudflared.yml` | Infrastructure | External access via Cloudflare |
| `docker-compose.arr-stack.yml` | Application | Media services |
| `docker-compose.utilities.yml` | Optional | Monitoring, disk usage tools |

**Why separate files?**
- Independent lifecycle management
- One Traefik can serve multiple stacks
- Easier troubleshooting with isolated logs
- Optional components can be skipped

**Deployment order**: arr-stack first (creates network) → Traefik → cloudflared → utilities (optional).

### Storage Structure

```
/volume1/
├── data/                  # MEDIA_ROOT
│   ├── media/             # The library: tv/ and movies/
│   ├── torrents/          # qBittorrent: tv/ and movies/
│   └── usenet/            # SABnzbd: incomplete/ and complete/
└── docker/
    └── arr-stack/
        ├── traefik/       # User-edited (bind mount)
        └── cloudflared/   # User-edited (bind mount)
```

**Service data** (Sonarr, Radarr, Jellyfin, etc.) is stored in Docker named volumes (e.g., `arr-stack_sonarr-config`), not in the repo directory. Use `scripts/arr-backup.sh` to back them up.

---

## Documentation Strategy

This project separates public documentation from private configuration:

| Type | Location | Git Tracked | Contains |
|------|----------|-------------|----------|
| **Public docs** | `docs/*.md`, `README.md` | Yes | Generic instructions with placeholders |
| **Config templates** | `*.example` files | Yes | Templates with `yourdomain.com` placeholders |
| **Your configs** | `traefik/*.yml`, `.env` | No | Your actual domain, customizations |
| **Private config** | `.claude/config.local.md` | No | Actual hostnames, IPs, usernames |
| **Credentials** | `.env` | No | Passwords, API tokens, private keys |

### Config File Pattern

Files requiring domain customization use the `.example` pattern:

```bash
# On first setup, copy templates and customize
cp traefik/traefik.yml.example traefik/traefik.yml
cp traefik/dynamic/vpn-services.yml.example traefik/dynamic/vpn-services.yml
# Edit both files: replace yourdomain.com with your actual domain
```

The actual `.yml` files are gitignored, so:
- `git pull` updates only `.example` files (won't overwrite your config)
- To get new features, manually merge changes from `.example` to your `.yml`

**Setup**: Copy `.claude/config.local.md.example` to `.claude/config.local.md` and fill in your values.

---

## Continuous Integration

`.github/workflows/ci.yml` runs on pull requests to `main`, on pushes to `main`, nightly, and on manual dispatch. It does not replace the rule that every change is tested on the NAS before it reaches `main` — nothing in CI can reach the stack — it front-loads the checks that don't need it, and it is the only gate a contributor without the local hooks passes through.

A first-time contributor's pull request runs no checks until you press **Approve and run** on it. Do that, and wait for the result, before you merge: an admin can merge without it.

Branch protection on `main` requires the three blocking jobs by name. The names below are exact: rename one in the workflow and it silently drops out of the gate.

| job | what it runs | blocks merge? |
|---|---|---|
| `bats suite` | `./setup-hooks.sh`, then `tests/run-tests.sh`: compose validity, ports and IPs, secrets hygiene, env documentation, doc links, container posture, shellcheck at `error`, the unit tests for `configure-apps.sh`, and the architecture rules (download clients inside gluetun's namespace, project names, the `arr-stack` subnet pins). The pre-commit hook runs its own eleven checks; the two overlap in intent, and the bats suite drives several of the hook's check functions directly. Registry-tag checks are guaranteed a network here. The TAP results go to the run summary. | yes |
| `lint (actionlint, hadolint, shellcheck warnings)` | actionlint over the workflows (its image bundles shellcheck, so the `run:` blocks are checked too); hadolint over the devcontainer Dockerfile with `.hadolint.yaml`; shellcheck at `warning` over `scripts/pre-commit`, qBittorrent's `bind-vpn-interface` and every tracked `*.sh` — advisory: printed and annotated, never fails the job, though a shellcheck that cannot run at all does | yes, except the advisory step |
| `supply chain (trivy, sbom)` | resolves a `package-lock.json` (gitignored, so CI writes one with `npm install --package-lock-only`; without it neither tool sees any JavaScript); syft SBOM, SPDX + CycloneDX, uploaded as the `sbom` artifact; trivy over the tree for vulnerabilities, misconfiguration and secrets, failing at HIGH/CRITICAL. Both include npm dev dependencies (the only kind this repo has) and skip `node_modules` and the vendored bats submodules | yes |
| `fresh install` | `tests/fresh-install/run.sh`: starts the real `docker-compose.arr-stack.yml` from `.env.example` with empty volumes (a placeholder stands in for the VPN), then runs `configure-apps.sh` twice. Every container must turn healthy, the first run must have no failures and the second must change nothing | once an admin adds it to the required checks |
| `nightly — trivy over every compose image` | trivy (vulnerabilities, `linux/amd64` as on the NAS) over every image the compose files use, listed by `docker compose config --profile '*'` so profile-gated services such as configarr are included — JSON reports in the `trivy-images` artifact and a per-image count table in the run summary (an image that could not be scanned is a row that says so, and fails the run) | never — diagnostic |
| `nightly — the devcontainer builds` | a `docker build` of the devcontainer Dockerfile, which nothing else builds | never — diagnostic |

`.github/workflows/updates.yml` is separate: on Mondays at 06:17 UTC, and on manual dispatch, `scripts/report-updates.sh` checks every compose image and SHA-pinned action for a newer release, and `scripts/sync-update-issue.sh` keeps one issue labelled `updates-available` open while anything is behind (a comment each time the list changes, closed when nothing is). A run that couldn't check fails instead of closing the issue. It changes no file: bumps are made by hand and tested on the NAS. Run the report locally with `scripts/report-updates.sh`.

Run the blocking checks locally before pushing: `./setup-hooks.sh && ./tests/run-tests.sh` is the whole `bats suite` job, and `tests/fresh-install/run.sh` is the `fresh install` one (Linux only, and never on your NAS: it deletes the containers and volumes it uses, so it refuses to start where they exist). The lint and supply-chain steps each run one digest-pinned image, named in the job's `env:` block — copy the step's `docker run` line with that image to reproduce it (the trivy scan expects the `trivy-cache` volume that the database-fetch step fills). [`docs/QUALITY-CONTROL-MAP.md`](docs/QUALITY-CONTROL-MAP.md) says which surface covers which capability, and where nothing does.

### Pinning policy

Everything that can float is pinned, and the pin lives next to a human-readable version so a bump is one visible line:

- **Compose images** — exact tags (`lscr.io/linuxserver/sonarr:4.0.15`), never `latest`; `tests/compose-validation.bats` fails on `latest` or an untagged image and checks each tag exists on its registry. A major-only tag (`:2` rather than `:2.5.5`) passes the test but still floats — prefer the full version. `.github/workflows/updates.yml` lists every newer tag on Mondays, in one issue labelled `updates-available`; each bump is made by hand and tested on the NAS before merge.
- **LinuxServer mods**: `DOCKER_MODS` entries carry exact tags too (`ghcr.io/vuetorrent/vuetorrent-lsio-mod:2.40.0`), never `latest`, because a mod is code fetched at every container start. `tests/compose-validation.bats` fails on `latest` or an untagged mod, and the weekly check lists newer tags as it does for images.
- **GitHub Actions** — commit SHAs with the version in a trailing comment (`actions/checkout@3d3c42e… # v7.0.1`). The same weekly check lists newer releases. To bump one, pin the release's commit (`gh api repos/<owner>/<repo>/commits/<tag> --jq .sha`) and update the comment.
- **CI tool images** — tag plus digest (`aquasec/trivy:0.74.0@sha256:…`). Bumped by hand, digest and comment together: `docker buildx imagetools inspect <image> --format '{{.Manifest.Digest}}'`.
- **The devcontainer** — deliberately tracks unpinned apt and npm packages; it is a development box, not a deployment. hadolint's version-pinning rules are ignored for it in `.hadolint.yaml`, with the reason.

## Pre-commit Hooks

This repo includes validation hooks that run on `git commit`:

| Check | Blocks? | Purpose |
|-------|---------|---------|
| Secrets | Yes | Detects real API keys, tokens, passwords, private keys and bcrypt hashes in what you are committing |
| Env vars | Yes | Ensures compose `${VAR}` are documented in `.env.example` |
| YAML syntax | Yes | Catches invalid YAML before it breaks deployment |
| Port/IP conflicts | Yes | Detects host ports or static IPs used twice, across every compose file (reads `docker compose config`; skipped without docker compose or python3) |
| Hardcoded domain | Block | Detects your hostname in tracked files (leaks identity) |
| Hardcoded domain | Warn | Detects your domain in tracked files (may be intentional) |
| NAS .env backup | Warn | Checks `.env.nas.backup` matches NAS |
| Uptime monitors | Warn | Checks Uptime Kuma monitors match services |
| Duplicate `.lan` names | Warn | Finds a `.lan` name set twice in Pi-hole's config on the NAS |
| Domain accessibility | Warn | Checks your `.lan` and external addresses answer |
| Image updates | Warn | Lists newer versions of the pinned images |
| Doc links | Yes | Finds links and images in the docs that point at nothing |

**Security note**: The secrets and hardcoded domain checks scan **all tracked files** in the repo, not just staged changes. This catches issues that may have been committed before these checks existed.

### Install

```bash
./setup-hooks.sh
```

Once per clone is enough: every worktree shares the hook, and each commit runs the checks of the worktree it is made in. If you installed the hook a while ago and commits run old checks, run it once more.

### PyYAML for full YAML validation

The YAML syntax check works best with PyYAML installed. `./setup-hooks.sh` sets that up, in `.venv` if your system Python doesn't have it. Without it the check uses `docker compose config`, which reads only the compose files, and without that it says SKIPPED.

### Test manually

```bash
./scripts/pre-commit
```

### Uninstall

```bash
rm "$(git rev-parse --git-common-dir)/hooks/pre-commit"
```

### SSH-based Checks (NAS .env backup, Uptime monitors)

Three checks require SSH — the `.env` backup sync, the Uptime Kuma monitors and duplicate `.lan` domains — and the domain-accessibility check needs the NAS config but not SSH; all access to your NAS. They gracefully skip when:
- NAS is not reachable (ping fails)
- SSH port is blocked/closed
- SSH authentication fails

**To enable these checks:**

1. **SSH key authentication** (recommended):
   ```bash
   ssh-copy-id your-user@your-nas.local
   ```

2. **Docker group membership** (for Uptime monitors check):
   ```bash
   # On NAS - allows docker commands without sudo
   sudo usermod -aG docker your-user
   # Log out and back in for group change to take effect
   ```

3. **Alternative: password auth** via `NAS_SSH_PASS` env var (requires `sshpass` installed)

## Releases

### The flow, end to end (branch-first — prevents version drift)

Every version-changing release follows this order. Doing it as one unbroken flow is what stops the CHANGELOG, tags, and GitHub releases from drifting out of sync with each other (which they have before — e.g. 1.7.19/1.7.20 shipped in commit messages with no CHANGELOG entry or release).

1. **Branch.** Make the change on a feature branch (`fix/…`, `chore/…`), commit, push.
2. **CHANGELOG entry, same branch.** Add a `## [X.Y.Z] - YYYY-MM-DD` section. This is not optional — a version bump with no CHANGELOG entry is an incomplete release. ⚠️ **Do NOT paste your real domain or NAS hostname into the entry** (e.g. `jellyfin.yourhost.cc`) — the pre-commit "Hardcoded domain" check **blocks** the commit on the hostname. Describe verification generically ("Jellyfin returned HTTP 302 through the tunnel"), not by URL.
3. **Deploy + verify on the NAS from the branch** (see CLAUDE.md → "Deploying to the NAS"): `git checkout <branch>` on the NAS, recreate the affected service(s) via compose, run the Pre-release Checklist below. Back up the config volume first for any service with a DB migration (Pi-hole, the \*arrs).
4. **Merge to `main`, push, sync the NAS** (`git checkout main && git pull`).
5. **Publish:** `gh release create vX.Y.Z --title vX.Y.Z --notes "…"` (this also creates the tag). A "tag" always means a full GitHub release with notes — never a bare `git tag`.

### Pre-release Checklist

**Every release MUST pass these checks before merging to `main` and tagging. No exceptions.**

1. **Run all BATS tests** (includes image tag validation):
   ```bash
   tests/bats-core/bin/bats tests/
   ```

2. **Verify all image tags are pullable on the NAS** — a full tear-down and pull:
   ```bash
   # SSH to the NAS, then for each compose file being released:
   cd $NAS_STACK_DIR
   docker compose -f docker-compose.arr-stack.yml pull
   docker compose -f docker-compose.traefik.yml pull
   docker compose -f docker-compose.utilities.yml pull
   ```
   Every image must pull successfully. Cached images mask bad tags — a fresh `pull` is the only way to be sure.

3. **Bring the stack up** and verify services start:
   ```bash
   docker compose -f docker-compose.traefik.yml up -d
   docker compose -f docker-compose.arr-stack.yml up -d
   # Check all containers are healthy
   docker ps --format 'table {{.Names}}\t{{.Status}}'
   ```

4. **Run E2E tests** — verify all UIs load and API responses are correct:
   ```bash
   npm run test:e2e
   ```
   This logs into each service, takes screenshots of every dashboard, and asserts root folders and media libraries are present. Every test must pass; one skip is normal (the killswitch test only runs with `ALLOW_DISRUPTIVE_TESTS=1`, as it stops the live gluetun). Screenshots are saved to `tests/e2e/screenshots/` for visual review.

### Tagging and Publishing

**Normal path — publish a new release** (creates the tag and the GitHub release together):

```bash
gh release create vX.Y.Z --title "vX.Y.Z" --notes "$(cat <<'EOF'
## Changed
- **Service** old → new. One line on how it was verified on the NAS.
EOF
)"
```

Keep the notes hostname-free (same rule as the CHANGELOG). The release notes are the CHANGELOG entry, lightly trimmed.

**Edge case — moving an existing tag.** Force-pushing a tag resets the GitHub release to Draft status. After moving a tag to a new commit:

```bash
# Move tag to new commit
git tag -d v1.x && git tag v1.x
git push origin :refs/tags/v1.x && git push origin v1.x

# REQUIRED: Fix the release status (force-push sets it to Draft)
gh release edit v1.x --draft=false --latest
```

Without the `gh release edit` step, the release stays Draft and won't show as Latest.

---

## Scripts Structure

```
scripts/
├── arr-backup.sh           # Backup all Docker named volumes
├── fix-radarr-paths.sh     # Fix Radarr paths after TRaSH naming organize
├── pre-commit              # Main hook (setup-hooks.sh installs a file in .git/hooks/ that runs it)
└── lib/
    ├── common.sh               # Shared functions (NAS config, SSH, file scanning)
    ├── check-secrets.sh        # Detect API keys, private keys
    ├── check-env-vars.sh       # Ensure compose vars are documented
    ├── check-yaml-syntax.sh    # Validate YAML syntax
    ├── check-conflicts.sh      # Detect port/IP conflicts
    ├── compose-conflicts.py    # The clash logic check-conflicts.sh runs on the rendered compose model
    ├── check-hardcoded-domain.sh  # Detect domain/hostname in tracked files
    ├── check-env-backup.sh     # Compare .env.nas.backup with NAS
    ├── check-uptime-monitors.sh   # Verify Uptime Kuma monitors
    ├── check-dns-duplicates.sh # Detect duplicate .lan domains
    ├── check-domains.sh        # Verify domain accessibility
    ├── check-image-versions.sh # Check for stale Docker image tags
    ├── configure-helpers.sh    # HTTP layer + output helpers for configure-apps.sh
    └── bazarr-language-plan.py # Decides Bazarr's subtitle-profile changes (pure; unit-tested)
```

The `common.sh` library provides shared functions used by all checks:
- **NAS config**: Reads hostname/user from `.claude/config.local.md`
- **Domain config**: Reads domain from `.env` or `.env.nas.backup`
- **SSH helpers**: Standardized SSH commands with timeouts
- **File scanning**: Functions to get tracked/staged files
