#!/usr/bin/env bash
# Waits until Hex serves one eventful release and its docs.
#
# mix hex.publish --wait returns once an owner approves the staged release,
# which can be shortly before Hex serves it. This polls the public release
# endpoint (hex-release-state.sh) until the package and docs are both live, so
# the tag and the GitHub Release follow only a live release. It uploads
# nothing and needs no credentials.
#
# It stops with an error when:
#
# - the wait runs out (HEX_WAIT_TIMEOUT seconds, default 600);
# - the package is live but its docs stay missing for HEX_DOCS_GRACE seconds
#   (default 300);
# - Hex cannot be read HEX_WAIT_ERRORS times in a row (default 5). A request
#   that gets no answer within 30 seconds counts as one failed read.
#
# Rerunning the workflow run after any of these uploads only what Hex does not
# serve, then waits again.
#
# Usage: wait-for-hex-release.sh VERSION
set -euo pipefail

version="${1:?usage: wait-for-hex-release.sh VERSION}"
timeout="${HEX_WAIT_TIMEOUT:-600}"
interval="${HEX_WAIT_INTERVAL:-10}"
docs_grace="${HEX_DOCS_GRACE:-300}"
max_errors="${HEX_WAIT_ERRORS:-5}"
state_script="$(dirname "${BASH_SOURCE[0]}")/hex-release-state.sh"
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"

fail() {
  echo "::error::$1"
  echo "$1" >> "${summary}"
  exit 1
}

started="${SECONDS}"
errors=0
last=""
docs_missing_since=""

while true; do
  if state="$("${state_script}" "${version}")"; then
    errors=0
  else
    errors=$((errors + 1))

    if ((errors >= max_errors)); then
      fail "Hex could not be read ${errors} times in a row. Rerun this workflow run once Hex answers."
    fi

    state=""
  fi

  if [[ -n "${state}" ]]; then
    package="$(sed -n 's/^package=//p' <<< "${state}")"
    docs="$(sed -n 's/^docs=//p' <<< "${state}")"

    if [[ "package ${package}, docs ${docs}" != "${last}" ]]; then
      last="package ${package}, docs ${docs}"
      echo "eventful ${version} on Hex: ${last}"
    fi

    if [[ "${package}" == "live" && "${docs}" == "live" ]]; then
      exit 0
    fi

    # Docs approved with the package are served with it, so missing docs only
    # count from the moment the package is live.
    if [[ "${package}" == "live" && "${docs}" == "missing" ]]; then
      docs_missing_since="${docs_missing_since:-${SECONDS}}"

      if ((SECONDS - docs_missing_since >= docs_grace)); then
        fail "eventful ${version} is live on Hex without docs. Rerun this workflow run to upload them."
      fi
    else
      docs_missing_since=""
    fi
  fi

  if ((SECONDS - started >= timeout)); then
    fail "Hex did not serve eventful ${version} within ${timeout} seconds of its approval (${last:-state unknown}). Rerun this workflow run once Hex serves it."
  fi

  sleep "${interval}"
done
