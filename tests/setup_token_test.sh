#!/bin/bash
# claude setup-token のトークンを登録したコマンドの試験（issue #95）。
# HOME を一時ディレクトリに替え、PATH の先頭に偽の claude と偽の security を置く。偽の security は Keychain の代わりに
# $tmp/kc/<service>/<account> のファイルを読み書きし、呼ばれた引数を全部残す。/login の資格情報は CAM_TEST_KEYCHAIN、
# 使用率の API は CAM_TEST_API で差し替える。本物の claude・Keychain・API・起動用コマンドには触らない。
# 走らせる前に、HOME が一時ディレクトリで、claude と security が偽物を指し、PATH に本物の ~/.cam/bin が無いことを確かめ、
# 違えば中断する。トークンはどれも形だけ本物に似せた偽の値。
# 使い方: tests/setup_token_test.sh   （失敗があれば終了コード 1、中断は 2）
set -u
CAM="$(cd "$(dirname "$0")/.." && pwd)/cam"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
real_home="$HOME"
unset CLAUDE_CONFIG_DIR CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR CLAUDE_CODE_OAUTH_REFRESH_TOKEN \
    CAM_STATUSLINE_DIRS CAM_STATUSLINE_DIR CAM_TEST_NOW CAM_TEST_USAGE ANTHROPIC_MODEL
export HOME="$tmp/home"
export CAM_TEST_KEYCHAIN="$tmp/logins"
export CAM_TEST_API="$tmp/api"
export CAM_TEST_API_LOG="$tmp/api-log"
export CAM_TEST_PS="$tmp/ps"
FAKE="$tmp/fakebin"
CALLS="$tmp/calls"
KC="$tmp/kc"
SECLOG="$tmp/security.log"
mkdir -p "$FAKE"
NOW=$(date +%s)
DAY=86400
# 秘密の検出に引っかからないよう、形だけ似せた偽の値を実行時につなげて作る
PFX="sk-ant-""oat01"
TOKEN_A="$PFX-FAKEagentTOKEN_0123456789abcdefghijklmnopqrstuvwxyz-AB"
INHERITED="$PFX-FAKEinheritedTOKEN_0123456789abcdefghijklmnopqrstuv"
UUID_A="11111111-1111-4111-8111-111111111111"
UUID_C="22222222-2222-4222-8222-222222222222"

# 偽の claude。引数、作業フォルダとその中身の数、環境変数を $CALLS/<回数>/ に残す。
# -p /usage で呼ばれたら、$tmp/owner に書いたアカウントの UUID を sub に入れた policy-limits の署名ファイルを
# CLAUDE_CONFIG_DIR に置く（本体がトークンの持ち主の組織の制限を取ってきて控える動きの代わり）。$tmp/owner が空なら置かない。
cat >"$FAKE/claude" <<EOF
#!/bin/bash
# cam-test-fake-claude
n=\$(( \$(ls "$CALLS" 2>/dev/null | wc -l) + 1 ))
d="$CALLS/\$n"; mkdir -p "\$d"
printf '%s\n' "\$@" >"\$d/args"
pwd -P >"\$d/pwd"
ls -A | wc -l | tr -d ' ' >"\$d/entries"
env >"\$d/env"
if [[ "\$1 \$2" == "-p /usage" ]]; then
    owner=\$(cat "$tmp/owner" 2>/dev/null)
    if [[ -n "\$owner" && -n "\${CLAUDE_CONFIG_DIR:-}" ]]; then
        payload=\$(printf '{"v":1,"typ":"policy-limits","sub":"%s","aud":"org"}' "\$owner" | base64 | tr '+/' '-_' | tr -d '=\n')
        printf '{"jws":"eyJhbGciOiJFUzI1NiJ9.%s.c2ln"}\n' "\$payload" >"\$CLAUDE_CONFIG_DIR/policy-limits.json.signature.json"
    fi
    echo '{"type":"result","subtype":"success","num_turns":0,"total_cost_usd":0}'
fi
exit 0
EOF
chmod +x "$FAKE/claude"

# 偽の security。呼ばれた引数を1回1行で $SECLOG に残す。-i のときは標準入力の各行もコマンドとして読む（残すのは「-i」だけ）。
# add-generic-password -s <service> -a <account> ... -w <値>、find-generic-password -s -a -w、delete-generic-password -s -a を扱う。
cat >"$FAKE/security" <<EOF
#!/bin/bash
# cam-test-fake-security
printf '%s\n' "\$*" >>"$SECLOG"
run() {
    local cmd="\$1" s="" a="" w="" want_w=0; shift
    while [[ \$# -gt 0 ]]; do
        case "\$1" in
            -s) s="\$2"; shift 2 ;;
            -a) a="\$2"; shift 2 ;;
            -l) shift 2 ;;
            -w) if [[ \$# -ge 2 ]]; then w="\$2"; shift 2; else want_w=1; shift; fi ;;
            *) shift ;;
        esac
    done
    [[ -n "\$s" && -n "\$a" ]] || return 1
    local f="$KC/\$s/\$a"
    case "\$cmd" in
        add-generic-password) mkdir -p "$KC/\$s"; printf '%s' "\$w" >"\$f" ;;
        find-generic-password) [[ -f "\$f" ]] || { echo "security: SecKeychainSearchCopyNext: The specified item could not be found in the keychain." >&2; return 44; }; cat "\$f"; echo ;;
        delete-generic-password) [[ -f "\$f" ]] || return 44; rm -f "\$f"; echo "password has been deleted." ;;
    esac
}
if [[ "\${1:-}" == -i ]]; then
    rc=0
    while read -r line; do
        [[ -n "\$line" ]] || continue
        # shellcheck disable=SC2086
        run \$line || rc=\$?
    done
    exit \$rc
fi
run "\$@"
EOF
chmod +x "$FAKE/security"

# PATH から本物の ~/.cam/bin を外す。jq と git は今の場所のものを使う
jqdir=$(dirname "$(command -v jq)"); gitdir=$(dirname "$(command -v git)")
export PATH="$FAKE:$HOME/.cam/bin:$jqdir:$gitdir:/usr/bin:/bin:/usr/sbin:/sbin"

guard() {
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ "$HOME" != "$real_home" ]] || { echo "中断: HOME が本物"; exit 2; }
    [[ "$(command -v claude)" == "$FAKE/claude" ]] || { echo "中断: claude が偽物を指していない: $(command -v claude)"; exit 2; }
    grep -qx '# cam-test-fake-claude' "$(command -v claude)" || { echo "中断: 偽の claude の目印が無い"; exit 2; }
    [[ "$(command -v security)" == "$FAKE/security" ]] || { echo "中断: security が偽物を指していない: $(command -v security)"; exit 2; }
    grep -qx '# cam-test-fake-security' "$(command -v security)" || { echo "中断: 偽の security の目印が無い"; exit 2; }
    case ":$PATH:" in *":$real_home/.cam/bin:"*) echo "中断: PATH に本物の ~/.cam/bin が残っている"; exit 2 ;; esac
}
guard

B="$HOME/.cam/bin"
P="$HOME/.cam/profiles"
check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}
marker() {  # marker <名前> : 目印のファイルの「発行日 登録日 UUID」を issued・registered・owner に読む。無ければ空
    issued="" registered="" owner=""
    [[ -f "$HOME/.cam/setup-token/$1" ]] && read -r issued registered owner <"$HOME/.cam/setup-token/$1"
    return 0
}
calls() { ls "$CALLS" 2>/dev/null | wc -l | tr -d ' '; }
last_call() { echo "$CALLS/$(calls)"; }
envof() {  # envof <呼び出しのフォルダ> <変数名> : 値。無ければ <無い>
    local line
    line=$(grep -m1 "^$2=" "$1/env" 2>/dev/null) || { echo "<無い>"; return 0; }
    echo "${line#*=}"
}
login_key() {  # login_key <名前> <expiresAt の秒> : /login の資格情報の代わりのファイル
    printf '{"claudeAiOauth":{"accessToken":"at","refreshToken":"rt","expiresAt":%s,"refreshTokenExpiresAt":%s}}\n' \
        "$(( $2 * 1000 ))" "$(( (NOW + 30 * DAY) * 1000 ))" >"$CAM_TEST_KEYCHAIN/$1"
}
api_ok() {  # api_ok <名前> <5時間枠の%>
    printf '%s\n%s' "{\"five_hour\":{\"utilization\":$2,\"resets_at\":\"2030-01-01T00:00:00+00:00\"},\"seven_day\":{\"utilization\":10.0,\"resets_at\":\"2030-01-05T00:00:00+00:00\"}}" 200 >"$CAM_TEST_API/$1"
}
# setup: agent・ceo（プロファイル）と main（~/.claude のログイン）を作り直す
setup() {
    rm -rf "$HOME" "$CALLS" "$KC" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API" "$CAM_TEST_API_LOG" "$SECLOG" "$tmp/owner"
    mkdir -p "$B" "$HOME/.claude" "$CALLS" "$KC" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API" "$tmp/work"
    : >"$CAM_TEST_PS"; : >"$SECLOG"
    ln -s "$CAM" "$B/cam"
    echo '{}' >"$HOME/.claude.json"
    "$CAM" add agent --no-login >/dev/null 2>&1
    "$CAM" add ceo --no-login >/dev/null 2>&1
    "$CAM" add main --default >/dev/null 2>&1
    [[ -x "$B/agent" && -x "$B/ceo" && -x "$B/main" ]] || { echo "中断: 起動用コマンドを作れなかった"; exit 2; }
    jq --arg u "$UUID_A" '.oauthAccount = {accountUuid: $u, emailAddress: "agent@example.com"}' "$P/agent/.claude.json" >"$tmp/j" && mv "$tmp/j" "$P/agent/.claude.json"
    jq --arg u "$UUID_C" '.oauthAccount = {accountUuid: $u, emailAddress: "ceo@example.com"}' "$P/ceo/.claude.json" >"$tmp/j" && mv "$tmp/j" "$P/ceo/.claude.json"
    rm -rf "$CALLS"; mkdir -p "$CALLS"
    guard
}
register() {  # register <名前> <トークン> [cam token の引数...] : 標準入力でトークンを渡す。出力は $tmp/out、終了コードを返す
    local name="$1" tok="$2"; shift 2
    printf '%s\n' "$tok" | "$CAM" token "$name" "$@" >"$tmp/out" 2>&1
}
# 起動用コマンドの裏の同期（cam sync <名前> --trust --bg、issue #101）が終わるまで待つ。ロックを持つ cam がいなくなり、
# 裏の状態ファイル（~/.cam/sync-bg.state）が「running で pid のプロセスが生きている」でなくなるまで。30秒で打ち切る
wait_sync_bg() {
    local i p st sp
    for ((i = 0; i < 600; i++)); do
        p=$(cat "$HOME/.cam/.sync.lock/pid" 2>/dev/null)
        st=$(sed -n 's/^status=//p' "$HOME/.cam/sync-bg.state" 2>/dev/null)
        sp=$(sed -n 's/^pid=//p' "$HOME/.cam/sync-bg.state" 2>/dev/null)
        if ! { [[ -d "$HOME/.cam/.sync.lock" ]] && { [[ -z "$p" ]] || kill -0 "$p" 2>/dev/null; }; } \
            && ! { [[ "$st" == running ]] && kill -0 "$sp" 2>/dev/null; }; then
            return 0
        fi
        sleep 0.05
    done
    echo "裏の同期が30秒で終わらない" >&2
    return 1
}
launch() {  # launch <名前> [環境変数=値 ...] : 一時 HOME の起動用コマンドを、継いだ変数を付けて呼ぶ。終了コードを返す
    local name="$1" rc; shift
    (cd "$tmp/work" && env "$@" "$B/$name" --resume x) >"$tmp/out" 2>&1; rc=$?
    wait_sync_bg
    return $rc
}

# 1. 標準入力から登録する。Keychain の cam 専用の項目に書き、引数には載せない
setup
echo "$UUID_A" >"$tmp/owner"
register agent "$TOKEN_A"; rc=$?
check "1. 登録は終了コード 0 で、登録したと出す" "$rc $(grep -c "登録" "$tmp/out")" "0 1"
check "1. cam 専用の Keychain の項目に入る" "$(cat "$KC/cam-setup-token/agent" 2>/dev/null)" "$TOKEN_A"
check "1. Claude Code の資格情報の項目には書かない" "$(ls "$KC" | tr '\n' ' ')" "cam-setup-token "
check "1. security の引数にトークンが載らない" "$(grep -c 'sk-ant-' "$SECLOG")" 0
check "1. 目印のファイルができる" "$([[ -f "$HOME/.cam/setup-token/agent" ]] && echo yes)" yes
marker agent
check "1. 目印の発行日は今（--issued が無いとき）" "$(( issued >= NOW - 5 && issued <= NOW + 60 ))" 1
check "1. 目印にアカウントの UUID が入る" "$owner" "$UUID_A"
check "1. 目印にトークンは入らない" "$(grep -c 'sk-ant-' "$HOME/.cam/setup-token/agent")" 0
check "1. 目印は本人だけが読める" "$(stat -f %Lp "$HOME/.cam/setup-token/agent")" 600

# 2. 持ち主の確かめ。トークンを環境変数で渡し、空の一時フォルダと一時の設定ディレクトリで claude -p /usage を1回走らせる
c=$(last_call)
check "2. 確かめは claude -p /usage" "$(head -2 "$c/args" | tr '\n' ' ')" "-p /usage "
check "2. トークンは環境変数で渡す" "$(envof "$c" CLAUDE_CODE_OAUTH_TOKEN)" "$TOKEN_A"
check "2. claude の引数にトークンが載らない" "$(grep -c 'sk-ant-' "$c/args")" 0
check "2. 設定ディレクトリはプロファイルでない一時のもの" "$([[ "$(envof "$c" CLAUDE_CONFIG_DIR)" != "$P/agent" && "$(envof "$c" CLAUDE_CONFIG_DIR)" != "<無い>" ]] && echo yes)" yes
check "2. 空の作業フォルダで走らせる" "$(cat "$c/entries")" 0
check "2. 一時の設定ディレクトリは消す" "$([[ -e "$(envof "$c" CLAUDE_CONFIG_DIR)" ]] && echo 残る || echo 消えた)" 消えた

# 3. 持ち主が違うトークンは断り、何も書かない。どのコマンドのアカウントかを出す
setup
echo "$UUID_A" >"$tmp/owner"
register ceo "$TOKEN_A"; rc=$?
check "3. 持ち主が違えば終了コード 1" "$rc" 1
check "3. Keychain に書かない" "$([[ -e "$KC/cam-setup-token/ceo" ]] && echo 書いた || echo 無い)" 無い
check "3. 目印を作らない" "$([[ -e "$HOME/.cam/setup-token/ceo" ]] && echo 作った || echo 無い)" 無い
check "3. どのコマンドのアカウントのトークンかを出す" "$(grep -c 'agent' "$tmp/out")" 1

# 4. 持ち主を確かめられなければ断る。--no-check なら確かめずに入れる
setup
: >"$tmp/owner"
register agent "$TOKEN_A"; rc=$?
check "4. 確かめられなければ終了コード 1" "$rc" 1
check "4. 確かめられなければ目印を作らない" "$([[ -e "$HOME/.cam/setup-token/agent" ]] && echo 作った || echo 無い)" 無い
n=$(calls)
register agent "$TOKEN_A" --no-check; rc=$?
check "4. --no-check なら終了コード 0" "$rc" 0
check "4. --no-check なら claude を走らせない" "$(calls)" "$n"
marker agent
check "4. --no-check の目印の UUID は -" "$owner" "-"

# 5. 形の違う値、--default のコマンド、無いコマンドは断る
setup
register agent "not-a-token"; rc=$?
check "5. 形の違う値は終了コード 1" "$rc" 1
check "5. 形の違う値では claude も security も呼ばない" "$(calls) $(wc -l <"$SECLOG" | tr -d ' ')" "0 0"
register agent "$TOKEN_A x"; rc=$?
check "5. 空白を含む値は断る" "$rc" 1
register main "$TOKEN_A" --no-check; rc=$?
check "5. --default のコマンドは断る" "$rc" 1
register nosuch "$TOKEN_A" --no-check; rc=$?
check "5. 無いコマンドは断る" "$rc" 1
"$CAM" token agent </dev/null >"$tmp/out" 2>&1; rc=$?
check "5. 標準入力が空なら断る" "$rc" 1

# 6. --issued で発行日を指定する。あり得ない日付は断る
setup
register agent "$TOKEN_A" --no-check --issued 2026-12-01; rc=$?
marker agent
check "6. --issued の日付がそのまま入る" "$rc $(date -r "$issued" +%Y-%m-%d)" "0 2026-12-01"
register agent "$TOKEN_A" --no-check --issued 2026-02-30; rc=$?
check "6. あり得ない日付は断る" "$rc" 1
register agent "$TOKEN_A" --no-check --issued 2026/12/01; rc=$?
check "6. 形の違う日付は断る" "$rc" 1

# 7. 起動。登録したコマンドは自分のトークンで起動し、継いだトークンは使わない
setup
register agent "$TOKEN_A" --no-check
launch agent CLAUDE_CODE_OAUTH_TOKEN="$INHERITED"; rc=$?
c=$(last_call)
check "7. 登録したコマンドは起動する" "$rc" 0
check "7. 登録したトークンを付ける" "$(envof "$c" CLAUDE_CODE_OAUTH_TOKEN)" "$TOKEN_A"
check "7. プロファイルの設定ディレクトリで起動する" "$(envof "$c" CLAUDE_CONFIG_DIR)" "$P/agent"
check "7. claude の引数は起動用コマンドに渡したもの" "$(tr '\n' ' ' <"$c/args")" "--resume x "

# 8. 登録していないコマンドは、継いだトークンと関連の変数を外して起動する
launch ceo CLAUDE_CODE_OAUTH_TOKEN="$INHERITED" CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR=3 CLAUDE_CODE_OAUTH_REFRESH_TOKEN=rt; rc=$?
c=$(last_call)
check "8. 登録していないコマンドも起動する" "$rc" 0
check "8. 継いだ CLAUDE_CODE_OAUTH_TOKEN を外す" "$(envof "$c" CLAUDE_CODE_OAUTH_TOKEN)" "<無い>"
check "8. 継いだ CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR を外す" "$(envof "$c" CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR)" "<無い>"
check "8. 継いだ CLAUDE_CODE_OAUTH_REFRESH_TOKEN を外す" "$(envof "$c" CLAUDE_CODE_OAUTH_REFRESH_TOKEN)" "<無い>"
check "8. 自分のプロファイルで起動する" "$(envof "$c" CLAUDE_CONFIG_DIR)" "$P/ceo"

# 9. --default のコマンドは、継いだトークンと継いだ CLAUDE_CONFIG_DIR を外して ~/.claude で起動する
launch main CLAUDE_CODE_OAUTH_TOKEN="$INHERITED" CLAUDE_CONFIG_DIR="$P/agent"; rc=$?
c=$(last_call)
check "9. --default のコマンドも起動する" "$rc" 0
check "9. 継いだトークンを外す" "$(envof "$c" CLAUDE_CODE_OAUTH_TOKEN)" "<無い>"
check "9. 継いだ CLAUDE_CONFIG_DIR を外す" "$(envof "$c" CLAUDE_CONFIG_DIR)" "<無い>"

# 10. 目印はあるのに Keychain からトークンを読めないときは、/login に黙って戻さず、起動しない
rm -f "$KC/cam-setup-token/agent"
n=$(calls)
launch agent; rc=$?
check "10. 読めなければ終了コード 1" "$rc" 1
check "10. 読めなければ claude を起動しない" "$(calls)" "$n"
check "10. 直し方（cam token）を出す" "$(grep -c 'cam token agent' "$tmp/out")" 1
printf 'not-a-token' >"$KC/cam-setup-token/agent"
launch agent; rc=$?
check "10. 形の違う値が入っていても起動しない" "$rc $(calls)" "1 $n"

# 11. cam refresh と自動更新の対象にしない。/login の資格情報が期限切れでも更新を走らせない
setup
register agent "$TOKEN_A" --no-check
login_key agent $((NOW - 3600))
login_key ceo $((NOW + 8 * 3600))
n=$(calls)
"$CAM" refresh agent >"$tmp/out" 2>&1; rc=$?
check "11. cam refresh <名前> は飛ばして終了コード 0" "$rc" 0
check "11. setup-token だから飛ばしたと出す" "$(grep -c 'setup-token' "$tmp/out")" 1
check "11. cam refresh は claude を走らせない" "$(calls)" "$n"
"$CAM" refresh >"$tmp/out" 2>&1
check "11. 名前を省いた cam refresh でも飛ばす" "$(grep '^agent' "$tmp/out" | grep -c 'setup-token')" 1
check "11. 名前を省いた cam refresh も claude を走らせない" "$(calls)" "$n"

# 12. cam usage は setup-token のコマンドの /api/oauth/usage を呼ばない（403 になる）。認証の種類と期限を出す
setup
register agent "$TOKEN_A" --no-check --issued "$(date -r $((NOW - 10 * DAY)) +%Y-%m-%d)"
marker agent
login_key agent $((NOW + 8 * 3600)); login_key ceo $((NOW + 8 * 3600)); login_key main $((NOW + 8 * 3600))
api_ok agent 5; api_ok ceo 20; api_ok main 30
: >"$CAM_TEST_API_LOG"
CAM_USAGE_FRESH_SECONDS=0 "$CAM" usage --json >"$tmp/json" 2>"$tmp/err"; rc=$?
check "12. cam usage --json は終了コード 0" "$rc" 0
check "12. setup-token のコマンドは API を呼ばない" "$(sort "$CAM_TEST_API_LOG" | tr '\n' ' ')" "ceo main "
check "12. auth は setup-token と login" "$(jq -c '[.accounts[] | {(.name): .auth}] | add' "$tmp/json")" '{"agent":"setup-token","ceo":"login","main":"login"}'
check "12. 期限は発行日の365日後" "$(jq '.accounts[] | select(.name == "agent") | .token_expires_at' "$tmp/json")" "$(( issued + 365 * DAY ))"
check "12. /login のコマンドの期限は null" "$(jq -c '[.accounts[] | select(.name != "agent") | .token_expires_at]' "$tmp/json")" '[null,null]'
CAM_USAGE_FRESH_SECONDS=0 "$CAM" usage >"$tmp/out" 2>&1; rc=$?
check "12. cam usage は終了コード 0" "$rc" 0
check "12. cam usage は setup-token で動くと出す" "$(grep '^  agent' "$tmp/out" | grep -c 'setup-token')" 1
check "12. 期限が先なら近いとは出さない" "$(grep -c '期限が近い' "$tmp/out")" 0

# 13. 期限が30日以内なら近いと出し、過ぎたら入れ直しを促す
register agent "$TOKEN_A" --no-check --issued "$(date -r $((NOW - 350 * DAY)) +%Y-%m-%d)"
CAM_USAGE_FRESH_SECONDS=0 "$CAM" usage >"$tmp/out" 2>&1
check "13. 期限の30日前からは近いと出す" "$(grep -c '期限が近い' "$tmp/out")" 1
register agent "$TOKEN_A" --no-check --issued "$(date -r $((NOW - 400 * DAY)) +%Y-%m-%d)"
CAM_USAGE_FRESH_SECONDS=0 "$CAM" usage >"$tmp/out" 2>&1
check "13. 期限を過ぎたら入れ直しを促す" "$(grep '^  agent' "$tmp/out" | grep -c 'cam token agent')" 1
CAM_USAGE_FRESH_SECONDS=0 "$CAM" usage --json >"$tmp/json" 2>/dev/null
check "13. 期限を過ぎたコマンドは notoken" "$(jq -r '.accounts[] | select(.name == "agent") | .status' "$tmp/json")" notoken

# 14. cam auto は、setup-token のコマンドの更新を走らせない
setup
register agent "$TOKEN_A" --no-check
login_key agent $((NOW - 3600)); login_key ceo $((NOW + 8 * 3600))
printf '\n429' >"$CAM_TEST_API/ceo"; printf '\n429' >"$CAM_TEST_API/main"
n=$(calls)
(cd "$tmp/work" && "$CAM" auto) >"$tmp/out" 2>&1
check "14. cam auto は setup-token のコマンドを更新しない" "$(grep -c 'agent のトークンが期限切れ' "$tmp/out")" 0
check "14. cam auto は claude -p を走らせない" "$(cat "$CALLS"/*/args 2>/dev/null | grep -c '^-p$')" 0

# 15. cam list は setup-token で動くと出す
setup
register agent "$TOKEN_A" --no-check
"$CAM" list >"$tmp/out" 2>&1
check "15. cam list に setup-token と出る" "$(grep '^agent' "$tmp/out" | grep -c 'setup-token')" 1
check "15. 登録していないコマンドには出ない" "$(grep '^ceo' "$tmp/out" | grep -c 'setup-token')" 0

# 16. cam sync は目印と Keychain の項目を変えない
"$CAM" sync agent --trust >"$tmp/out" 2>&1; rc=$?
check "16. cam sync は終了コード 0" "$rc" 0
check "16. cam sync の後も目印がある" "$([[ -f "$HOME/.cam/setup-token/agent" ]] && echo yes)" yes
check "16. cam sync の後も Keychain の項目がある" "$(cat "$KC/cam-setup-token/agent")" "$TOKEN_A"

# 17. cam token <名前> --remove で外す。次の起動から /login の資格情報で動く
"$CAM" token agent --remove >"$tmp/out" 2>&1; rc=$?
check "17. --remove は終了コード 0" "$rc" 0
check "17. 目印を消す" "$([[ -e "$HOME/.cam/setup-token/agent" ]] && echo 残る || echo 消えた)" 消えた
check "17. Keychain の項目を消す" "$([[ -e "$KC/cam-setup-token/agent" ]] && echo 残る || echo 消えた)" 消えた
launch agent CLAUDE_CODE_OAUTH_TOKEN="$INHERITED"
check "17. 外した後は継いだトークンも付けずに起動する" "$(envof "$(last_call)" CLAUDE_CODE_OAUTH_TOKEN)" "<無い>"
"$CAM" token agent --remove >"$tmp/out" 2>&1; rc=$?
check "17. 登録していないコマンドの --remove は終了コード 1" "$rc" 1

# 18. cam remove はトークンの項目と目印も消す
register agent "$TOKEN_A" --no-check
"$CAM" remove agent >"$tmp/out" 2>&1; rc=$?
check "18. cam remove は終了コード 0" "$rc" 0
check "18. cam remove は目印を消す" "$([[ -e "$HOME/.cam/setup-token/agent" ]] && echo 残る || echo 消えた)" 消えた
check "18. cam remove は Keychain の項目を消す" "$([[ -e "$KC/cam-setup-token/agent" ]] && echo 残る || echo 消えた)" 消えた

# 19. 前の版の起動用コマンドは、cam sync で継いだトークンを外す形に作り直される
setup
printf '%s\n' '#!/bin/bash' "# cam: ceo は ~/.cam/profiles/ceo で起動する" "\"$B/cam\" sync \"ceo\" --trust || true" \
    "CLAUDE_CONFIG_DIR=\"$P/ceo\" exec claude \"\$@\"" >"$B/ceo"
"$CAM" sync ceo >/dev/null 2>&1
launch ceo CLAUDE_CODE_OAUTH_TOKEN="$INHERITED"
check "19. 作り直した起動用コマンドは継いだトークンを外す" "$(envof "$(last_call)" CLAUDE_CODE_OAUTH_TOKEN)" "<無い>"
# 前の版の起動用コマンドを cam sync より先に起動すると、その中の cam sync が自分を作り直す。作り直しは mv なので、
# 走っている bash は前の中身を読み続け、その1回は前の形（/login、継いだ変数をそのまま）で起動する。壊れた行は走らない
setup
register agent "$TOKEN_A" --no-check
printf '%s\n' '#!/bin/bash' "# cam: agent は ~/.cam/profiles/agent で起動する" "\"$B/cam\" sync \"agent\" --trust || true" \
    "CLAUDE_CONFIG_DIR=\"$P/agent\" exec claude \"\$@\"" >"$B/agent"
launch agent; rc=$?
check "19. 前の版のまま起動した1回は終了コード 0" "$rc" 0
check "19. その1回は setup-token を付けない（前の形のまま動く）" "$(envof "$(last_call)" CLAUDE_CODE_OAUTH_TOKEN)" "<無い>"
check "19. その1回で起動用コマンドは今の形に作り直される" "$(grep -c 'cam-setup-token' "$B/agent")" 1
launch agent
check "19. 次の起動から setup-token で動く" "$(envof "$(last_call)" CLAUDE_CODE_OAUTH_TOKEN)" "$TOKEN_A"

# ---- 使用率は statusline の控えから読む（issue #95、案A） ----
SLD="$HOME/.claude/state/statusline"
ts() { date -r "$1" +%Y%m%d%H%M.%S; }
# sl <プロファイル> <セッション> <5h%> <5hのリセット> <7d%> <7dのリセット> <transcript の mtime> [控えの置き場]
# transcript を置いて mtime を合わせ、statusline の控え（Claude Code が statusline に渡す形の1行の JSON。末尾の改行なし）を書く
sl() {
    local dir="${8:-$SLD}" tr="$P/$1/projects/-w/$2.jsonl"
    mkdir -p "$dir" "$(dirname "$tr")"
    echo '{}' >"$tr"; touch -t "$(ts "$7")" "$tr"
    printf '{"session_id":"%s","transcript_path":"%s","model":{"id":"x"},"rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s},"seven_day":{"used_percentage":%s,"resets_at":%s}}}' \
        "$2" "$tr" "$3" "$4" "$5" "$6" >"$dir/$2.json"
}
usage_json() { CAM_USAGE_FRESH_SECONDS=0 "$CAM" usage --json >"$tmp/json" 2>"$tmp/err"; }
acct() { jq -c --arg n "${2:-agent}" ".accounts[] | select(.name == \$n) | $1" "$tmp/json"; }
st_setup() {  # agent を setup-token にし、ceo と main は /login で API から取れる
    setup
    register agent "$TOKEN_A" --no-check
    login_key ceo $((NOW + 8 * 3600)); login_key main $((NOW + 8 * 3600)); api_ok ceo 20; api_ok main 30
}
H5=$((NOW + 3600)); D5=$((NOW + 5 * DAY))

# 20. statusline の控えの値に1を足して読む。観測した時刻は transcript の mtime（控えの mtime ではない）
st_setup
sl agent s1 36 "$H5" 57 "$D5" $((NOW - 7200))
: >"$CAM_TEST_API_LOG"
usage_json; rc=$?
check "20. cam usage --json は終了コード 0" "$rc" 0
check "20. setup-token のコマンドは API を呼ばない" "$(sort "$CAM_TEST_API_LOG" | tr '\n' ' ')" "ceo main "
check "20. 状態は ok、理由は null、控えの値" "$(acct '[.status, .reason, .from_cache]')" '["ok",null,true]'
check "20. 5時間枠と7日枠に1を足す" "$(acct '[.five_hour, .seven_day]')" '[37,58]'
check "20. リセット時刻は statusline の値" "$(acct '[.five_hour_resets_at, .seven_day_resets_at]')" "[$H5,$D5]"
check "20. 観測した時刻は transcript の mtime" "$(acct .as_of)" "$((NOW - 7200))"
check "20. Fable の週枠は分からない" "$(acct .seven_day_fable)" null
CAM_USAGE_FRESH_SECONDS=0 "$CAM" usage >"$tmp/out" 2>&1
check "20. cam usage は statusline で見た値だと出す" "$(grep '^  agent' "$tmp/out" | grep -c 'statusline で見た値に1を足したもの')" 1
check "20. cam usage は Fable の週枠が分からないと出す" "$(grep '^  agent' "$tmp/out" | grep -c 'Fable の週枠は分からない')" 1

# 21. 観測が 99% なら 100% として読み、上限のアカウントを使えると判定しない
st_setup
sl agent s1 99 "$H5" 10 "$D5" $((NOW - 60))
printf '\n429' >"$CAM_TEST_API/ceo"; printf '\n429' >"$CAM_TEST_API/main"
usage_json
check "21. 99% は 100% として読む" "$(acct .five_hour)" 100
check "21. 上限のアカウントしか値が分からないので、選べないと判定する" "$(jq -r .choice "$tmp/json")" unknown
(cd "$tmp/work" && "$CAM" auto) >"$tmp/out" 2>&1
check "21. cam auto は上限の agent を選ばず、値の分からないコマンド（同じ順位なので --default の main）で起動する" "$(grep -c '判定できないので main で起動します' "$tmp/out")" 1
sl agent s1 100 "$H5" 10 "$D5" $((NOW - 60))
usage_json
check "21. 100% は 100% のまま（100 を超えない）" "$(acct .five_hour)" 100
sl agent s1 0 "$H5" 0 "$D5" $((NOW - 60))
usage_json
check "21. リセット前の窓の 0% は 1% として読む" "$(acct '[.five_hour, .seven_day]')" '[1,1]'

# 22. 同じ5時間枠の観測が複数あれば大きいほう。リセットを過ぎた値は捨てる。観測した時刻は新しい transcript
st_setup
sl agent s1 40 "$H5" 50 "$D5" $((NOW - 600))
sl agent s2 45 "$H5" 49 "$D5" $((NOW - 1200))
sl agent s3 90 $((NOW - 60)) 95 $((NOW - 30)) $((NOW - 6 * 3600))
usage_json
check "22. 同じ窓では大きいほう、リセット済みの 90% と 95% は捨てる" "$(acct '[.five_hour, .seven_day]')" '[46,51]'
check "22. 観測した時刻は新しいほうの transcript" "$(acct .as_of)" "$((NOW - 600))"
# リセット前の窓が2つある（#95 より前に継いだトークンで、別のアカウントの値が混じった）ときは、大きいほう
sl agent s4 70 $((NOW + 4 * 3600)) 20 $((NOW + 6 * DAY)) $((NOW - 900))
usage_json
check "22. リセット前の窓が2つあれば大きいほうの値とそのリセット時刻" "$(acct '[.five_hour, .five_hour_resets_at, .seven_day, .seven_day_resets_at]')" "[71,$((NOW + 4 * 3600)),51,$D5]"

# 22b. 週の枠が予定より早くリセットされ、リセット時刻は同じまま使用率だけ 0 に戻った（issue #107）。
#      いちばん新しい5時間枠の観測だけを使い、前の5時間枠で見た 100% を捨てる
st_setup
sl agent s1 40 $((NOW - 9 * 3600)) 97 "$D5" $((NOW - 10 * 3600))
sl agent s2 23 $((NOW - 3600)) 100 "$D5" $((NOW - 2 * 3600))
sl agent s3 1 "$H5" 0 "$D5" $((NOW - 120))
sl agent s4 0 "$H5" 0 "$D5" $((NOW - 60))
api_ok ceo 95; api_ok main 95
usage_json
check "22b. 早めのリセットの後は、今の5時間枠で見た値を使う" "$(acct '[.five_hour, .seven_day, .seven_day_resets_at]')" "[2,1,$D5]"
check "22b. cam auto の選ぶコマンドは agent" "$(jq -c '[.choice, .best]' "$tmp/json")" '["normal","agent"]'
# 5時間枠も早めにリセットされ、前の5時間枠のリセット時刻がまだ先にある
sl agent s2 100 $((NOW + 1800)) 100 "$D5" $((NOW - 1800))
sl agent s3 1 $((NOW + 4 * 3600)) 0 "$D5" $((NOW - 120))
rm -f "$SLD/s4.json"
usage_json
check "22b. 5時間枠も早めにリセットされ、新しいリセット時刻になれば、新しい5時間枠の値を使う" \
    "$(acct '[.five_hour, .five_hour_resets_at, .seven_day]')" "[2,$((NOW + 4 * 3600)),1]"

# 22c. 上限のアカウントを使えると判定しない側（issue #107 の直しの前から成り立つ）
# いちばん新しい5時間枠がもうリセットを過ぎていても、週の枠はその観測を使う
st_setup
sl agent s1 40 $((NOW - 9 * 3600)) 90 "$D5" $((NOW - 10 * 3600))
sl agent s2 5 $((NOW - 3600)) 100 "$D5" $((NOW - 2 * 3600))
usage_json
check "22c. 5時間枠がリセットを過ぎていても、週の枠の 100% は残る" "$(acct '[.five_hour, .seven_day, .seven_day_resets_at]')" "[0,100,$D5]"
# 同じ5時間枠の中では、会話の記録の新しさによらず大きいほう（mtime は観測した時刻とは限らない）
st_setup
sl agent s1 98 "$H5" 100 "$D5" $((NOW - 3600))
sl agent s2 68 "$H5" 60 "$D5" $((NOW - 60))
usage_json
check "22c. 同じ5時間枠では、会話の記録が古くても大きいほう" "$(acct '[.five_hour, .seven_day]')" '[99,100]'
# 週の枠のリセット時刻が違う控えは別のアカウントの値かもしれないので、5時間枠が新しくても、上限の値を隠さない
st_setup
sl agent s1 100 "$H5" 100 "$D5" $((NOW - 3600))
sl agent s2 3 $((NOW + 4 * 3600)) 4 $((NOW + 6 * DAY)) $((NOW - 60))
usage_json
check "22c. 週の枠のリセット時刻が違う控えの低い値は、上限の値を隠さない" \
    "$(acct '[.five_hour, .five_hour_resets_at, .seven_day, .seven_day_resets_at]')" "[100,$H5,100,$D5]"

# 23. リセットを過ぎた値しか無い枠は 0% でリセット時刻は分からない。観測が5時間より前でも値の分かるコマンドとして選ぶ
st_setup
sl agent s1 90 $((NOW - 3 * 3600)) 30 "$D5" $((NOW - 3 * DAY))
api_ok ceo 95; api_ok main 95
usage_json
check "23. リセット済みの5時間枠は 0% でリセット時刻は null" "$(acct '[.five_hour, .five_hour_resets_at]')" '[0,null]'
check "23. 7日枠はリセット前なので1を足して使う" "$(acct .seven_day)" 31
check "23. 3日前の観測でも状態は ok" "$(acct .status)" '"ok"'
check "23. 観測が古くても cam auto は値の分かるコマンドとして選ぶ" "$(jq -c '[.choice, .best]' "$tmp/json")" '["normal","agent"]'
check "23. 更新の対象にしない" "$(jq -c '.refresh_targets' "$tmp/json")" '[]'

# 24. 使わない控え: rate_limits が null、5時間枠の欠けたもの、transcript が無いもの、~/.claude のもの、別のプロファイルのもの、
#     7日より前に書かれたもの。どれも agent の値にならず、控えが無いと出す
st_setup
mkdir -p "$SLD" "$P/agent/projects/-w" "$HOME/.claude/projects/-w"
echo '{}' >"$P/agent/projects/-w/n1.jsonl"
printf '{"session_id":"n1","transcript_path":"%s","rate_limits":null}' "$P/agent/projects/-w/n1.jsonl" >"$SLD/n1.json"
printf '{"session_id":"n2","transcript_path":"%s","rate_limits":{"seven_day":{"used_percentage":5,"resets_at":%s}}}' "$P/agent/projects/-w/n1.jsonl" "$D5" >"$SLD/n2.json"
printf '{"session_id":"n3","transcript_path":"%s","rate_limits":{"five_hour":{"used_percentage":5,"resets_at":%s},"seven_day":{"used_percentage":5,"resets_at":%s}}}' "$P/agent/projects/-w/gone.jsonl" "$H5" "$D5" >"$SLD/n3.json"
echo '{}' >"$HOME/.claude/projects/-w/n4.jsonl"
printf '{"session_id":"n4","transcript_path":"%s","rate_limits":{"five_hour":{"used_percentage":5,"resets_at":%s},"seven_day":{"used_percentage":5,"resets_at":%s}}}' "$HOME/.claude/projects/-w/n4.jsonl" "$H5" "$D5" >"$SLD/n4.json"
printf 'not json' >"$SLD/n5.json"
sl ceo c1 80 "$H5" 80 "$D5" $((NOW - 60))
sl agent old 5 "$H5" 5 "$D5" $((NOW - 60)); touch -t "$(ts $((NOW - 9 * DAY)))" "$SLD/old.json"
usage_json; rc=$?
check "24. 使えない控えがあっても終了コード 0" "$rc" 0
check "24. agent は控えが無いと出す" "$(acct '[.status, .five_hour]')" '["error",null]'
check "24. 理由は statusline の控えが無いこと" "$(acct .reason | grep -c 'statusline の控えに値が無い')" 1
check "24. setup-token でない ceo の値は statusline でなく API から" "$(acct .five_hour ceo)" 20

# 25. 控えの置き場。~/.cam/statusline（cam-statusline の写し）も読み、CAM_STATUSLINE_DIRS で替えられる
st_setup
sl agent s1 10 "$H5" 10 "$D5" $((NOW - 60)) "$HOME/.cam/statusline"
usage_json
check "25. ~/.cam/statusline の写しを読む" "$(acct .five_hour)" 11
sl agent s2 20 "$H5" 20 "$D5" $((NOW - 60)) "$tmp/sl-other"
CAM_STATUSLINE_DIRS="$tmp/sl-other" usage_json
check "25. CAM_STATUSLINE_DIRS の置き場だけを読む" "$(acct .five_hour)" 21
rm -rf "$tmp/sl-other"

# 26. Fable の週枠。/login のときの API の控えが 100% なら、そのリセットまで上限として使う。100% 未満やリセット後は分からない
st_setup
sl agent s1 10 "$H5" 10 "$D5" $((NOW - 60))
mkdir -p "$HOME/.cam/usage-cache"
echo "5.0 50.0 $H5 $D5 $((NOW - DAY)) 100.0 $((NOW + 2 * DAY))" >"$HOME/.cam/usage-cache/agent"
usage_json
check "26. 控えの Fable 100% はリセットまで使う" "$(acct '[.seven_day_fable == 100, .seven_day_fable_resets_at]')" "[true,$((NOW + 2 * DAY))]"
check "26. Fable で起動するなら、Fable の上限のアカウントは選ばない" "$(ANTHROPIC_MODEL=fable CAM_USAGE_FRESH_SECONDS=0 "$CAM" usage --json | jq -r .best)" ceo
echo "5.0 50.0 $H5 $D5 $((NOW - DAY)) 52.2 $((NOW + 2 * DAY))" >"$HOME/.cam/usage-cache/agent"
usage_json
check "26. 控えの Fable が 100% 未満なら分からない" "$(acct .seven_day_fable)" null
echo "5.0 50.0 $H5 $D5 $((NOW - 8 * DAY)) 100.0 $((NOW - 60))" >"$HOME/.cam/usage-cache/agent"
usage_json
check "26. リセットを過ぎた控えの Fable は分からない" "$(acct .seven_day_fable)" null
api_ok ceo 95; api_ok main 95
(cd "$tmp/work" && ANTHROPIC_MODEL=fable "$CAM" auto) >"$tmp/out" 2>&1
check "26. Fable で setup-token のコマンドを選んだら、Fable の週枠が分からないと出す" "$(grep -c 'agent の Fable の週枠は分からない' "$tmp/out")" 1
(cd "$tmp/work" && ANTHROPIC_MODEL=opus "$CAM" auto) >"$tmp/out" 2>&1
check "26. Fable 以外で起動するなら、その文は出さない" "$(grep -c 'Fable の週枠は分からない' "$tmp/out")" 0

# 27. cam-statusline は標準入力を ~/.cam/statusline/<session_id>.json に写し、引数のコマンドに同じ入力を渡す
setup
SLIN='{"session_id":"abc-123","transcript_path":"/x","rate_limits":{"five_hour":{"used_percentage":3,"resets_at":1}}}'
out=$(printf '%s' "$SLIN" | "$CAM-statusline" sh -c 'cat >"$0"; echo shown' "$tmp/passed"); rc=$?
check "27. cam-statusline は終了コード 0" "$rc" 0
check "27. 写しは入力と同じ" "$(cat "$HOME/.cam/statusline/abc-123.json")" "$SLIN"
check "27. 引数のコマンドの出力をそのまま出す" "$out" shown
check "27. 引数のコマンドに同じ入力を渡す" "$(cat "$tmp/passed")" "$SLIN"
out=$(printf '%s' '{"session_id":"../evil"}' | "$CAM-statusline"); rc=$?
check "27. 引数が無ければ何も出さず終了コード 0" "$rc:$out" "0:"
check "27. 名前に使えない session_id は写さない" "$(ls -A "$HOME/.cam/statusline" | tr '\n' ' ')" "abc-123.json "
check "27. statusline の外に書かない" "$([[ -e "$HOME/.cam/evil.json" ]] && echo yes || echo no)" no

exit $fail
