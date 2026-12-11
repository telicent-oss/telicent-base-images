#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
GRYPE_DB_CACHE_DIR="${GRYPE_DB_CACHE_DIR:-$SCRIPT_DIR/.cache/grype/db}"
GRYPE_CHECK_FOR_APP_UPDATE="${GRYPE_CHECK_FOR_APP_UPDATE:-false}"
ENABLE_LOGGING="${ENABLE_LOGGING:-false}"

export GRYPE_DB_CACHE_DIR
export GRYPE_CHECK_FOR_APP_UPDATE

log() {
  if [[ "$ENABLE_LOGGING" == "true" ]]; then
    echo "$*"
  fi
}

build_scan_target() {
  local target=$1

  case "$target" in
    docker:*|podman:*|registry:*|docker-archive:*|oci-archive:*|oci-dir:*|singularity:*|dir:*|file:*|sbom:*|purl:*|cpes:*)
      printf '%s\n' "$target"
      return
      ;;
  esac

  if [[ -d "$target" ]]; then
    printf 'dir:%s\n' "$target"
    return
  fi

  if [[ -f "$target" ]]; then
    case "$target" in
      *.json|*.xml)
        printf 'sbom:%s\n' "$target"
        ;;
      *)
        printf 'file:%s\n' "$target"
        ;;
    esac
    return
  fi

  # Let Grype apply its default source resolution for image references.
  printf '%s\n' "$target"
}

[[ "$(uname)" == "Darwin" ]] || {
  echo "Error: macOS only. Detected: $(uname)" >&2
  exit 1
}

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <target>" >&2
  exit 1
fi

TARGET="$1"
SCAN_TARGET="$(build_scan_target "$TARGET")"

cd "$SCRIPT_DIR"
mkdir -p "$GRYPE_DB_CACHE_DIR"

command -v grype >/dev/null 2>&1 || {
  echo "Error: grype not found on PATH. Install from https://github.com/anchore/grype" >&2
  exit 1
}

shopt -s nullglob
VEX_FILES=(./.vex/*.json)
shopt -u nullglob

GRYPE_ARGS=(
  --by-cve
  --output=table
  --sort-by=severity
  --show-suppressed
)

# Let Grype process OpenVEX directly. Converting statements into CVE-only
# ignore rules loses product/package/version/architecture/distribution scope.
if (( ${#VEX_FILES[@]} > 0 )); then
  if ! grype --help | grep -- '--vex' >/dev/null; then
    echo "Error: this Grype version lacks native --vex support; please upgrade." >&2
    exit 1
  fi
  log "Loading ${#VEX_FILES[@]} scoped VEX document(s)."
  for vf in "${VEX_FILES[@]}"; do
    GRYPE_ARGS+=(--vex "$vf")
  done
fi

# Preserve repository-local scan configuration in addition to the VEX documents.
if [[ -f ".grype.yaml" ]]; then
  GRYPE_ARGS+=(-c .grype.yaml)
fi

log "Scanning target: $SCAN_TARGET"

if ! grype "${GRYPE_ARGS[@]}" "$SCAN_TARGET"; then
  echo "Error: grype scan failed for target '$TARGET' (resolved as '$SCAN_TARGET')." >&2
  exit 1
fi
