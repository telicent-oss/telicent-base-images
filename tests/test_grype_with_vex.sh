#!/usr/bin/env bash
# Verify argument forwarding without Docker, a vulnerability DB, or network access.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEST_DIR"' EXIT
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/repo/.vex"
cp "$ROOT/grype-with-vex.sh" "$TEST_DIR/repo/"
export GRYPE_TEST_ARGS="$TEST_DIR/args"
export PATH="$TEST_DIR/bin:$PATH"
cat > "$TEST_DIR/bin/uname" <<'MOCK'
#!/usr/bin/env bash
printf 'Darwin\n'
MOCK
cat > "$TEST_DIR/bin/grype" <<'MOCK'
#!/usr/bin/env bash
set -eu
if [[ "${1:-}" == --help ]]; then
  if [[ "${GRYPE_TEST_OLD:-false}" == true ]]; then
    printf 'Old Grype\n'
  else
    printf 'Options:\n  --vex stringArray\n'
  fi
  exit 0
fi
printf '%s\n' "$@" > "$GRYPE_TEST_ARGS"
exit "${GRYPE_TEST_EXIT:-0}"
MOCK
chmod +x "$TEST_DIR/bin/"*
printf '{"statements":[]}\n' > "$TEST_DIR/repo/.vex/scoped statement.json"
printf 'ignore: []\n' > "$TEST_DIR/repo/.grype.yaml"

bash "$TEST_DIR/repo/grype-with-vex.sh" sbom:/tmp/test-sbom.json
cat > "$TEST_DIR/expected" <<'ARGS'
--by-cve
--output=table
--sort-by=severity
--show-suppressed
--vex
./.vex/scoped statement.json
-c
.grype.yaml
sbom:/tmp/test-sbom.json
ARGS
cmp "$TEST_DIR/expected" "$GRYPE_TEST_ARGS"
printf 'PASS: native VEX documents and local config forwarded without CVE-only conversion\n'

if GRYPE_TEST_OLD=true bash "$TEST_DIR/repo/grype-with-vex.sh" test:latest > "$TEST_DIR/error" 2>&1; then
  echo 'FAIL: accepted a Grype version without VEX support' >&2; exit 1
fi
grep 'lacks native --vex support' "$TEST_DIR/error" >/dev/null
printf 'PASS: fail closed when native VEX support is unavailable\n'

if GRYPE_TEST_EXIT=1 bash "$TEST_DIR/repo/grype-with-vex.sh" test:latest > "$TEST_DIR/error" 2>&1; then
  echo 'FAIL: ignored scanner failure' >&2; exit 1
fi
printf 'PASS: propagate scanner failure\n'

rm "$TEST_DIR/repo/.vex/scoped statement.json" "$TEST_DIR/repo/.grype.yaml"
bash "$TEST_DIR/repo/grype-with-vex.sh" 'registry:example.com/image:tag'
if grep -E '^--vex$|^-c$' "$GRYPE_TEST_ARGS"; then
  echo 'FAIL: added VEX/config flags when no files exist' >&2; exit 1
fi
grep '^registry:example.com/image:tag$' "$GRYPE_TEST_ARGS" >/dev/null
printf 'PASS: scan without VEX files and preserve explicit target schemes\n'
