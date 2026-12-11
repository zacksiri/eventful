#!/usr/bin/env bash
# Reads or creates the release tag <VERSION> on GitHub, at the commit the
# release workflow runs for (GITHUB_SHA, the merge of release/<VERSION> into
# master).
#
#   release-tag.sh check VERSION   prints tag=missing or tag=present
#   release-tag.sh create VERSION  creates the tag when it is missing
#
# Both stop with an error when the tag already points at another commit, so
# a release never moves a tag and a conflicting tag stops the workflow before
# anything is uploaded. An annotated tag is followed to its commit.
#
# The tag is created through the REST API as a lightweight tag at GITHUB_SHA;
# that needs a token with contents: write (GH_TOKEN). Checking needs only
# read access. Any answer other than found or not found stops with an error
# rather than risk creating a tag that exists.
#
# Environment: GH_TOKEN, GITHUB_REPOSITORY, GITHUB_SHA and GITHUB_API_URL
# (set by GitHub Actions; defaults to https://api.github.com).
#
# Usage: release-tag.sh check|create VERSION
set -euo pipefail

mode="${1:?usage: release-tag.sh check|create VERSION}"
version="${2:?usage: release-tag.sh check|create VERSION}"
api="${GITHUB_API_URL:-https://api.github.com}"
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
sha="${GITHUB_SHA:?GITHUB_SHA is not set}"
token="${GH_TOKEN:?GH_TOKEN is not set}"
# Eventful tags releases with the bare version (3.3.0, not v3.3.0); the docs
# source_ref in mix.exs links to that tag.
tag="${version}"
body="$(mktemp)"
trap 'rm -f "${body}"' EXIT

case "${mode}" in
  check | create) ;;
  *)
    echo "usage: release-tag.sh check|create VERSION" >&2
    exit 2
    ;;
esac

# Prints the HTTP status; the response body is left in ${body}.
github() {
  local method="$1" path="$2" data="${3:-}"
  local args=(
    --silent --show-error --output "${body}" --write-out '%{http_code}'
    --connect-timeout 10 --max-time 60
    --request "${method}"
    --header "Authorization: Bearer ${token}"
    --header "Accept: application/vnd.github+json"
    --header "X-GitHub-Api-Version: 2022-11-28"
  )
  if [[ -n "${data}" ]]; then
    args+=(--header "Content-Type: application/json" --data "${data}")
  fi
  local status
  status="$(curl "${args[@]}" "${api}${path}")" || status="000"
  echo "${status}"
}

fail() {
  echo "::error::$1" >&2
  exit 1
}

# Prints the commit the tag points at, or nothing when the tag is missing.
tag_commit() {
  local status type object
  status="$(github GET "/repos/${repo}/git/ref/tags/${tag}")"

  case "${status}" in
    404) return 0 ;;
    200) ;;
    *) fail "GitHub answered ${status} when asked for tag ${tag}" ;;
  esac

  # An exact ref is an object; a prefix match would be a list.
  type="$(jq -r 'if type == "object" then .object.type // empty else empty end' "${body}")"
  object="$(jq -r 'if type == "object" then .object.sha // empty else empty end' "${body}")"
  [[ -n "${type}" && -n "${object}" ]] || fail "GitHub answered tag ${tag} without a readable object"

  # Follow annotated tags (a tag may point at another tag) to the commit.
  for _ in 1 2 3 4 5; do
    if [[ "${type}" == "commit" ]]; then
      echo "${object}"
      return 0
    fi
    [[ "${type}" == "tag" ]] || fail "Tag ${tag} points at a ${type}, not a commit"

    status="$(github GET "/repos/${repo}/git/tags/${object}")"
    [[ "${status}" == "200" ]] || fail "GitHub answered ${status} when asked for tag object ${object}"
    type="$(jq -r '.object.type // empty' "${body}")"
    object="$(jq -r '.object.sha // empty' "${body}")"
    [[ -n "${type}" && -n "${object}" ]] || fail "GitHub answered tag object for ${tag} without a readable object"
  done

  fail "Tag ${tag} nests too many tag objects"
}

current="$(tag_commit)"

if [[ -n "${current}" && "${current}" != "${sha}" ]]; then
  fail "Tag ${tag} exists at ${current}, not at this merge ${sha}"
fi

if [[ "${mode}" == "check" ]]; then
  if [[ -n "${current}" ]]; then
    echo "Tag ${tag} already exists at this merge ${sha}." >&2
    echo "tag=present"
  else
    echo "tag=missing"
  fi
  exit 0
fi

if [[ -n "${current}" ]]; then
  echo "Tag ${tag} already exists at this merge ${sha}."
  exit 0
fi

data="$(jq -cn --arg ref "refs/tags/${tag}" --arg sha "${sha}" '{ref: $ref, sha: $sha}')"
status="$(github POST "/repos/${repo}/git/refs" "${data}")"

case "${status}" in
  201)
    echo "Created tag ${tag} at ${sha}."
    ;;
  422)
    # Created meanwhile (for example by an earlier attempt whose answer was
    # lost): accept it only if it points at this merge.
    current="$(tag_commit)"
    [[ "${current}" == "${sha}" ]] ||
      fail "GitHub refused to create tag ${tag} (422); it is at ${current:-no commit}, not at this merge ${sha}"
    echo "Tag ${tag} already exists at this merge ${sha}."
    ;;
  *)
    fail "GitHub answered ${status} when creating tag ${tag} at ${sha}"
    ;;
esac
