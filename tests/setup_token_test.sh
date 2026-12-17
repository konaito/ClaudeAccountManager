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
unset CLAUDE_CONFIG_DIR CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR CLAUDE_CODE_OAUTH_REFRESH_TOKEN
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
TOKEN_A="sk-ant-oat01-FAKEagentTOKEN_0123456789abcdefghijklmnopqrstuvwxyz-AB"
TOKEN_C="sk-ant-oat01-FAKEceoTOKEN_0123456789abcdefghijklmnopqrstuvwxyz-CD"
INHERITED="sk-ant-oat01-FAKEinheritedTOKEN_0123456789abcdefghijklmnopqrstuv"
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
launch() {  # launch <名前> [環境変数=値 ...] : 一時 HOME の起動用コマンドを、継いだ変数を付けて呼ぶ。終了コードを返す
    local name="$1"; shift
    (cd "$tmp/work" && env "$@" "$B/$name" --resume x) >"$tmp/out" 2>&1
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

exit $fail
