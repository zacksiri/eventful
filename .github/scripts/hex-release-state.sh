#!/usr/bin/env bash
# Prints the public Hex state of one eventful release as GitHub step
# outputs:
#
#   package=live|missing
#   docs=live|missing
#
# It reads only the public release endpoint, so it needs no credentials: the
# workflow publishes through Hex's workload identity and stores no API key.
#
# - live: Hex serves it.
# - missing: Hex does not serve it. That includes a release still waiting for
#   an owner's approval, which only the publish token can see; mix hex.publish
#   --wait follows that state itself.
#
# Any other answer stops with an error rather than risk a second upload.
#
# Usage: hex-release-state.sh VERSION
set -euo pipefail

package_name="eventful"
version="${1:?usage: hex-release-state.sh VERSION}"
api="${HEX_API_URL:-https://hex.pm/api}"
release_url="${api}/packages/${package_name}/releases/${version}"
body="$(mktemp)"
trap 'rm -f "${body}"' EXIT

# The request is bounded, so a connection that stops answering fails this
# script instead of holding up a caller that is polling against a deadline.
status="$(
  curl --silent --show-error --output "${body}" --write-out '%{http_code}' \
    --connect-timeout "${HEX_CONNECT_TIMEOUT:-10}" --max-time "${HEX_REQUEST_TIMEOUT:-30}" \
    "${release_url}"
)"

case "${status}" in
  200)
    if ! has_docs="$(jq -er '.has_docs | if type == "boolean" then tostring else error("has_docs") end' "${body}" 2>/dev/null)"; then
      echo "::error::Hex answered ${release_url} without a readable has_docs" >&2
      exit 1
    fi

    package="live"
    docs="$([[ "${has_docs}" == "true" ]] && echo live || echo missing)"
    ;;
  404)
    package="missing"
    docs="missing"
    ;;
  *)
    echo "::error::Hex answered ${status} when asked for ${package_name} ${version}" >&2
    exit 1
    ;;
esac

echo "package=${package}"
echo "docs=${docs}"
