#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_ROOT="${1:?Usage: apply-aero-overlay.sh /path/to/openharmony/source}"
PRODUCT="${2:?Usage: apply-aero-overlay.sh /path/to/openharmony/source adl}"
MODE="${3:-apply}"

if [[ "$PRODUCT" != "adl" ]]; then
  printf 'Project Aero supports only the x86 adl product, not %s\n' "$PRODUCT" >&2
  exit 1
fi
case "$MODE" in
  apply|--revert) ;;
  *)
    printf 'Usage: %s /path/to/openharmony/source adl [apply|--revert]\n' "$0" >&2
    exit 2
    ;;
esac

PYTHON="${PYTHON:-python3}"
if ! "$PYTHON" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
  PYTHON=python
fi

"$PYTHON" - "$ROOT" "$SOURCE_ROOT" "$MODE" <<'PY'
from pathlib import Path
import sys

sys.path.insert(0, str(Path(sys.argv[1]) / "scripts"))
import aero_overlay

if sys.argv[3] == "--revert":
    aero_overlay.revert(Path(sys.argv[2]))
else:
    aero_overlay.apply(Path(sys.argv[1]), Path(sys.argv[2]))
PY
