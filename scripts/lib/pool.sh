#!/usr/bin/env bash
# Release repositories whose assets the archive serves, and their pool paths.
#
# The build repo keeps the flat layout, pool/<tag>/<file>. Every other repo is
# namespaced by its name, pool/<repo>/<tag>/<file>, and its tags may contain
# slashes (configs/v0.1.0). worker.js keeps the same list in POOL_REPOS.

POOL_DEFAULT_REPO="omakasui/build-apt-omakasui"
POOL_REPOS=("omakasui/omakasui-packages")

pool_repo_allowed() {
  local repo="$1" allowed

  [[ "$repo" == "$POOL_DEFAULT_REPO" ]] && return 0

  for allowed in "${POOL_REPOS[@]}"; do
    [[ "$repo" == "$allowed" ]] && return 0
  done

  return 1
}

# Print the pool path of a release asset URL. Fails for repos not listed above.
pool_filename() {
  local url="$1" path repo rest tag file

  if [[ "$url" != https://github.com/*/*/releases/download/*/* ]]; then
    echo "ERROR: not a release asset URL: ${url}" >&2
    return 1
  fi

  path="${url#https://github.com/}"
  repo="${path%%/releases/download/*}"
  rest="${path#*/releases/download/}"
  tag="${rest%/*}"
  file="${rest##*/}"

  if [[ "$repo" == "$POOL_DEFAULT_REPO" ]]; then
    printf 'pool/%s/%s\n' "$tag" "$file"
  elif pool_repo_allowed "$repo"; then
    printf 'pool/%s/%s/%s\n' "${repo#*/}" "$tag" "$file"
  else
    echo "ERROR: release repo not served by the archive: ${repo}" >&2
    return 1
  fi
}

# Print "<repo> <tag> <file>" for a pool path written by pool_filename.
pool_source() {
  local filename="$1" rest namespace allowed

  rest="${filename#pool/}"
  namespace="${rest%%/*}"

  for allowed in "${POOL_REPOS[@]}"; do
    if [[ "$namespace" == "${allowed#*/}" ]]; then
      rest="${rest#*/}"
      printf '%s %s %s\n' "$allowed" "${rest%/*}" "${rest##*/}"
      return 0
    fi
  done

  printf '%s %s %s\n' "$POOL_DEFAULT_REPO" "${rest%/*}" "${rest##*/}"
}
