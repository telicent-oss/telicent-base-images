#!/usr/bin/env bash
# Optional integration check using real Grype and a Syft JSON SBOM of UBI 10 Java.
# Usage: bash tests/test_grype_vex_scope.sh /path/to/java.sbom.json
# Requires a populated Grype DB with CVE-2025-60753; never downloads a database.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SBOM="${1:?Usage: $0 /path/to/ubi10-java.sbom.json}"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEST_DIR"' EXIT
export GRYPE_DB_CACHE_DIR="${GRYPE_DB_CACHE_DIR:-$ROOT/.cache/grype/db}"
export GRYPE_DB_AUTO_UPDATE=false
export GRYPE_CHECK_FOR_APP_UPDATE=false
jq '.artifacts |= map(select(.name == "bsdtar")) | .artifactRelationships = []' "$SBOM" > "$TEST_DIR/sbom.json"
PURL=$(jq -er '.artifacts[0].purl' "$TEST_DIR/sbom.json")
[[ "$PURL" == *'bsdtar@3.7.7-11.el10_2?'* && "$PURL" == *'arch=aarch64'* && "$PURL" == *'distro=rhel-10.3'* ]] || { echo 'Expected reviewed UBI 10 bsdtar version' >&2; exit 1; }

check_scope() {
  local label="$1" product="$2" expected_ignored="$3"
  jq --arg product "$product" \
    '.statements = [.statements[-1]] | .statements[0].products = [{"@id": $product}]' \
    "$ROOT/.vex/CVE-2025-60753.openvex.json" > "$TEST_DIR/vex.json"
  grype "sbom:$TEST_DIR/sbom.json" --by-cve --vex "$TEST_DIR/vex.json" -o json > "$TEST_DIR/results.json"
  jq -e --argjson ignored "$expected_ignored" '
    ([.ignoredMatches[]? | select(.vulnerability.id == "CVE-2025-60753")] | length) == $ignored and
    ([.matches[]? | select(.vulnerability.id == "CVE-2025-60753")] | length) == (1 - $ignored)
  ' "$TEST_DIR/results.json" >/dev/null
  printf 'PASS: %s\n' "$label"
}

check_scope 'exact product identity suppresses the reviewed CVE' "$PURL" 1
check_scope 'different package is not suppressed' "${PURL/bsdtar@/other-package@}" 0
check_scope 'different version is not suppressed' "${PURL/3.7.7-11.el10_2/0.0-0.el10}" 0
check_scope 'different architecture is not suppressed' "${PURL/arch=aarch64/arch=x86_64}" 0
check_scope 'different distro is not suppressed' "${PURL/distro=rhel-10.3/distro=rhel-9.9}" 0
