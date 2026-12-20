# shellcheck shell=bash
# Example custom approvers (~/.config/tok/approvers.sh)
#
# Define a function named `approve_<name>` matching `TOK_APPROVER=<name>`
# (hyphens in the approver name become underscores).
#
# Arguments:
#   $1 — key name (or "_all")
#   $2 — lease TTL in seconds
#   $3 — caller context / reason (e.g. "tok get gmail_ernesto")
#
# Return codes:
#   0  — approved (tok grants lease and releases secret)
#   1  — denied or timed out (tok fails closed)
#
# Alternatively, set TOK_APPROVER=/path/to/any/executable to use a standalone
# script/binary in any language with the same 3 arguments and exit-code contract.

# Example: Telegram bot with inline Approve/Deny (skeleton)
approve_telegram() {
  local key="$1" ttl="$2" reason="$3"
  : "${TOK_TELEGRAM_BOT_TOKEN:?Set TOK_TELEGRAM_BOT_TOKEN}"
  : "${TOK_TELEGRAM_CHAT_ID:?Set TOK_TELEGRAM_CHAT_ID}"
  # Send inline keyboard message & poll getUpdates for approve:<nonce> / deny:<nonce>
  printf 'tok: telegram approver example — customize for your bot (%s)\n' "$key" >&2
  return 1
}

# Example: Pushover / webhook / YubiKey / 1Password custom gate
approve_custom_webhook() {
  local key="$1" ttl="$2" reason="$3"
  curl -sf -m 60 -X POST "https://your-approver.example.com/approve" \
    --data-urlencode "key=${key}" --data-urlencode "ttl=${ttl}" \
    --data-urlencode "reason=${reason}" >/dev/null
}
