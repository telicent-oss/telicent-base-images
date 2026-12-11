#!/usr/bin/env bash
# Offline integration tests for the Bash updater, including its CLI entry point.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEST_DIR"' EXIT
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/descriptors"
export FIXTURE_DIR="$TEST_DIR"
export PATH="$TEST_DIR/bin:$PATH"
cat > "$TEST_DIR/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -eu
for url in "$@"; do :; done
printf '%s\n' "$url" >> "$FIXTURE_DIR/urls"
case "$url" in
  *page=2) cat "$FIXTURE_DIR/page2.json" ;;
  *hub.docker.com/v2/repositories/redhat/ubi*-minimal/tags*) cat "$FIXTURE_DIR/hub.json" ;;
  *registry.access.redhat.com/v2/ubi10/ubi-minimal/tags/list) cat "$FIXTURE_DIR/redhat.json" ;;
  *) printf 'Unexpected URL: %s\n' "$url" >&2; exit 1 ;;
esac
MOCK
# A Python invocation must make the test fail even on machines with Python installed.
for name in python python3; do
  printf '#!/usr/bin/env bash\necho Python must not be invoked >&2\nexit 99\n' > "$TEST_DIR/bin/$name"
  chmod +x "$TEST_DIR/bin/$name"
done
chmod +x "$TEST_DIR/bin/curl"

check_update() {
  local label="$1" base="$2" expected="$3"
  printf 'schema_version: 1\nfrom: "%s"\nname: unchanged\n' "$base" > "$TEST_DIR/descriptors/image.yaml"
  printf 'schema_version: 1\nfrom: "%s"\nname: unchanged\n' "$expected" > "$TEST_DIR/expected.yaml"
  bash "$ROOT/descriptor-updater-alternative.sh" "$TEST_DIR/descriptors" > "$TEST_DIR/output"
  cmp "$TEST_DIR/expected.yaml" "$TEST_DIR/descriptors/image.yaml"
  printf 'PASS: %s\n' "$label"
}

printf '%s\n' '{"results":[{"name":"latest"},{"name":"sha256-abc"},{"name":"999-source"},{"name":"101"}],"next":null}' > "$TEST_DIR/hub.json"
check_update 'timestamp tag updates without Python' 'redhat/ubi10-minimal:100' 'redhat/ubi10-minimal:101'
check_update 'never downgrade' 'redhat/ubi10-minimal:200' 'redhat/ubi10-minimal:200'
printf '%s\n' '{"results":[{"name":"10.3-999"},{"name":"9.9-102"},{"name":"9.9-101"}]}' > "$TEST_DIR/hub.json"
check_update 'preserve UBI 9 major and repository' 'redhat/ubi9-minimal:9.9-100' 'redhat/ubi9-minimal:9.9-102'
printf '%s\n' '{"results":[{"name":"10.3-200"}]}' > "$TEST_DIR/hub.json"
check_update 'equivalent aliases leave descriptors unchanged' 'redhat/ubi10-minimal:200' 'redhat/ubi10-minimal:200'
printf '%s\n' '{"results":[{"name":"latest"}],"next":"https://hub.docker.com/page=2"}' > "$TEST_DIR/hub.json"
printf '%s\n' '{"results":[{"name":"101"}]}' > "$TEST_DIR/page2.json"
check_update 'follow Docker Hub pagination' 'redhat/ubi10-minimal:100' 'redhat/ubi10-minimal:101'
printf '%s\n' '{"tags":["latest","10.3-101","9.9-999"]}' > "$TEST_DIR/redhat.json"
check_update 'preserve Red Hat registry and UBI major' 'registry.access.redhat.com/ubi10/ubi-minimal:10.3-100' 'registry.access.redhat.com/ubi10/ubi-minimal:10.3-101'

for response in '{"results":[{"name":"latest"},{"name":"100-source"}]}' '{"detail":"registry error"}' 'invalid JSON'; do
  printf '%s\n' "$response" > "$TEST_DIR/hub.json"
  printf 'from: "redhat/ubi10-minimal:100"\n' > "$TEST_DIR/descriptors/image.yaml"
  cp "$TEST_DIR/descriptors/image.yaml" "$TEST_DIR/expected.yaml"
  if bash "$ROOT/descriptor-updater-alternative.sh" "$TEST_DIR/descriptors" > "$TEST_DIR/output" 2>&1; then
    printf 'FAIL: accepted unusable response: %s\n' "$response" >&2
    exit 1
  fi
  cmp "$TEST_DIR/expected.yaml" "$TEST_DIR/descriptors/image.yaml"
done
printf 'PASS: reject empty, malformed and error responses without modifying descriptors\n'

# Repeated images should reuse fetched tags rather than call the registry again.
printf '%s\n' '{"results":[{"name":"101"}]}' > "$TEST_DIR/hub.json"
printf 'from: "redhat/ubi10-minimal:100"\n' > "$TEST_DIR/descriptors/image.yaml"
cp "$TEST_DIR/descriptors/image.yaml" "$TEST_DIR/descriptors/second image.yaml"
: > "$TEST_DIR/urls"
bash "$ROOT/descriptor-updater-alternative.sh" "$TEST_DIR/descriptors" > "$TEST_DIR/output"
[[ "$(wc -l < "$TEST_DIR/urls" | tr -d ' ')" == 1 ]]
printf 'PASS: cache registry queries and handle filenames containing spaces\n'
