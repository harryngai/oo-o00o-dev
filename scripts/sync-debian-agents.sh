#!/usr/bin/env bash
# Debian guest entry point retained for existing Termux installations.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$DIR/sync-agents.py" "${1:-/mnt/oo-agents}" termux
