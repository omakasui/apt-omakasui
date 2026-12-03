#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT
mkdir -p "$SANDBOX/index"
cp "$ROOT/index/packages.tsv" "$ROOT/index/targets.tsv" "$SANDBOX/index/"

(cd "$SANDBOX" && bash "$ROOT/scripts/update-index.sh") >/dev/null

# Compressed indexes must be reproducible across regenerations.
first_gzip=$(sha256sum "$SANDBOX/omabuntu/dists/noble/main/binary-amd64/Packages.gz")
(cd "$SANDBOX" && bash "$ROOT/scripts/update-index.sh") >/dev/null
second_gzip=$(sha256sum "$SANDBOX/omabuntu/dists/noble/main/binary-amd64/Packages.gz")
[[ "$first_gzip" == "$second_gzip" ]] || { echo 'ERROR: gzip output is not reproducible'; exit 1; }

assert_absent() {
  local pattern="$1" file="$2"
  [[ -f "$file" ]] || { echo "ERROR: missing $file"; exit 1; }
  ! grep -q "^Package: ${pattern}" "$file" || { echo "ERROR: ${pattern} leaked into ${file}"; exit 1; }
}

for suite in noble resolute; do
  file="$SANDBOX/omabuntu/dists/$suite/main/binary-amd64/Packages"
  assert_absent 'omadeb-' "$file"
done

file="$SANDBOX/omadeb/dists/trixie/main/binary-amd64/Packages"
assert_absent 'omakub-' "$file"

for target in $(awk '$4=="active"{print $1 "/" $2}' "$SANDBOX/index/targets.tsv"); do
  product=${target%/*}; suite=${target#*/}
  stable="$SANDBOX/$product/dists/$suite/main/binary-amd64/Packages"
  dev="$SANDBOX/$product/dists/${suite}-dev/main/binary-amd64/Packages"
  missing=$(comm -23 <(awk '/^Package:/{print $2}' "$stable" | sort -u) <(awk '/^Package:/{print $2}' "$dev" | sort -u))
  [[ -z "$missing" ]] || { echo "ERROR: stable fallback mismatch for $target: ${missing//$'\n'/ }"; exit 1; }
done

# Deprecated targets must not be generated.
for target in $(awk '$4=="deprecated"{print $1 "/" $2}' "$SANDBOX/index/targets.tsv"); do
  [[ ! -e "$SANDBOX/${target%/*}/dists/${target#*/}" ]] || { echo "ERROR: deprecated target ${target} was generated"; exit 1; }
done

# Test dev override.
awk '!($1=="omadeb" && $2=="trixie" && $4=="omakasui-nvim" && $12=="dev") { print }
     $1=="omadeb" && $2=="trixie" && $4=="omakasui-nvim" && $12=="stable" && !done { $12="dev"; dev=$0; done=1 }
     END { print dev }' "$SANDBOX/index/packages.tsv" > "$SANDBOX/index/packages.tmp"
mv "$SANDBOX/index/packages.tmp" "$SANDBOX/index/packages.tsv"
(cd "$SANDBOX" && bash "$ROOT/scripts/update-index.sh" --targets omadeb/trixie) >/dev/null
[[ "$(grep -c '^Package: omakasui-nvim$' "$SANDBOX/omadeb/dists/trixie-dev/main/binary-amd64/Packages")" == 1 ]] || {
  echo 'ERROR: dev override did not suppress stable fallback'; exit 1;
}

# Test target-scoped mutations.
before_omabuntu=$(awk '$1=="omabuntu"' "$SANDBOX/index/packages.tsv" | sha256sum)
(cd "$SANDBOX" && bash "$ROOT/scripts/promote-packages.sh" --pkg omakasui-nvim --product omadeb --suite trixie) >/dev/null
after_omabuntu=$(awk '$1=="omabuntu"' "$SANDBOX/index/packages.tsv" | sha256sum)
[[ "$before_omabuntu" == "$after_omabuntu" ]] || { echo 'ERROR: promotion crossed product boundary'; exit 1; }
[[ "$(awk '$1=="omadeb" && $2=="trixie" && $4=="omakasui-nvim" && $12=="stable"{n++} END{print n+0}' "$SANDBOX/index/packages.tsv")" == 1 ]]

# Test an unscoped bulk promotion across active products and suites.
awk '($1=="omabuntu" && $2=="noble" && $4=="omakasui-nvim") ||
     ($1=="omadeb" && $2=="trixie" && $4=="omakasui-nvim") { $12="dev" }
     { print }' "$SANDBOX/index/packages.tsv" > "$SANDBOX/index/packages.tmp"
mv "$SANDBOX/index/packages.tmp" "$SANDBOX/index/packages.tsv"
(cd "$SANDBOX" && bash "$ROOT/scripts/promote-packages.sh" --all) >/dev/null
[[ "$(awk '$1=="omabuntu" && $2=="noble" && $4=="omakasui-nvim" && $12=="dev"{n++} END{print n+0}' "$SANDBOX/index/packages.tsv")" == 0 ]]
[[ "$(awk '$1=="omadeb" && $2=="trixie" && $4=="omakasui-nvim" && $12=="dev"{n++} END{print n+0}' "$SANDBOX/index/packages.tsv")" == 0 ]]

(cd "$SANDBOX" && bash "$ROOT/scripts/remove-entries.sh" --package omakasui-nvim --product omadeb --suite trixie) >/dev/null
! awk '$1=="omadeb" && $2=="trixie" && $4=="omakasui-nvim"{found=1} END{exit !found}' "$SANDBOX/index/packages.tsv"
awk '$1=="omabuntu" && $4=="omakasui-nvim"{found=1} END{exit !found}' "$SANDBOX/index/packages.tsv"

# Assets of other release repos get namespaced pool paths; unknown repos are rejected.
source "$ROOT/scripts/lib/pool.sh"
monorepo_url="https://github.com/omakasui/omakasui-packages/releases/download/configs/v0.1.0/omakub-configs_0.1.0+noble_all.deb"
monorepo_path="pool/omakasui-packages/configs/v0.1.0/omakub-configs_0.1.0+noble_all.deb"
[[ "$(pool_filename "$monorepo_url")" == "$monorepo_path" ]] || { echo 'ERROR: wrong namespaced pool path'; exit 1; }
[[ "$(pool_source "$monorepo_path")" == "omakasui/omakasui-packages configs/v0.1.0 omakub-configs_0.1.0+noble_all.deb" ]] || {
  echo 'ERROR: namespaced pool path resolves to the wrong release'; exit 1;
}
[[ "$(pool_source pool/omakasui-nvim-0.0.3/omakub-nvim.deb)" == "omakasui/build-apt-omakasui omakasui-nvim-0.0.3 omakub-nvim.deb" ]] || {
  echo 'ERROR: flat pool path resolves to the wrong release'; exit 1;
}
! pool_filename "https://github.com/someone/else/releases/download/v1/file.deb" 2>/dev/null || {
  echo 'ERROR: unknown release repo accepted'; exit 1;
}

awk '$1=="omabuntu" && $2=="noble" && $4=="omakub-nvim" && !done { $4="omakub-configs"; $6=url; print; done=1 }' \
  url="$monorepo_url" "$SANDBOX/index/packages.tsv" >> "$SANDBOX/index/packages.tsv"
(cd "$SANDBOX" && bash "$ROOT/scripts/update-index.sh" --targets omabuntu/noble) >/dev/null
grep -qx "Filename: ${monorepo_path}" "$SANDBOX/omabuntu/dists/noble/main/binary-amd64/Packages" || {
  echo 'ERROR: namespaced pool path missing from the index'; exit 1;
}

echo 'Repository isolation tests OK.'
