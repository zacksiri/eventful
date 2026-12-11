#!/usr/bin/env bash
# Decides whether a push to master is a release, and prints the decision as
# GitHub step outputs:
#
#   release=true   version=<version>   publish <version>
#   release=false                      not a release merge; nothing to do
#
# A push is a release only when GITHUB_SHA is exactly the merge commit of one
# merged pull request from this repository whose base is master and whose head
# is release/<version>, where <version> is the @version in mix.exs. Then
# CHANGELOG.md must have a dated, non-empty "## <version> — YYYY-MM-DD"
# section, and the tag <version> must be missing or already at GITHUB_SHA.
#
# GitHub can take a moment to associate a new merge commit with its pull
# request, so an empty association is read again (RELEASE_PR_ATTEMPTS times,
# RELEASE_PR_INTERVAL seconds apart, default 6 and 20) before the push is
# called unrelated. A release merge that fails any other check stops with an
# error instead of being skipped, as does any unexpected answer from GitHub.
#
# Reads mix.exs and CHANGELOG.md from the current directory. Environment:
# GH_TOKEN (contents: read, pull-requests: read), GITHUB_REPOSITORY,
# GITHUB_SHA and GITHUB_API_URL (set by GitHub Actions; defaults to
# https://api.github.com).
#
# Usage: release-merge.sh
set -euo pipefail

api="${GITHUB_API_URL:-https://api.github.com}"
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
sha="${GITHUB_SHA:?GITHUB_SHA is not set}"
token="${GH_TOKEN:?GH_TOKEN is not set}"
attempts="${RELEASE_PR_ATTEMPTS:-6}"
interval="${RELEASE_PR_INTERVAL:-20}"
script_dir="$(dirname "${BASH_SOURCE[0]}")"
body="$(mktemp)"
trap 'rm -f "${body}"' EXIT

fail() {
  echo "::error::$1" >&2
  exit 1
}

version="$(sed -nE 's/^  @version "([^"]+)"$/\1/p' mix.exs)"
[[ -n "${version}" ]] || fail "Could not read @version from mix.exs"

eligible="[]"
count=0
for attempt in $(seq 1 "${attempts}"); do
  status="$(
    curl --silent --show-error --output "${body}" --write-out '%{http_code}' \
      --connect-timeout 10 --max-time 60 \
      --header "Authorization: Bearer ${token}" \
      --header "Accept: application/vnd.github+json" \
      --header "X-GitHub-Api-Version: 2022-11-28" \
      "${api}/repos/${repo}/commits/${sha}/pulls"
  )" || status="000"

  [[ "${status}" == "200" ]] ||
    fail "GitHub answered ${status} when asked which pull requests merged ${sha}"

  eligible="$(
    jq -c --arg sha "${sha}" --arg repo "${repo}" '
      if type == "array" then . else error("not a list") end
      | [.[] | select(
          .merged_at != null
          and .merge_commit_sha == $sha
          and .base.ref == "master"
          and .head.repo.full_name == $repo
          and (.head.ref | startswith("release/"))
        )]
    ' "${body}" 2>/dev/null
  )" || fail "GitHub answered the pull requests for ${sha} with something other than a list"

  count="$(jq 'length' <<< "${eligible}")"
  if ((count >= 1)); then
    break
  fi

  if ((attempt < attempts)); then
    echo "No merged release/ pull request for ${sha} yet (attempt ${attempt}/${attempts}); reading again in ${interval}s." >&2
    sleep "${interval}"
  fi
done

if ((count == 0)); then
  echo "This push is not the merge of a release/<version> pull request; nothing to publish." >&2
  echo "release=false"
  exit 0
fi

((count == 1)) || fail "Found ${count} merged release/ pull requests for ${sha}; expected exactly one"

ref="$(jq -r '.[0].head.ref' <<< "${eligible}")"
number="$(jq -r '.[0].number' <<< "${eligible}")"
[[ "${ref}" == "release/${version}" ]] ||
  fail "Pull request #${number} merged ${ref}, but mix.exs is at ${version} (expected release/${version})"

# The release notes come from this version's dated CHANGELOG.md section.
heading="$(grep -m1 -E "^## ${version//./\\.} — [0-9]{4}-[0-9]{2}-[0-9]{2}$" CHANGELOG.md || true)"
[[ -n "${heading}" ]] || fail "CHANGELOG.md has no dated section '## ${version} — YYYY-MM-DD'"

notes="$(awk -v heading="${heading}" '
  $0 == heading { found = 1; next }
  found && /^## / { exit }
  found { print }
' CHANGELOG.md)"
[[ -n "$(tr -d '[:space:]' <<< "${notes}")" ]] || fail "CHANGELOG.md section '${heading}' is empty"

# A tag at another commit stops the release before anything is uploaded.
"${script_dir}/release-tag.sh" check "${version}" > /dev/null

echo "Pull request #${number} (${ref}) merged ${sha}: publishing ${version}." >&2
echo "release=true"
echo "version=${version}"
