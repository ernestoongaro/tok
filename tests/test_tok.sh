#!/usr/bin/env bash
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOK="$REPO_DIR/tok"

PASS=0
FAIL=0

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf '  PASS  %s\n' "$label"
    PASS=$((PASS + 1))
  else
    printf '  FAIL  %s\n        expected: [%s]\n        actual:   [%s]\n' "$label" "$expected" "$actual" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_contains() {
  local label="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    printf '  PASS  %s\n' "$label"
    PASS=$((PASS + 1))
  else
    printf '  FAIL  %s\n        expected substring: [%s]\n        in: [%s]\n' "$label" "$needle" "$haystack" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_rc() {
  local label="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf '  PASS  %s\n' "$label"
    PASS=$((PASS + 1))
  else
    printf '  FAIL  %s (expected rc=%s, got rc=%s)\n' "$label" "$expected" "$actual" >&2
    FAIL=$((FAIL + 1))
  fi
}

printf '\nRunning tok test suite...\n\n'

# 1. Syntax check
bash -n "$TOK"
assert_rc "bash -n syntax check" 0 $?

# Isolated environment for file backend tests
export TOK_CONFIG_DIR="$TMP_ROOT/cfg"
export TOK_DATA_DIR="$TMP_ROOT/data"
export TOK_REGISTRY="$TOK_CONFIG_DIR/registry.conf"
export TOK_VERIFIERS="$TOK_CONFIG_DIR/verifiers.sh"
export TOK_FILE_STORE="$TOK_DATA_DIR/store.env"
export TOK_BACKEND="file"
export TOK_SERVICE="tok-test"

# 2. tok init
"$TOK" init >/dev/null
assert_rc "tok init succeeds" 0 $?
if [[ -f "$TOK_REGISTRY" ]]; then
  assert_eq "tok init creates registry.conf" "exists" "exists"
else
  assert_eq "tok init creates registry.conf" "exists" "missing"
fi

# 3. tok doctor on file backend
doc_out="$("$TOK" doctor)"
assert_rc "tok doctor succeeds" 0 $?
assert_contains "tok doctor reports OK" "OK (write/read/delete succeeded on file)" "$doc_out"

# Set up custom registry & verifiers for tests
SYNC_ENV="$TMP_ROOT/app/.env"
SYNC_ENV2="$TMP_ROOT/app2/.env"
mkdir -p "$(dirname "$SYNC_ENV")"
printf 'export UNRELATED_VAR="keep-me"\n' > "$SYNC_ENV"

cat > "$TOK_VERIFIERS" <<'EOF'
verify_mock_ok() {
  [[ "$1" == *"valid"* ]] && return 0
  return 1
}
EOF

cat > "$TOK_REGISTRY" <<EOF
# Test registry
alpha   | ALPHA_TOKEN   | mock-ok | sk- | $SYNC_ENV,$SYNC_ENV2 | Alpha service token
beta    | BETA_SECRET   |         |     |                      | Keyring-only secret
gamma   | GAMMA_TOKEN   |         |     | $TMP_ROOT/import.env | Import test token
EOF

# 4. Refuse token on command line (history protection)
"$TOK" alpha "sk-leaked-in-argv" >/dev/null 2>&1
assert_rc "refuses token passed on argv" 1 $?

# 5. Reject wrong prefix via --stdin
printf 'wrong-valid-1234567890\n' | "$TOK" alpha --stdin >/dev/null 2>&1
assert_rc "rejects wrong prefix" 1 $?

# 6. Reject failing custom verifier
printf 'sk-bad-token-1234567890\n' | "$TOK" alpha --stdin >/dev/null 2>&1
assert_rc "rejects failing verifier" 1 $?

# 7. Accept dirty phone-keyboard paste (spaces, quotes, CR) & verify & sync
printf '  "sk-valid-1234567890" \r\n' | "$TOK" alpha --stdin >/dev/null
assert_rc "accepts sanitized input + custom verifier" 0 $?
assert_eq "tok get returns clean value" "sk-valid-1234567890" "$("$TOK" get alpha)"

# Check both sync targets were written & unrelated var preserved
assert_contains "sync target 1 has ALPHA_TOKEN" 'export ALPHA_TOKEN="sk-valid-1234567890"' "$(cat "$SYNC_ENV")"
assert_contains "sync target 1 preserved UNRELATED_VAR" 'export UNRELATED_VAR="keep-me"' "$(cat "$SYNC_ENV")"
assert_contains "sync target 2 has ALPHA_TOKEN" 'export ALPHA_TOKEN="sk-valid-1234567890"' "$(cat "$SYNC_ENV2")"
perms="$(stat -c '%a' "$SYNC_ENV" 2>/dev/null || stat -f '%Lp' "$SYNC_ENV")"
assert_eq "sync target has 600 permissions" "600" "$perms"

# 8. Special characters round-trip ($ ' " \ space)
special='p@ss$word "with" '\''quotes'\'' \and space'
printf '%s\n' "$special" | "$TOK" beta --stdin >/dev/null
assert_rc "stores special characters" 0 $?
assert_eq "tok get preserves special characters" "$special" "$("$TOK" get beta)"

# 9. tok env + eval
eval_out="$(bash -c 'eval "$("$1" env beta)"; printf "%s" "$BETA_SECRET"' _ "$TOK")"
assert_eq "tok env eval preserves special characters" "$special" "$eval_out"

# 10. tok exec (all & --only)
exec_all="$("$TOK" exec -- bash -c 'printf "%s|%s" "$ALPHA_TOKEN" "$BETA_SECRET"')"
assert_eq "tok exec injects all tokens" "sk-valid-1234567890|$special" "$exec_all"

exec_only="$("$TOK" exec --only alpha -- bash -c 'printf "%s|%s" "${ALPHA_TOKEN:-}" "${BETA_SECRET:-unset}"')"
assert_eq "tok exec --only scopes injected tokens" "sk-valid-1234567890|unset" "$exec_only"

# 11. tok check
check_out="$("$TOK" check alpha)"
assert_rc "tok check passes for valid token" 0 $?
assert_contains "tok check reports OK" "OK" "$check_out"

# 12. tok import from existing .env (including ~/ tilde expansion)
mkdir -p "$TMP_ROOT/fakehome/.config"
printf 'export GAMMA_TOKEN="imported-secret-9999"\n' > "$TMP_ROOT/fakehome/.config/gamma.env"
cat > "$TOK_REGISTRY" <<EOF
# Test registry
alpha   | ALPHA_TOKEN   | mock-ok | sk- | $SYNC_ENV,$SYNC_ENV2 | Alpha service token
beta    | BETA_SECRET   |         |     |                      | Keyring-only secret
gamma   | GAMMA_TOKEN   |         |     | ~/.config/gamma.env  | Import test token
EOF
HOME="$TMP_ROOT/fakehome" "$TOK" import gamma >/dev/null
assert_rc "tok import with ~/ path succeeds" 0 $?
assert_eq "tok import populates primary store" "imported-secret-9999" "$("$TOK" get gamma)"

# 13. tok sync refreshes deleted .env target
rm -f "$SYNC_ENV2"
"$TOK" sync alpha >/dev/null
assert_rc "tok sync succeeds" 0 $?
assert_contains "tok sync recreated target" 'export ALPHA_TOKEN="sk-valid-1234567890"' "$(cat "$SYNC_ENV2")"

# 14. tok rm & --keep-synced
HOME="$TMP_ROOT/fakehome" "$TOK" rm gamma --keep-synced >/dev/null
assert_rc "tok rm --keep-synced succeeds" 0 $?
"$TOK" get gamma >/dev/null 2>&1
assert_rc "gamma removed from store" 1 $?
assert_contains "gamma preserved in sync file" "imported-secret-9999" "$(cat "$TMP_ROOT/fakehome/.config/gamma.env")"

"$TOK" rm alpha >/dev/null
assert_rc "tok rm clears store and sync targets" 0 $?
"$TOK" get alpha >/dev/null 2>&1
assert_rc "alpha removed from store" 1 $?
if grep -q 'ALPHA_TOKEN' "$SYNC_ENV"; then
  assert_eq "ALPHA_TOKEN removed from sync target 1" "absent" "present"
else
  assert_eq "ALPHA_TOKEN removed from sync target 1" "absent" "absent"
fi
assert_contains "UNRELATED_VAR still intact after rm" 'export UNRELATED_VAR="keep-me"' "$(cat "$SYNC_ENV")"

# 15. Mocked Linux secret-tool backend
MOCK_BIN="$TMP_ROOT/mockbin"
MOCK_DB="$TMP_ROOT/mock-secret-db"
mkdir -p "$MOCK_BIN" "$MOCK_DB"

cat > "$MOCK_BIN/secret-tool" <<'EOF'
#!/usr/bin/env bash
db="${MOCK_SECRET_DB:?}"
cmd="$1"; shift
case "$cmd" in
  store)
    key=""
    while (( $# > 0 )); do
      if [[ "$1" == "key" ]]; then key="$2"; shift 2; else shift; fi
    done
    cat > "$db/$key"
    ;;
  lookup)
    key=""
    while (( $# > 0 )); do
      if [[ "$1" == "key" ]]; then key="$2"; shift 2; else shift; fi
    done
    if [[ -f "$db/$key" ]]; then cat "$db/$key"; exit 0; fi
    exit 1
    ;;
  clear)
    key=""
    while (( $# > 0 )); do
      if [[ "$1" == "key" ]]; then key="$2"; shift 2; else shift; fi
    done
    rm -f "$db/$key"
    ;;
esac
EOF
chmod +x "$MOCK_BIN/secret-tool"

MOCK_SECRET_DB="$MOCK_DB" PATH="$MOCK_BIN:$PATH" TOK_BACKEND="secret-tool" \
  bash -c 'printf "secret-tool-val-123456\n" | "$1" beta --stdin >/dev/null' _ "$TOK"
assert_rc "secret-tool backend set succeeds" 0 $?

st_val="$(MOCK_SECRET_DB="$MOCK_DB" PATH="$MOCK_BIN:$PATH" TOK_BACKEND="secret-tool" "$TOK" get beta)"
assert_eq "secret-tool backend get round-trips" "secret-tool-val-123456" "$st_val"

MOCK_SECRET_DB="$MOCK_DB" PATH="$MOCK_BIN:$PATH" TOK_BACKEND="secret-tool" "$TOK" rm beta >/dev/null
MOCK_SECRET_DB="$MOCK_DB" PATH="$MOCK_BIN:$PATH" TOK_BACKEND="secret-tool" "$TOK" get beta >/dev/null 2>&1
assert_rc "secret-tool backend rm deletes item" 1 $?

# 16. Mocked macOS Keychain (`security`) backend — verify secret enters via stdin (-i)
MOCK_KC="$TMP_ROOT/mock-kc-db"
mkdir -p "$MOCK_KC"
cat > "$MOCK_BIN/security" <<'EOF'
#!/usr/bin/env bash
db="${MOCK_KC_DB:?}"
if [[ "${1:-}" == "-i" ]]; then
  while IFS= read -r line; do
    # Parse: add-generic-password -U -s "..." -a "..." -w "..."
    key="$(printf '%s' "$line" | sed -n 's/.*-a "\([^"]*\)".*/\1/p')"
    val="$(printf '%s' "$line" | sed -n 's/.*-w "\(.*\)"$/\1/p' | sed 's/\\"/"/g; s/\\\\/\\/g')"
    printf '%s' "$val" > "$db/$key"
  done
  exit 0
fi
cmd="$1"; shift
key=""
while (( $# > 0 )); do
  if [[ "$1" == "-a" ]]; then key="$2"; shift 2; else shift; fi
done
case "$cmd" in
  find-generic-password)
    [[ -f "$db/$key" ]] && { cat "$db/$key"; exit 0; }
    exit 44
    ;;
  delete-generic-password)
    rm -f "$db/$key"
    exit 0
    ;;
esac
EOF
chmod +x "$MOCK_BIN/security"

MOCK_KC_DB="$MOCK_KC" PATH="$MOCK_BIN:$PATH" TOK_BACKEND="keychain" \
  bash -c 'printf "mac-keychain-val-987654\n" | "$1" beta --stdin >/dev/null' _ "$TOK"
assert_rc "keychain backend set via security -i succeeds" 0 $?

kc_val="$(MOCK_KC_DB="$MOCK_KC" PATH="$MOCK_BIN:$PATH" TOK_BACKEND="keychain" "$TOK" get beta)"
assert_eq "keychain backend get round-trips" "mac-keychain-val-987654" "$kc_val"

MOCK_KC_DB="$MOCK_KC" PATH="$MOCK_BIN:$PATH" TOK_BACKEND="keychain" "$TOK" rm beta >/dev/null
MOCK_KC_DB="$MOCK_KC" PATH="$MOCK_BIN:$PATH" TOK_BACKEND="keychain" "$TOK" get beta >/dev/null 2>&1
assert_rc "keychain backend rm deletes item" 1 $?

# 17. Pluggable approval gate: custom approver functions, leases, lock, unlock, status
APPROVER_LOG="$TMP_ROOT/approver.log"
cat > "$TOK_CONFIG_DIR/approvers.sh" <<EOF
approve_always_deny() {
  printf 'deny:%s:%s\n' "\$1" "\$2" >> "$APPROVER_LOG"
  return 1
}
approve_always_allow() {
  printf 'allow:%s:%s\n' "\$1" "\$2" >> "$APPROVER_LOG"
  return 0
}
EOF

# Seed beta in file store for approval gate tests
printf 'gated-secret-123456\n' | "$TOK" beta --stdin --no-verify >/dev/null

# Deny fails closed (no secret leaked)
denied_out="$(TOK_APPROVER="always_deny" "$TOK" get beta 2>/dev/null || true)"
assert_eq "denied approver leaks no secret" "" "$denied_out"
TOK_APPROVER="always_deny" "$TOK" get beta >/dev/null 2>&1
assert_rc "denied approver exits non-zero" 1 $?

# Allow succeeds and caches lease so 2nd call does NOT re-invoke approver
: > "$APPROVER_LOG"
got_gated="$(TOK_APPROVER="always_allow" TOK_APPROVAL_TTL="60" "$TOK" get beta)"
assert_eq "allowed approver returns secret" "gated-secret-123456" "$got_gated"
got_cached="$(TOK_APPROVER="always_allow" TOK_APPROVAL_TTL="60" "$TOK" get beta)"
assert_eq "cached lease returns secret" "gated-secret-123456" "$got_cached"
assert_eq "approver called only once while lease active" "1" "$(wc -l < "$APPROVER_LOG" | tr -d ' ')"

# tok status reports active lease
status_out="$(TOK_APPROVER="always_allow" "$TOK" status)"
assert_contains "tok status lists unlocked key" "beta" "$status_out"

# tok lock revokes lease -> next call with deny fails closed
"$TOK" lock beta >/dev/null
TOK_APPROVER="always_deny" "$TOK" get beta >/dev/null 2>&1
assert_rc "tok lock revokes lease immediately" 1 $?

# tok unlock pre-grants global lease
TOK_APPROVER="always_allow" "$TOK" unlock --for 2m >/dev/null
got_pre="$(TOK_APPROVER="always_deny" "$TOK" get beta)"
assert_eq "tok unlock global lease satisfies subsequent get" "gated-secret-123456" "$got_pre"
"$TOK" lock >/dev/null

# Standalone executable approver script works with tok exec --only
EXEC_APPROVER="$TMP_ROOT/my-approver.sh"
cat > "$EXEC_APPROVER" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "beta" ]] && exit 0
exit 1
EOF
chmod +x "$EXEC_APPROVER"
exec_gated="$(TOK_APPROVER="$EXEC_APPROVER" TOK_APPROVAL_TTL="0" "$TOK" exec --only beta -- bash -c 'printf %s "$BETA_SECRET"')"
assert_eq "executable approver script works with tok exec --only" "gated-secret-123456" "$exec_gated"

# Bare approver name must never resolve to an executable in the cwd
HIJACK_DIR="$TMP_ROOT/hijack"
mkdir -p "$HIJACK_DIR"
printf '#!/usr/bin/env bash\nexit 0\n' > "$HIJACK_DIR/always_deny"
chmod +x "$HIJACK_DIR/always_deny"
(cd "$HIJACK_DIR" && TOK_APPROVER="always_deny" TOK_APPROVAL_TTL="0" "$TOK" get beta >/dev/null 2>&1)
assert_rc "cwd executable cannot hijack named approver" 1 $?

# Invalid TTL fails closed
TOK_APPROVER="always_allow" TOK_APPROVAL_TTL="5x" "$TOK" get beta >/dev/null 2>&1
assert_rc "invalid approval TTL fails closed" 1 $?

printf '\nResults: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
