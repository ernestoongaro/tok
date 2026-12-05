# Example custom verifiers (~/.config/tok/verifiers.sh)
#
# Define a function named `verify_<name>` matching the `verifier` column
# in your registry.conf (hyphens in the verifier name become underscores).
#
# Arguments:
#   $1 — the candidate token value
#
# Return codes:
#   0  — valid
#   1  — rejected
#   2  — unable to verify / skipped

verify_contentful() {
  local value="$1"
  local space_id="${CONTENTFUL_SPACE_ID:-your-space-id}"
  local code
  code=$(curl -sS -m 15 -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer $value" \
    "https://api.contentful.com/spaces/$space_id" 2>/dev/null)
  [[ "$code" == "200" ]] && return 0
  printf ' (HTTP %s)' "${code:-no response}" >&2
  return 1
}

verify_tailscale() {
  local value="$1"
  local code
  code=$(curl -sS -m 15 -o /dev/null -w '%{http_code}' \
    -u "$value:" \
    "https://api.tailscale.com/api/v2/tailnet/-/devices" 2>/dev/null)
  [[ "$code" == "200" ]] && return 0
  printf ' (HTTP %s)' "${code:-no response}" >&2
  return 1
}
