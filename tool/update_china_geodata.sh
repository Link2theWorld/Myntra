#!/usr/bin/env bash
# Regenerates core/geodata/cn_domain.mrs and core/geodata/cn_ip.mrs from
# MetaCubeX/meta-rules-dat (meta branch), pinned to the commit it fetched.
set -euo pipefail

repo=https://github.com/MetaCubeX/meta-rules-dat
root=$(git rev-parse --show-toplevel)
commit="${1:-$(git ls-remote "$repo" refs/heads/meta | cut -f1)}"
if [ -z "$commit" ]; then
  echo "no meta branch in $repo" >&2
  exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

raw="https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/$commit"
curl -fsSL "$raw/geo/geosite/cn.list" -o "$tmp/cn.list"
curl -fsSL "$raw/geo/geosite/tencent.list" -o "$tmp/tencent.list"
curl -fsSL "$raw/geo/geoip/cn.list" -o "$tmp/cn_ip.list"

(
  cd "$root/core"
  CGO_ENABLED=0 go run ./cmd/gengeodata \
    -domain-lists "$tmp/cn.list,$tmp/tencent.list" \
    -ip-list "$tmp/cn_ip.list" \
    -out-dir geodata
)

printf '%s/tree/%s\n' "$repo" "$commit" >"$root/core/geodata/source.txt"
echo "updated core/geodata/*.mrs from $commit"
