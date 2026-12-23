#!/bin/bash
# Installs this repo's pre-commit hook. Run once per clone: ./setup-hooks.sh
#
# Generated with LLM assistance and human-reviewed. Read it before you run it.

set -e

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK_SRC="$REPO/scripts/pre-commit"

echo "Installing git hooks for ultimate-arr-stack..."
echo ""

# Let git say where hooks go. Every worktree of a clone shares the hooks of the
# main .git directory, and inside a worktree .git is just a pointer file, so a
# test for a .git directory would wrongly give up there.
if ! COMMON_GIT_DIR="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
    echo "ERROR: $REPO is not inside a git clone."
    exit 1
fi
HOOKS_DIR="$COMMON_GIT_DIR/hooks"
mkdir -p "$HOOKS_DIR"

# One hook serves every worktree of the clone, so it must not name a checkout:
# it runs the scripts/pre-commit of whichever worktree is committing, and stops
# the commit if that is missing. Written beside and moved into place, because
# older versions installed a symlink and writing through it would overwrite
# scripts/pre-commit itself.
HOOK="$HOOKS_DIR/pre-commit"
cat > "$HOOK.new" <<'EOF'
#!/bin/sh
# Installed by ultimate-arr-stack's setup-hooks.sh. Runs the checks of the
# worktree you are committing in.
top="$(git rev-parse --show-toplevel)" || exit 1
if [ ! -x "$top/scripts/pre-commit" ]; then
    echo "COMMIT STOPPED: $top/scripts/pre-commit is missing or not executable, so nothing was checked." >&2
    exit 1
fi
exec "$top/scripts/pre-commit" "$@"
EOF
chmod +x "$HOOK.new"
mv -f "$HOOK.new" "$HOOK"
echo "  Installed $HOOK"

chmod +x "$HOOK_SRC" "$REPO"/scripts/lib/*.sh
echo "  Made the hook and its checks executable"

# ---------------------------------------------------------------------------
# PyYAML, for the hook's YAML syntax check.
#
# If the system python3 already has it (most Linux, including the NAS), do
# nothing. Otherwise build a repo-local .venv — macOS ships an
# externally-managed Python (PEP 668) that refuses `pip install`, which is why
# the check used to run degraded on exactly the machine where commits happen.
# ---------------------------------------------------------------------------
if python3 -c "import yaml" 2>/dev/null; then
    echo "  PyYAML: already available via system python3"
elif [[ -x "$REPO/.venv/bin/python3" ]] && "$REPO/.venv/bin/python3" -c "import yaml" 2>/dev/null; then
    echo "  PyYAML: already available via .venv"
elif python3 -m venv "$REPO/.venv" 2>/dev/null &&
     "$REPO/.venv/bin/pip" install --quiet pyyaml 2>/dev/null; then
    echo "  PyYAML: installed into .venv (gitignored)"
else
    echo "  WARNING: could not provide PyYAML."
    echo "           The hook will fall back to 'docker compose config', or"
    echo "           report YAML validation as SKIPPED if that is missing too."
fi

echo ""
echo "Done. The hook now runs on every 'git commit'."
echo "Run it by hand: ./scripts/pre-commit"
echo "Remove it:      rm \"$HOOKS_DIR/pre-commit\""
