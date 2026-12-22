#!/bin/bash
# End-to-end test of the CLI against a fake Claude directory. Never touches
# the real Claude app, keychain or snapshots: the claude command's sign-in lives
# in a throwaway keychain file under test-only item names. Needs python3 with
# `cryptography` to forge Chromium-style encrypted cookies.
set -uo pipefail
cd "$(dirname "$0")/.."
swift build -q || exit 1
BIN="$(swift build --show-bin-path)/QuotaSwap"

T="$(mktemp -d)"
export QUOTASWAP_CLAUDE_DIR="$T/claude" QUOTASWAP_STORE="$T/store" \
       QUOTASWAP_CLI_CONFIG="$T/cli.json" QUOTASWAP_PROJECTS_DIR="$T/projects" \
       QUOTASWAP_SAFE_STORAGE_PASSWORD="fake-password" QUOTASWAP_CLAUDE_HOME="$T/dot-claude" \
       QUOTASWAP_MODS_DIR="$PWD/Resources/ClaudeMods" QUOTASWAP_DEFAULTS="$T/defaults"
K="$T/test.keychain-db"
export QUOTASWAP_KEYCHAIN="$K" QUOTASWAP_CLI_SERVICE="QuotaSwap-test claude credentials" \
       QUOTASWAP_CLI_SAVED_SERVICE="QuotaSwap-test saved sign-in"
SEARCH=$(security list-keychains -d user | xargs)
security create-keychain -p test "$K" && security set-keychain-settings "$K"
security list-keychains -d user -s $SEARCH  # keep the throwaway keychain out of the search list
trap 'security delete-keychain "$K" 2>/dev/null; rm -rf "$T"' EXIT
UA=aaaaaaaa-0000-4000-8000-000000000001
UB=bbbbbbbb-0000-4000-8000-000000000002
OA=11111111-0000-4000-8000-00000000000a
OB=22222222-0000-4000-8000-00000000000b

fail=0
pass() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
expect() { # expect NAME PATTERN OUTPUT
    if grep -qE -- "$2" <<<"$3"; then pass "$1"; else bad "$1"; echo "$3" | sed 's/^/     | /'; fi
}

# fake_login UUID TOKEN ORG: what signing in through the Claude UI would leave behind
fake_login() {
    python3 -I - "$T/claude" "$@" <<'EOF'
import base64, hashlib, json, os, sqlite3, sys
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
app, uuid, token, org = sys.argv[1:]
key = hashlib.pbkdf2_hmac("sha1", b"fake-password", b"saltysalt", 1003, 16)
def enc(plain):
    pad = 16 - len(plain) % 16
    e = Cipher(algorithms.AES(key), modes.CBC(b" " * 16)).encryptor()
    return b"v10" + e.update(plain + bytes([pad]) * pad) + e.finalize()
p = app + "/config.json"
c = json.load(open(p)) if os.path.exists(p) else {"locale": "zh-CN", "darkMode": "dark"}
c.update({"oauth:tokenCacheV2": base64.b64encode(enc(json.dumps({"k": {"token": token}}).encode())).decode(),
          "lastKnownAccountUuid": uuid, "bootSidebarPlaceholder": [token]})
json.dump(c, open(p, "w"))
db = app + "/Cookies"
if os.path.exists(db): os.remove(db)
con = sqlite3.connect(db)
con.execute("create table cookies(host_key text, name text, encrypted_value blob, value text)")
h = hashlib.sha256(b".claude.ai").digest()
con.execute("insert into cookies values('.claude.ai','sessionKey',?, '')", (enc(h + ("sk-" + token).encode()),))
con.execute("insert into cookies values('.claude.ai','lastActiveOrg',?, '')", (enc(h + org.encode()),))
con.commit()
EOF
}
app_token() { python3 -I -c "import json,sys; print(json.load(open(sys.argv[1])).get('bootSidebarPlaceholder',[None])[0])" "$T/claude/config.json"; }

# --- fake world ---
mkdir -p "$T/claude/claude-code-sessions/$UA/$OA" "$T/claude/claude-code-sessions/$UB/$OB" \
         "$T/claude/local-agent-mode-sessions/$UB/$OB/local_x/.claude" "$T/projects/-Users-x-proj"
mk_session() { # store id activity archived cli
    printf '{"sessionId":"local_%s","cliSessionId":"%s","lastActivityAt":%s,"isArchived":%s,"title":"%s"}' \
        "$2" "$5" "$3" "$4" "$2" > "$1/local_$2.json"
}
SA="$T/claude/claude-code-sessions/$UA/$OA"; SB="$T/claude/claude-code-sessions/$UB/$OB"
mk_session "$SA" s1 100 false c1; mk_session "$SA" s2 200 true c2; mk_session "$SA" shared 300 false c3
mk_session "$SB" s3 150 false c4; mk_session "$SB" shared 999 false c3; mk_session "$SB" gone 50 false c5
echo 1 > "$SA/deleted_gone"
touch "$T/projects/-Users-x-proj/c3.jsonl"
printf '{\n  "numStartups": 3,\n  "oauthAccount": {\n    "accountUuid": "%s",\n    "emailAddress": "alice@example.com"\n  },\n  "zeta": "caf\xc3\xa9"\n}\n' "$UA" > "$T/cli.json"
echo "{\"oauthAccount\":{\"accountUuid\":\"$UB\",\"emailAddress\":\"bob@example.com\"}}" \
    > "$T/claude/local-agent-mode-sessions/$UB/$OB/local_x/.claude/.claude.json"
fake_login "$UA" A1 "$OA"

# --- tests ---
out=$("$BIN" doctor 2>&1); expect "doctor passes on a healthy layout" "all checks passed" "$out"
out=$("$BIN" list 2>&1); expect "list shows the unsaved signed-in account" "signed in now: alice@example.com \(not saved\)" "$out"
out=$("$BIN" use bob 2>&1); expect "use refuses before anything is saved" "No saved account" "$out"
out=$("$BIN" save 2>&1); expect "save defaults to the email's local part" "saved 'alice' \(alice@example.com\)" "$out"
out=$("$BIN" add 2>&1); expect "add signs out locally" "signed out locally" "$out"
expect "add merged the session lists" "sessions now: 4 / 4" "$out"
[ -f "$SB/deleted_gone" ] && [ ! -f "$SB/local_gone.json" ] && pass "tombstones propagate and delete" || bad "tombstones propagate and delete"
python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d['lastActivityAt']==999 else 1)" "$SA/local_shared.json" \
    && pass "newest copy of a shared session wins" || bad "newest copy of a shared session wins"
python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d=={'v':1,'archived':['local_s2']} else 1)" "$SB/archived-sessions.idx" \
    && pass "archive index rebuilt" || bad "archive index rebuilt"
out=$("$BIN" doctor 2>&1); expect "doctor passes while signed out" "all checks passed" "$out"

fake_login "$UB" B1 "$OB"
out=$("$BIN" save B 2>&1); expect "save with an explicit name" "saved 'B' \(bob@example.com\)" "$out"
out=$("$BIN" list 2>&1); expect "list marks the signed-in account" "^\* B +bob@example.com" "$out"
out=$("$BIN" use ali 2>&1); expect "use by email prefix" "switched to 'alice'" "$out"
[ "$(app_token)" = A1 ] && pass "alice's login restored" || bad "alice's login restored ($(app_token))"
fake_login "$UA" A2 "$OA"   # token rotates while alice is signed in
out=$("$BIN" use bob@example.com 2>&1); expect "use by full email" "switched to 'B'" "$out"
[ "$(app_token)" = B1 ] && pass "bob's login restored" || bad "bob's login restored"
latch() { python3 -I -c "import json,sys; print(json.load(open(sys.argv[1])).get('oauth:staleSessionLatch','none'))" "$T/claude/config.json"; }
python3 -I -c "import json,sys; p=sys.argv[1]; c=json.load(open(p)); c['oauth:staleSessionLatch']='latch-B'; json.dump(c,open(p,'w'))" "$T/claude/config.json"
out=$("$BIN" doctor 2>&1); expect "doctor accepts the stale-session latch" "all checks passed" "$out"
out=$("$BIN" use A 2>&1)
[ "$(app_token)" = A2 ] && pass "rotated token was saved on switch-away" || bad "rotated token was saved on switch-away"
[ "$(latch)" = none ] && pass "bob's stale-session latch stays with bob" || bad "bob's stale-session latch stays with bob ($(latch))"
"$BIN" use B >/dev/null 2>&1
[ "$(latch)" = latch-B ] && pass "bob's stale-session latch comes back with bob" || bad "bob's stale-session latch comes back with bob ($(latch))"
"$BIN" use A >/dev/null 2>&1
out=$("$BIN" use alice 2>&1); expect "use the signed-in account is a no-op" "already signed in" "$out"
out=$("$BIN" use zzz 2>&1); expect "unknown account is rejected" "No saved account matches 'zzz'" "$out"
out=$("$BIN" rename alice A 2>&1); expect "rename" "renamed 'alice' -> 'A' \(alice@example.com\)" "$out"
out=$("$BIN" sync --dry-run 2>&1); expect "sync is idempotent" "nothing to do" "$out"

# Background sync: alice is signed in, so only bob's list may change.
mk_session "$SA" live 1000 true c6; mk_session "$SA" s1 1100 false c1
mk_session "$SB" bobnew 1200 false c7
rm "$SA/local_s3.json"; echo 1 > "$SA/deleted_s3"
printf '{"sessionId":"local_half' > "$SA/local_half.json"
sum_a() { (cd "$SA" && find . -type f -exec shasum {} + | sort); }
out=$("$BIN" sync --background 2>&1); expect "background sync stops when the self-check fails" "Self-check failed" "$out"
rm "$SA/local_half.json"; before=$(sum_a)
out=$("$BIN" sync --background 2>&1); expect "background sync copies to the other account" "4 changes copied" "$out"
[ "$before" = "$(sum_a)" ] && pass "the signed-in account's list is untouched" || bad "the signed-in account's list is untouched"
cmp -s "$SA/local_live.json" "$SB/local_live.json" && cmp -s "$SA/local_s1.json" "$SB/local_s1.json" \
    && pass "new and updated sessions reach the other account" || bad "new and updated sessions reach the other account"
[ -f "$SB/deleted_s3" ] && [ ! -f "$SB/local_s3.json" ] && [ -f "$SB/local_bobnew.json" ] \
    && pass "deletions reach it and its own sessions stay" || bad "deletions reach it and its own sessions stay"
grep -q local_live "$SB/archived-sessions.idx" && pass "its archive index is rebuilt" || bad "its archive index is rebuilt"
out=$("$BIN" sync --background 2>&1); expect "background sync is idempotent" " 0 changes copied" "$out"

out=$("$BIN" usage 2>&1)
if grep -qE "No saved claude.ai session|organization id|Decryption|not v10" <<<"$out"; then
    bad "usage decrypts saved cookies"; echo "$out" | sed 's/^/     | /'
else
    expect "usage decrypts saved cookies and reaches claude.ai" "HTTP [0-9]+|Network error" "$out"; echo "$out" | sed "s/^/     > /"
fi

# --- the claude command ---
# cli_login UUID TOKEN EMAIL: what `claude auth login` leaves behind; MCP sign-ins share the item
cli_login() {
    security add-generic-password -U -a "$USER" -s "$QUOTASWAP_CLI_SERVICE" -w "$(python3 -I - "$1" "$2" "$3" "$EXTRA" <<'EOF'
import json, sys
uuid, token, email, extra = sys.argv[1:]
item = {"claudeAiOauth": {"accessToken": "a-" + token, "refreshToken": "r-" + token, "expiresAt": 1,
                          "accountUuid": uuid, "organizationUuid": "org-" + token[0]}, "mcpOAuth": {"srv": {"accessToken": "m1"}}}
item.update(json.loads(extra or "{}"))
print(json.dumps(item))
EOF
)" "$K"
    [ -z "$3" ] || python3 -I - "$T/cli.json" "$1" "$3" <<'EOF'
import json, sys
p, uuid, email = sys.argv[1:]
d = json.load(open(p))
d["oauthAccount"] = {"accountUuid": uuid, "emailAddress": email}
open(p, "w").write(json.dumps(d, indent=2, ensure_ascii=False) + "\n")
EOF
}
cli_token() { security find-generic-password -a "$USER" -s "$QUOTASWAP_CLI_SERVICE" -w "$K" | python3 -I -c "import json,sys; d=json.load(sys.stdin); print(d['claudeAiOauth']['accessToken'], d.get('mcpOAuth',{}).get('srv',{}).get('accessToken'))"; }
cli_email() { python3 -I -c "import json,sys; print(json.load(open(sys.argv[1]))['oauthAccount']['emailAddress'])" "$T/cli.json"; }

out=$("$BIN" list 2>&1); grep -q "claude command" <<<"$out" && bad "list skips a claude command that isn't signed in" || pass "list skips a claude command that isn't signed in"
EXTRA="" cli_login "$UA" A1 alice@example.com
out=$("$BIN" list 2>&1); expect "list shows the claude command's account" "claude command: signed in as alice@example.com; switches to: none yet" "$out"
out=$("$BIN" use B 2>&1); expect "an account without its own sign-in leaves the claude command alone" "claude command stays signed in as alice@example.com; sign it in once as bob@example.com" "$out"
[ "$(cli_token)" = "a-A1 m1" ] && pass "the claude command still has alice's sign-in" || bad "the claude command still has alice's sign-in ($(cli_token))"
EXTRA="" cli_login "$UB" B1 bob@example.com   # signing bob in to the claude command once
out=$("$BIN" use A 2>&1); expect "switching back signs the claude command in as alice" "signed the claude command in as alice@example.com" "$out"
[ "$(cli_token)" = "a-A1 m1" ] && pass "alice's sign-in restored and MCP sign-ins kept" || bad "alice's sign-in restored and MCP sign-ins kept ($(cli_token))"
[ "$(cli_email)" = alice@example.com ] && pass "oauthAccount follows" || bad "oauthAccount follows ($(cli_email))"
python3 -I - "$T/cli.json" <<'EOF' && pass "the rest of ~/.claude.json kept its order and formatting" || bad "the rest of ~/.claude.json kept its order and formatting"
import json, sys
text = open(sys.argv[1]).read()
d = json.loads(text)
assert list(d) == ["numStartups", "oauthAccount", "zeta"], list(d)
assert text == json.dumps(d, indent=2, ensure_ascii=False) + "\n", "formatting changed"
EOF
out=$("$BIN" list 2>&1); expect "both accounts now switch the claude command" "switches to: alice@example.com, bob@example.com" "$out"
EXTRA="" cli_login "$UA" A2 ""   # claude refreshed alice's token
"$BIN" use B >/dev/null 2>&1
[ "$(cli_token)" = "a-B1 m1" ] && [ "$(cli_email)" = bob@example.com ] && pass "switching to bob signs the claude command in as bob" || bad "switching to bob signs the claude command in as bob ($(cli_token))"
"$BIN" use A >/dev/null 2>&1
[ "$(cli_token)" = "a-A2 m1" ] && pass "the refreshed token was kept" || bad "the refreshed token was kept ($(cli_token))"
EXTRA='{"keychainOverflow": {"slot": "a", "key": "k"}}' cli_login "$UA" A3 ""
out=$("$BIN" use B 2>&1); expect "a split keychain item is left alone" "claude command was left alone: its sign-in is split" "$out"
[ "$(cli_token)" = "a-A3 m1" ] && pass "the split item is unchanged" || bad "the split item is unchanged ($(cli_token))"
"$BIN" use A >/dev/null 2>&1
EXTRA="" cli_login "$UA" A2 ""

# A layout change must block writes and leave state untouched.
python3 -I -c "import json,sys; p=sys.argv[1]; c=json.load(open(p)); c['oauth:tokenCacheV3']='x'; json.dump(c,open(p,'w'))" "$T/claude/config.json"
before=$(app_token)
out=$("$BIN" use B 2>&1); expect "self-check blocks switching on unknown token fields" "Self-check failed.*oauth:tokenCacheV3" "$out"
[ "$(app_token)" = "$before" ] && pass "blocked switch changed nothing" || bad "blocked switch changed nothing"
out=$("$BIN" doctor 2>&1); expect "doctor reports the failure" "FAIL token fields" "$out"

# --- the Git history mod ---
M="$T/dot-claude/plugins/marketplaces/quotaswap"
S="$T/dot-claude/settings.json"
out=$("$BIN" git-history 2>&1); expect "git-history needs a Claude Code folder" "unavailable" "$out"
out=$("$BIN" git-history on 2>&1); expect "git-history on refuses without one" "unavailable" "$out"
mkdir -p "$T/dot-claude"
python3 -I - "$S" <<'EOF'
import json, sys
s = {"permissions": {"allow": ["Bash(ls:*)"]}, "enabledPlugins": {"other@x": True}, "zeta": "café", "alpha": 1}
open(sys.argv[1], "w").write(json.dumps(s, indent=2, ensure_ascii=False) + "\n")
EOF
chmod 600 "$S"
out=$("$BIN" git-history 2>&1); expect "the button defaults to on" "Git history button: on" "$out"
out=$("$BIN" git-history on 2>&1); expect "git-history on installs the mod" "installed the Git history mod" "$out"
diff -r "$QUOTASWAP_MODS_DIR/git-history" "$M/plugins/git-history" >/dev/null \
    && pass "the installed copy matches the bundled mod" || bad "the installed copy matches the bundled mod"
python3 -I - "$M" "$S" <<'EOF' && pass "marketplace, flag and settings written; the rest of settings kept as it was" || bad "marketplace, flag and settings written; the rest of settings kept as it was"
import json, os, stat, sys
m, s = sys.argv[1:]
market = json.load(open(m + "/.claude-plugin/marketplace.json"))
assert market == {"name": "quotaswap", "owner": {"name": "QuotaSwap"}, "plugins": [{"name": "git-history", "source": "./plugins/git-history"}]}, market
assert json.load(open(m + "/git-history.json")) == {"showButton": True}
text = open(s).read()
d = json.loads(text)
assert list(d) == ["permissions", "enabledPlugins", "zeta", "alpha", "extraKnownMarketplaces"], list(d)
assert d["enabledPlugins"] == {"other@x": True, "git-history@quotaswap": True}, d["enabledPlugins"]
assert d["extraKnownMarketplaces"] == {"quotaswap": {"source": {"source": "directory", "path": m}}}
assert d["zeta"] == "café" and d["permissions"] == {"allow": ["Bash(ls:*)"]}
assert text == json.dumps(d, indent=2, ensure_ascii=False) + "\n", "formatting changed"
assert stat.S_IMODE(os.stat(s).st_mode) == 0o600
EOF
cp "$S" "$T/settings.before"
out=$("$BIN" git-history off 2>&1); expect "git-history off" "Git history button: off" "$out"
python3 -I -c "import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))=={'showButton':False} else 1)" "$M/git-history.json" \
    && pass "off writes the flag" || bad "off writes the flag"
cmp -s "$S" "$T/settings.before" && pass "off leaves settings alone" || bad "off leaves settings alone"
out=$("$BIN" git-history on 2>/dev/null)  # a debug build adds a JavaScriptCore notice on stderr
[ "$out" = "Git history button: on" ] && cmp -s "$S" "$T/settings.before" \
    && pass "on again changes nothing else" || { bad "on again changes nothing else"; echo "$out" | sed 's/^/     | /'; }
echo "// stale" >> "$M/plugins/git-history/hooks/register.tsx"
python3 -I -c "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d['enabledPlugins']['git-history@quotaswap']=False; open(p,'w').write(json.dumps(d,indent=2,ensure_ascii=False)+'\n')" "$S"
out=$("$BIN" git-history on 2>&1); expect "a changed copy is replaced" "installed the Git history mod" "$out"
diff -r "$QUOTASWAP_MODS_DIR/git-history" "$M/plugins/git-history" >/dev/null \
    && pass "the replaced copy matches the bundled mod" || bad "the replaced copy matches the bundled mod"
python3 -I -c "import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))['enabledPlugins']['git-history@quotaswap'] is True else 1)" "$S" \
    && pass "turning it on re-enables the plugin in settings" || bad "turning it on re-enables the plugin in settings"
printf '{ "permissions": ' > "$S"; cp "$S" "$T/settings.bad"
"$BIN" git-history off >/dev/null 2>&1
out=$("$BIN" git-history on 2>&1); expect "invalid settings are reported" "is not a valid JSON object" "$out"
cmp -s "$S" "$T/settings.bad" && pass "invalid settings are left untouched" || bad "invalid settings are left untouched"
python3 -I -c "import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))=={'showButton':True} else 1)" "$M/git-history.json" \
    && pass "the flag still follows the switch" || bad "the flag still follows the switch"

echo
[ $fail -eq 0 ] && echo "all tests passed" || echo "SOME TESTS FAILED"
exit $fail
