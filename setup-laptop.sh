#!/usr/bin/env bash
# Booth laptop setup for the Postcard activation.
# Run this ONCE per laptop. Assumes:
#   1. `snow` CLI is installed (brew install snowflake-cli, or pipx install snowflake-cli)
#   2. Python 3.10+ is installed
#   3. init_db.sql has already been run against the Snowflake account by an admin
#
# postcard_rsa.p8 (the shared booth private key) is NOT in the repo. Before
# running this script, copy the current postcard_rsa.p8 from the "Snowflake
# Postcard Booth Key" item in 1Password into the repo root.
#
# What it does:
#   - Writes a `postcard` connection entry to ~/.snowflake/connections.toml
#     (keypair auth pointing at POSTCARD_USER — no password, no browser)
#   - Creates .env from .env.example with the absolute path to the key
#   - Creates a Python venv and installs requirements.txt
#   - Adds a `postcard` shell alias to ~/.zshrc / ~/.bashrc that runs ./start-postcard.sh
#   - Smoke-tests the connection end-to-end

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SNOW_CONFIG_DIR="${HOME}/.snowflake"
SNOW_CONNECTIONS="${SNOW_CONFIG_DIR}/connections.toml"
PRIVATE_KEY="${REPO_DIR}/postcard_rsa.p8"
CONNECTION_NAME="postcard"
SNOWFLAKE_ACCOUNT="${SNOWFLAKE_ACCOUNT:-ohkigjz-xlc09238}"

# ── Preflight ─────────────────────────────────────────────────
command -v snow >/dev/null 2>&1 || {
  echo "error: 'snow' CLI not found. Install with: brew install snowflake-cli" >&2
  exit 1
}
command -v python3 >/dev/null 2>&1 || {
  echo "error: 'python3' not found in PATH" >&2
  exit 1
}
[ -f "$PRIVATE_KEY" ] || {
  echo "error: private key not found at $PRIVATE_KEY" >&2
  echo "       Copy postcard_rsa.p8 from the 'Snowflake Postcard Booth Key'" >&2
  echo "       item in 1Password into the repo root, then re-run this script." >&2
  exit 1
}

chmod 600 "$PRIVATE_KEY"

# ── Write the postcard snow connection entry ─────────────────
mkdir -p "$SNOW_CONFIG_DIR"
chmod 700 "$SNOW_CONFIG_DIR"
touch "$SNOW_CONNECTIONS"
chmod 600 "$SNOW_CONNECTIONS"

python3 - "$SNOW_CONNECTIONS" "$CONNECTION_NAME" <<'PY'
import re, sys, pathlib
path, name = sys.argv[1], sys.argv[2]
text = pathlib.Path(path).read_text() if pathlib.Path(path).exists() else ""
pattern = re.compile(rf"(?ms)^\[{re.escape(name)}\].*?(?=^\[|\Z)")
new = pattern.sub("", text).rstrip() + "\n"
pathlib.Path(path).write_text(new if new.strip() else "")
PY

cat >> "$SNOW_CONNECTIONS" <<EOF

[${CONNECTION_NAME}]
account = "${SNOWFLAKE_ACCOUNT}"
user = "POSTCARD_USER"
role = "POSTCARD_ROLE"
warehouse = "POSTCARD_WH"
database = "SUMMIT_APP"
schema = "POSTCARDS"
authenticator = "SNOWFLAKE_JWT"
private_key_file = "${PRIVATE_KEY}"
EOF

echo "✓ Added '${CONNECTION_NAME}' connection to ${SNOW_CONNECTIONS}"

# ── .env ──────────────────────────────────────────────────────
if [ -f "$REPO_DIR/.env.example" ]; then
  # Start fresh from the template, then patch in the absolute key path.
  cp "$REPO_DIR/.env.example" "$REPO_DIR/.env"
  python3 - "$REPO_DIR/.env" "$PRIVATE_KEY" <<'PY'
import sys, pathlib
path, key = sys.argv[1], sys.argv[2]
p = pathlib.Path(path)
lines = []
for line in p.read_text().splitlines():
    if line.startswith("SF_PRIVATE_KEY_PATH="):
        lines.append(f"SF_PRIVATE_KEY_PATH={key}")
    else:
        lines.append(line)
p.write_text("\n".join(lines) + "\n")
PY
fi
echo "✓ .env ready"

# ── Python venv + deps ───────────────────────────────────────
if [ ! -d "$REPO_DIR/.venv" ]; then
  python3 -m venv "$REPO_DIR/.venv"
  echo "✓ Created Python venv"
fi
# shellcheck source=/dev/null
source "$REPO_DIR/.venv/bin/activate"
pip install --quiet --upgrade pip
pip install --quiet -r "$REPO_DIR/requirements.txt"
deactivate
echo "✓ Installed Python dependencies"

# ── Shell alias ──────────────────────────────────────────────
LAUNCHER="${REPO_DIR}/start-postcard.sh"
ALIAS_MARKER="# >>> snowflake-postcard alias >>>"
ALIAS_END="# <<< snowflake-postcard alias <<<"
ALIAS_BLOCK="${ALIAS_MARKER}
# Shadows \`postcard\` to launch the booth CLI (venv + cli_app.py).
# Remove this block to uninstall.
alias postcard='${LAUNCHER}'
${ALIAS_END}"

install_alias() {
  local rc="$1"
  [ -f "$rc" ] || touch "$rc"
  python3 - "$rc" "$ALIAS_MARKER" "$ALIAS_END" "$ALIAS_BLOCK" <<'PY'
import re, sys, pathlib
rc, start, end, block = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
text = pathlib.Path(rc).read_text()
pattern = re.compile(rf"{re.escape(start)}.*?{re.escape(end)}\n?", re.DOTALL)
text = pattern.sub("", text).rstrip() + "\n\n" + block + "\n"
pathlib.Path(rc).write_text(text)
PY
  echo "✓ Installed postcard alias in $rc"
}

[ -f "${HOME}/.zshrc" ]  && install_alias "${HOME}/.zshrc"
[ -f "${HOME}/.bashrc" ] && install_alias "${HOME}/.bashrc"

# ── Smoke test ────────────────────────────────────────────────
echo "→ Testing Snowflake connection..."
if snow sql -c "$CONNECTION_NAME" -q "SELECT CURRENT_USER() AS U" --format json >/dev/null 2>&1; then
  echo "✓ Connection works — booth laptop is ready."
  echo ""
  echo "Open a new terminal and type:  postcard"
  echo "(or run ./start-postcard.sh directly in this shell)"
else
  echo "✗ Connection test FAILED. Run 'snow sql -c ${CONNECTION_NAME} -q \"SELECT 1\"' to debug." >&2
  exit 1
fi
