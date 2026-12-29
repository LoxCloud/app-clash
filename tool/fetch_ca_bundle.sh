#!/usr/bin/env bash
# Puts the CA bundle the Core embeds at concord/assets/ca-certificates.crt. The
# hash makes a new bundle from https://curl.se/docs/caextract.html a reviewed bump.
set -euo pipefail

name=cacert-2026-09-25.pem
sha256=a41b5d356aea97a529fe27e0f7316d2f9d946d75927476cf9cf1b90637d00505
bundle="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/concord/assets/ca-certificates.crt"

digest() {
  if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

download="$(mktemp)"
trap 'rm -f "$download"' EXIT
curl -fsSL --retry 3 -o "$download" "https://curl.se/ca/$name"
actual="$(digest "$download")"
if [[ "$actual" != "$sha256" ]]; then
  echo "error: $name has SHA-256 $actual, not $sha256" >&2
  exit 1
fi
cat "$download" >"$bundle"
echo "wrote $name to concord/assets/ca-certificates.crt"
