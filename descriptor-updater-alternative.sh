#!/usr/bin/env bash
# Standalone alternative to descriptor-updater.py. Requires Bash, curl and jq.
set -euo pipefail

# Accept timestamp aliases and versioned release tags for this UBI major only.
tag_key() {
  local tag="$1" major="$2" timestamp
  if [[ "$tag" =~ ^([0-9]+)\.([0-9]+)-([0-9]+)$ ]]; then
    [[ "${BASH_REMATCH[1]}" == "$major" ]] || return 1
    timestamp="${BASH_REMATCH[3]}"
  elif [[ "$tag" =~ ^[0-9]+$ ]]; then
    timestamp="$tag"
  else
    return 1
  fi
  printf '%s\n' "$((10#$timestamp))"
}

fetch_tags() {
  local image="$1" output="$2" url json next
  if [[ "$image" == redhat/* ]]; then
    url="https://hub.docker.com/v2/repositories/${image}/tags?page_size=100"
  else
    url="https://registry.access.redhat.com/v2/${image#*/}/tags/list"
  fi
  : > "$output"
  while [[ -n "$url" ]]; do
    json=$(curl --fail --silent --show-error --location --max-time 60 "$url") || return 1
    # Fail rather than treating an error object as an empty tag list.
    if [[ "$image" == redhat/* ]]; then
      printf '%s' "$json" | jq -er '.results | type == "array"' >/dev/null || return 1
      printf '%s' "$json" | jq -r '.results[].name' >> "$output" || return 1
    else
      printf '%s' "$json" | jq -er '.tags | type == "array"' >/dev/null || return 1
      printf '%s' "$json" | jq -r '.tags[]' >> "$output" || return 1
    fi
    next=$(printf '%s' "$json" | jq -r '.next // empty') || return 1
    url="$next"
  done
}

update_image_version() {
  local file="$1" cache_dir="$2" line image current_tag major current_key
  local tags_file tag key latest_key=-1 latest_tag='' prefix suffix
  local from_pattern='^(from:[[:space:]]*")([^"[:space:]]+)("[[:space:]]*)$'
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ $from_pattern ]] || continue
    prefix="${BASH_REMATCH[1]}"
    image="${BASH_REMATCH[2]%:*}"
    current_tag="${BASH_REMATCH[2]##*:}"
    suffix="${BASH_REMATCH[3]}"
    if [[ "$image" =~ ^redhat/ubi(9|10)-minimal$ ]] ||
       [[ "$image" =~ ^registry\.access\.redhat\.com/ubi(9|10)/ubi-minimal$ ]]; then
      major="${BASH_REMATCH[1]}"
    else
      return 0
    fi
    current_key=$(tag_key "$current_tag" "$major") || {
      printf '%s: unsupported current UBI tag %s\n' "$file" "$current_tag" >&2
      return 1
    }
    tags_file="$cache_dir/${image//\//_}"
    if [[ ! -f "$tags_file" ]]; then
      fetch_tags "$image" "$tags_file" || {
        printf 'Failed to fetch tags for %s\n' "$image" >&2
        return 1
      }
    fi
    while IFS= read -r tag; do
      key=$(tag_key "$tag" "$major") || continue
      if (( key > latest_key )); then
        latest_key="$key"
        latest_tag="$tag"
      fi
    done < "$tags_file"
    if (( latest_key < 0 )); then
      printf '%s: no supported release tags found\n' "$image" >&2
      return 1
    fi
    if (( latest_key <= current_key )); then
      printf '%s: already current (%s)\n' "$file" "$current_tag"
      return 0
    fi
    # Render first, then overwrite the existing file to retain its permissions.
    awk -v old="$line" -v replacement="${prefix}${image}:${latest_tag}${suffix}" \
      '{ if ($0 == old) print replacement; else print }' "$file" > "$cache_dir/updated.yaml"
    cat "$cache_dir/updated.yaml" > "$file"
    printf '%s: %s -> %s\n' "$file" "$current_tag" "$latest_tag"
    return 0
  done < "$file"
}

main() {
  local dependency script_dir directory file
  for dependency in curl jq; do
    command -v "$dependency" >/dev/null 2>&1 || {
      printf 'Required command not found: %s\n' "$dependency" >&2
      return 1
    }
  done
  if (( $# > 1 )); then
    printf 'Usage: %s [descriptor-directory]\n' "$0" >&2
    return 1
  fi
  script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  directory="${1:-$script_dir/image-descriptors}"
  [[ -d "$directory" ]] || { printf 'Directory not found: %s\n' "$directory" >&2; return 1; }
  UPDATER_TEMP_DIR=$(mktemp -d)
  trap 'rm -rf -- "$UPDATER_TEMP_DIR"' EXIT
  for file in "$directory"/*.yaml; do
    [[ -f "$file" ]] || continue
    update_image_version "$file" "$UPDATER_TEMP_DIR"
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
