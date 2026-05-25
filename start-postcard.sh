#!/usr/bin/env bash
# Launches the booth postcard CLI.
# This is what the `postcard` shell alias (installed by setup-laptop.sh) runs.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# Activate the venv and exec into the CLI app.
# shellcheck source=/dev/null
source .venv/bin/activate
exec python cli_app.py
