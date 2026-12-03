#!/usr/bin/env bash
# Register release assets in one target.
# Usage: register-package.sh --pkg <key> --version <ver> --product <product> --suite <suite>
#        [--produces "<p1> <p2>"] [--channel stable|dev] [--repo owner/repo] [--tag <tag>]
# The release tag defaults to <key>-<ver>. Assets are named <pkg>_<ver>-1+<suite>_<arch>.deb,
# or <pkg>_<ver>+<suite>_<arch>.deb for native packages.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/targets.sh"
source "${SCRIPT_DIR}/lib/pool.sh"

PKG="" VERSION="" PRODUCT="" SUITE="" PRODUCES="" CHANNEL="stable" TAG=""
REPO="$POOL_DEFAULT_REPO"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pkg) PKG="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --product) PRODUCT="$2"; shift 2 ;;
    --suite) SUITE="$2"; shift 2 ;;
    --produces) PRODUCES="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --channel) CHANNEL="$2"; shift 2 ;;
    --tag) TAG="$2"; shift 2 ;;
    *) echo "ERROR: unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$PKG" ]] || { echo "ERROR: --pkg is required"; exit 1; }
[[ -n "$VERSION" ]] || { echo "ERROR: --version is required"; exit 1; }
[[ -n "$PRODUCT" ]] || { echo "ERROR: --product is required"; exit 1; }
[[ -n "$SUITE" ]] || { echo "ERROR: --suite is required"; exit 1; }
[[ "$CHANNEL" == stable || "$CHANNEL" == dev ]] || { echo "ERROR: invalid channel '${CHANNEL}'"; exit 1; }
pool_repo_allowed "$REPO" || { echo "ERROR: release repo not served by the archive: ${REPO}"; exit 1; }
target_require_active "$PRODUCT" "$SUITE"

PRODUCED_PKGS="${PRODUCES:-$PKG}"
TAG="${TAG:-${PKG}-${VERSION}}"
mkdir -p index
touch index/packages.tsv

register_entry() {
  local arch="$1" name="$2" url="$3" deb="$4"
  local version size md5 sha1 sha256 control_b64 tmp
  version=$(dpkg-deb --field "$deb" Version)
  size=$(wc -c < "$deb")
  md5=$(md5sum "$deb" | cut -d' ' -f1)
  sha1=$(sha1sum "$deb" | cut -d' ' -f1)
  sha256=$(sha256sum "$deb" | cut -d' ' -f1)
  control_b64=$(dpkg-deb --field "$deb" | base64 -w0)
  tmp=$(mktemp)
  awk -v p="$PRODUCT" -v s="$SUITE" -v a="$arch" -v n="$name" -v c="$CHANNEL" \
    '{ chan=(NF>=12)?$12:"stable"; if ($1==p && $2==s && $3==a && $4==n && chan==c) next; print }' \
    index/packages.tsv > "$tmp"
  printf '%s %s %s %s %s %s %s %s %s %s %s %s\n' \
    "$PRODUCT" "$SUITE" "$arch" "$name" "$version" "$url" "$size" "$md5" "$sha1" "$sha256" "$control_b64" "$CHANNEL" >> "$tmp"
  mv "$tmp" index/packages.tsv
  echo "Registered: ${PRODUCT}/${SUITE} ${url}"
}

# Download the first asset that exists among the given names and register it.
register_first() {
  local arch="$1" produced="$2" pattern tmpdir url
  shift 2

  for pattern in "$@"; do
    tmpdir=$(mktemp -d)
    if gh release download "$TAG" --repo "$REPO" --pattern "$pattern" --dir "$tmpdir" 2>/dev/null; then
      url="https://github.com/${REPO}/releases/download/${TAG}/${pattern}"
      register_entry "$arch" "$produced" "$url" "$tmpdir/$pattern"
      rm -rf "$tmpdir"
      return 0
    fi
    rm -rf "$tmpdir"
  done

  return 1
}

asset_names() {
  local produced="$1" arch="$2"
  printf '%s\n' "${produced}_${VERSION}-1+${SUITE}_${arch}.deb" "${produced}_${VERSION}+${SUITE}_${arch}.deb"
}

for produced in $PRODUCED_PKGS; do
  mapfile -t names < <(asset_names "$produced" all)
  register_first all "$produced" "${names[@]}" && continue

  found=false
  for arch in amd64 arm64; do
    mapfile -t names < <(asset_names "$produced" "$arch")
    if register_first "$arch" "$produced" "${names[@]}"; then
      found=true
    else
      echo "Skipping ${arch}: no asset ${names[0]} or ${names[1]} in release ${TAG}"
    fi
  done
  [[ "$found" == true ]] || { echo "ERROR: no assets found for ${produced} ${VERSION}"; exit 1; }
done
