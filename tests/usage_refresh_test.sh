#!/bin/bash
# cam usage --json --refresh（メニューバーの CamBar 用の入口）の試験（issue #32、#37）。
# HOME を一時ディレクトリに替え、Keychain は CAM_TEST_KEYCHAIN、API は CAM_TEST_API（アカウントごとのファイル）、
# 動いている claude の一覧は CAM_TEST_PS で差し替える。API を呼んだ回数は CAM_TEST_API_LOG で数える。
# claude は、Keychain の代わりのファイルの expiresAt を延ばす偽物を PATH の先頭に置く。
# 本物の claude・Keychain・API・起動用コマンドには触らない。
# 走らせる前に、HOME が一時ディレクトリで、command -v claude が偽物を指し、~/.cam/bin が全部偽物であることを
# 確かめ、違えば中断する。claude が PATH に無いときの試験は、絞った PATH で claude が見つからないことを確かめてから流す。
# 使い方: tests/usage_refresh_test.sh   （失敗があれば終了コード 1、中断は 2）
set -u
CAM="$(cd "$(dirname "$0")/.." && pwd)/cam"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
export HOME="$tmp/home"
export CAM_TEST_KEYCHAIN="$tmp/keychain"
export CAM_TEST_API="$tmp/api"
export CAM_TEST_API_LOG="$tmp/api-log"
export CAM_TEST_PS="$tmp/ps"
FAKE="$tmp/fakebin"
CALLS="$tmp/calls"
MARK="# cam-test-fake"
mkdir -p "$FAKE"
export PATH="$FAKE:$PATH"
NOW=$(date +%s)

# claude が見つからない PATH。jq が /usr/bin に無い機械のために、jq だけを置いたフォルダを足す
mkdir -p "$tmp/jqbin"
ln -s "$(command -v jq)" "$tmp/jqbin/jq"
NOCLAUDE="$tmp/jqbin:/usr/bin:/bin:/usr/sbin:/sbin"

# 偽の claude。呼ばれた名前と標準入力を $CALLS/<回数>/ に残し、$tmp/mode に従って Keychain の代わりのファイルを書き換える。
#   extend: expiresAt を今から8時間後にする
#   noop:   何もしない
cat >"$FAKE/claude" <<EOF
#!/bin/bash
# cam-test-fake-claude
n=\$(( \$(ls "$CALLS" 2>/dev/null | wc -l) + 1 ))
d="$CALLS/\$n"; mkdir -p "\$d"
name=\${CLAUDE_CONFIG_DIR##*/}
echo "\$name" >"\$d/name"
cat >"\$d/stdin"
f="$tmp/keychain/\$name"
case "\$(cat "$tmp/mode")" in
    extend) jq -c --argjson e "\$(( (\$(date +%s) + 8 * 3600) * 1000 ))" '.claudeAiOauth.expiresAt = \$e' "\$f" >"\$f.t" && mv "\$f.t" "\$f" ;;
esac
echo '{"type":"result","subtype":"success","num_turns":0}'
EOF
chmod +x "$FAKE/claude"

guard() {
    local f
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ "$(command -v claude)" == "$FAKE/claude" ]] || { echo "中断: claude が偽物を指していない: $(command -v claude)"; exit 2; }
    grep -qx '# cam-test-fake-claude' "$(command -v claude)" || { echo "中断: 偽の claude の目印が無い"; exit 2; }
    for f in "$HOME/.cam/bin"/*; do
        [[ -x "$f" ]] && grep -qx "$MARK" "$f" || { echo "中断: 偽物ではないコマンドがある: $f"; exit 2; }
    done
}

# setup <名前...> : コマンドとプロファイルを作り直す
setup() {
    local n
    rm -rf "$HOME" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API" "$CALLS"
    mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API" "$CALLS"
    : >"$CAM_TEST_PS"
    echo extend >"$tmp/mode"
    for n in "$@"; do
        mkdir -p "$HOME/.cam/profiles/$n"
        printf '#!/bin/sh\n%s\necho "launched %s $*"\n' "$MARK" "$n" >"$HOME/.cam/bin/$n"
        chmod +x "$HOME/.cam/bin/$n"
    done
}
# key <名前> <expiresAt の秒> [refreshTokenExpiresAt の秒] : Keychain の代わりのファイルを置く
key() {
    printf '{"claudeAiOauth":{"accessToken":"at","refreshToken":"old","expiresAt":%s,"refreshTokenExpiresAt":%s}}\n' \
        "$(( $2 * 1000 ))" "$(( ${3:-$((NOW + 86400))} * 1000 ))" >"$CAM_TEST_KEYCHAIN/$1"
}
# api <名前> <5時間枠の使用率> : API が 200 で返す本文を置く。api <名前> 429 : 429 で断る
api() {
    if [[ "$2" == 429 ]]; then
        printf '%s\n%s' '{"error":"rate_limited"}' 429 >"$CAM_TEST_API/$1"
    else
        printf '%s\n%s' "{\"five_hour\":{\"utilization\":$2,\"resets_at\":\"2030-01-01T00:00:00+00:00\"},\"seven_day\":{\"utilization\":10.0,\"resets_at\":\"2030-01-05T00:00:00+00:00\"}}" 200 >"$CAM_TEST_API/$1"
    fi
}
# cache <名前> <取った時刻> [5時間枠の使用率] : 使用率の控えを置く（5h は既定で 30%、7d 10%）
cache() {
    mkdir -p "$HOME/.cam/usage-cache"
    echo "${3:-30.0} 10.0 1893456000 1893801600 $2" >"$HOME/.cam/usage-cache/$1"
}
check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}
calls() { ls "$CALLS" | wc -l | tr -d ' '; }
called() { local d; for d in $(ls "$CALLS" | sort -n); do cat "$CALLS/$d/name"; done | tr '\n' ' '; }
# run <cam の引数...> : Claude Code のセッションから呼ばれたときと同じ変数を立て、標準入力に hello を流して cam を走らせる。
# 標準出力を $tmp/out、標準エラーを $tmp/err、終了コードを $tmp/rc に残す
run() {
    guard
    : >"$CAM_TEST_API_LOG"
    printf 'hello\n' | env CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=s CLAUDE_CONFIG_DIR="$HOME/.cam/profiles/other" \
        "$CAM" "$@" >"$tmp/out" 2>"$tmp/err"
    echo $? >"$tmp/rc"
}
# run_noclaude <cam の引数...> : claude が見つからない PATH で cam を走らせる
run_noclaude() {
    local found
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    found=$(env PATH="$NOCLAUDE" /bin/bash -c 'command -v claude')
    [[ -z "$found" ]] || { echo "中断: 絞った PATH でも claude が見つかる: $found"; exit 2; }
    : >"$CAM_TEST_API_LOG"
    printf 'hello\n' | env PATH="$NOCLAUDE" "$CAM" "$@" >"$tmp/out" 2>"$tmp/err"
    echo $? >"$tmp/rc"
}
docs() { jq -s 'length' "$tmp/out" 2>/dev/null; }      # 標準出力の JSON の件数
lines() { wc -l <"$tmp/out" | tr -d ' '; }              # 標準出力の行数
doc() { jq -sc ".[$1] | $2" "$tmp/out" 2>/dev/null; }  # doc <何件目（0 から）> <jq の式>
# acct <何件目> <名前> : そのコマンドの status と5時間枠の使用率（小数は切り捨て。jq の版で 30.0 と 30 の出し方が違うため）
acct() { doc "$1" ".accounts[] | select(.name == \"$2\") | [.status, (.five_hour | if . == null then null else floor end)]"; }
api_calls() { sort "$CAM_TEST_API_LOG" 2>/dev/null | uniq -c | awk '{printf "%s:%s ", $2, $1}'; }
err_lines() { grep -c "$1" "$tmp/err"; }
rc() { cat "$tmp/rc"; }

# 1. 対象あり（控えなし）: aa は期限内で 5h 95%。bb は期限切れで控えが無い。
#    先に今の値を1件出し、bb を更新し、bb だけ取り直した値をもう1件出す
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
run usage --json --refresh
check "対象あり: JSON を2件、1行に1件ずつ出す" "$(docs) $(lines)" "2 2"
check "対象あり: 1件目の bb は今の値（不明）" "$(acct 0 bb)" '["notoken",null]'
check "対象あり: 1件目の refreshing と refresh_targets は bb" "$(doc 0 '[.refreshing, .refresh_targets]')" '[["bb"],["bb"]]'
check "対象あり: 1件目の best は更新前の選び方" "$(doc 0 '[.best, .choice]')" '["aa","fallback"]'
check "対象あり: bb を1回だけ更新する" "$(calls) $(called)" "1 bb "
check "対象あり: 2件目の bb は取り直した値" "$(acct 1 bb)" '["ok",10]'
check "対象あり: 2件目の refreshing と refresh_targets は空" "$(doc 1 '[.refreshing, .refresh_targets]')" '[[],[]]'
check "対象あり: 2件目の best は更新後の選び方" "$(doc 1 '[.best, .choice]')" '["bb","normal"]'
check "対象あり: API は aa も bb も1回だけ呼ぶ" "$(api_calls)" "aa:1 bb:1 "
check "対象あり: 更新の行を stderr に1行出す" "$(err_lines '^cam: .*cam refresh bb.*更新した')" "1"
check "対象あり: 標準入力は claude に渡さない" "$(wc -c <"$CALLS/1/stdin" | tr -d ' ')" "0"
check "対象あり: 終了コード 0" "$(rc)" "0"

# 2. 対象あり（5時間より古い控え）: 1件目は控えの値、2件目は取り直した値
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
cache bb $((NOW - 6 * 3600))
run usage --json --refresh
check "古い控え: 1件目の bb は控えの値で、更新の対象" "$(acct 0 bb) $(doc 0 '.refreshing')" '["cached",30] ["bb"]'
check "古い控え: 更新して取り直す" "$(calls) $(acct 1 bb)" '1 ["ok",10]'

# 3. 対象なし（全部期限内）: 1件だけ出し、更新を走らせず、API は1回ずつ
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW + 3600)); api bb 10.0
run usage --json --refresh
check "対象なし: JSON を1件、1行で出す" "$(docs) $(lines)" "1 1"
check "対象なし: 更新を走らせない" "$(calls)" "0"
check "対象なし: refreshing と refresh_targets は空" "$(doc 0 '[.refreshing, .refresh_targets]')" '[[],[]]'
check "対象なし: API は1回ずつ" "$(api_calls)" "aa:1 bb:1 "
check "対象なし: stderr に何も出さない" "$(wc -c <"$tmp/err" | tr -d ' ')" "0"

# 4. 期限切れなら、5時間以内の控えがあっても対象にする（issue #94）。
#    cam auto は控えの値で選べるので更新しないが、CamBar は控えのまま「期限切れ」と出し続け、本人が cam refresh を打っていた
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
cache bb $((NOW - 600))
run usage --json --refresh
check "新しい控えの期限切れ: 1件目は控えの値で、更新の対象" "$(acct 0 bb) $(doc 0 '[.refresh_targets, .refreshing]')" '["cached",30] [["bb"],["bb"]]'
check "新しい控えの期限切れ: bb を1回だけ更新する" "$(calls) $(called)" "1 bb "
check "新しい控えの期限切れ: 2件目は取り直した値で、対象から消える" "$(acct 1 bb) $(doc 1 '[.refresh_targets, .refreshing]')" '["ok",10] [[],[]]'
check "新しい控えの期限切れ: API は aa も bb も1回だけ呼ぶ" "$(api_calls)" "aa:1 bb:1 "
key bb $((NOW - 60)); cache bb $((NOW - 600))
run usage --json
check "新しい控えの期限切れ: --json だけでも対象に出し、更新はしない" "$(doc 0 '.refresh_targets') $(calls)" '["bb"] 1'

# 5. 期限切れが2つあれば、コマンド順に1つずつ更新する。対象でない cc の API は呼び直さない
setup aa bb cc
key aa $((NOW - 60)); api aa 50.0
key bb $((NOW - 60)); api bb 10.0
key cc $((NOW + 3600)); api cc 40.0
run usage --json --refresh
check "2つ: 1件目の refreshing はコマンド順" "$(doc 0 '.refreshing')" '["aa","bb"]'
check "2つ: コマンド順に1つずつ更新する" "$(calls) $(called)" "2 aa bb "
check "2つ: 2件目は両方とも取り直した値" "$(acct 1 aa) $(acct 1 bb)" '["ok",50] ["ok",10]'
check "2つ: API は3つとも1回ずつ" "$(api_calls)" "aa:1 bb:1 cc:1 "

# 6. 更新に失敗しても止めず、元の値のまま2件目を出す。対象には残る
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
echo noop >"$tmp/mode"
run usage --json --refresh
check "失敗: 1回走らせ、失敗の行を出す" "$(calls) $(err_lines '^cam: .*cam refresh bb.*更新されなかった')" "1 1"
check "失敗: 2件目の bb は元のまま、対象に残り、refreshing は空" "$(acct 1 bb) $(doc 1 '[.refreshing, .refresh_targets]')" '["notoken",null] [[],["bb"]]'
check "失敗: 終了コード 0" "$(rc)" "0"

# 7. 10分以内に試したコマンドは refresh_one が飛ばす
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
mkdir -p "$HOME/.cam/refresh-at"; echo $((NOW - 60)) >"$HOME/.cam/refresh-at/bb"
run usage --json --refresh
check "10分以内: 走らせず、飛ばした理由を出す" "$(calls) $(err_lines '^cam: .*cam refresh bb.*飛ばした.*10分')" "0 1"
check "10分以内: 2件出し、bb は元のまま" "$(docs) $(acct 1 bb)" '2 ["notoken",null]'

# 8. そのコマンドの claude が動いていても、期限切れなら更新する（issue #37）。
#    aa は期限内で 5h 95%。bb は期限切れで、控えは5時間より古く、bb の claude が3つ動いている。
#    更新の後、bb は対象（refresh_targets）から消え、候補に入って best になる
# running_bb : bb の claude を3つ、aa の claude を1つ置く
running_bb() {
    printf '%s\n' \
        "111 claude PATH=/bin CLAUDE_CONFIG_DIR=$HOME/.cam/profiles/bb TERM=x" \
        "112 claude --resume PATH=/bin CLAUDE_CONFIG_DIR=$HOME/.cam/profiles/bb" \
        "113 claude -p x CLAUDE_CONFIG_DIR=$HOME/.cam/profiles/bb" \
        "211 claude PATH=/bin CLAUDE_CONFIG_DIR=$HOME/.cam/profiles/aa" >"$CAM_TEST_PS"
}
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
cache bb $((NOW - 6 * 3600))
running_bb
run usage --json --refresh
check "動いている claude と古い控え: 1件目の bb は控えの値で、更新の対象" \
    "$(acct 0 bb) $(doc 0 '[.best, .choice, .refresh_targets, .refreshing]')" '["cached",30] ["aa","fallback",["bb"],["bb"]]'
check "動いている claude と古い控え: bb を1回だけ更新する" "$(calls) $(called)" "1 bb "
check "動いている claude と古い控え: 更新の行に動いていた数を残す" \
    "$(err_lines '^cam: .*cam refresh bb.*更新した（期限 .* まで。claude が 3 個動いていた）$')" "1"
check "動いている claude と古い控え: 2件目の bb は取り直した値で、対象から消える" \
    "$(acct 1 bb) $(doc 1 '[.refresh_targets, .refreshing]')" '["ok",10] [[],[]]'
check "動いている claude と古い控え: 2件目で bb が候補に入り、best になる" "$(doc 1 '[.best, .choice]')" '["bb","normal"]'
check "動いている claude と古い控え: API は aa も bb も1回だけ呼ぶ" "$(api_calls)" "aa:1 bb:1 "
check "動いている claude と古い控え: 終了コード 0" "$(rc)" "0"

#    控えが無いときも同じ
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
running_bb
run usage --json --refresh
check "動いている claude と控えなし: 更新して取り直し、best になる" \
    "$(calls) $(acct 0 bb) $(acct 1 bb) $(doc 1 '[.best, .choice, .refresh_targets]')" '1 ["notoken",null] ["ok",10] ["bb","normal",[]]'

#    claude が動いていて期限切れでも、ロックがあれば飛ばす。bb は元のまま対象に残る
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
cache bb $((NOW - 6 * 3600))
running_bb
mkdir "$HOME/.cam/profiles/bb/.oauth_refresh.lock"
run usage --json --refresh
check "動いている claude とロック: 走らせず、ロックの理由を出す" "$(calls) $(err_lines '^cam: .*cam refresh bb.*飛ばした.*ロック')" "0 1"
check "動いている claude とロック: 2件目の bb は元のまま、対象に残る" "$(acct 1 bb) $(doc 1 '[.best, .refresh_targets]')" '["cached",30] ["aa",["bb"]]'

#    期限の前（期限まで5分以内）のコマンドは、値が分からなくても対象にしない。
#    cam refresh が「期限の前で claude が動いていれば飛ばす」を決める場面は、この入口からは届かない。
#    届いていれば、claude が動いていないときは更新が走り、動いているときは飛ばした行が stderr に出る
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW + 240)); api bb 429
cache bb $((NOW - 6 * 3600))
run usage --json --refresh
check "期限の前（claude なし）: 対象にせず、更新を走らせない" "$(calls) $(docs) $(doc 0 '[.refresh_targets, .refreshing]')" '0 1 [[],[]]'
check "期限の前（claude なし）: stderr に何も出さない" "$(wc -c <"$tmp/err" | tr -d ' ')" "0"
running_bb
run usage --json --refresh
check "期限の前（claude あり）: 対象にせず、更新を走らせない" "$(calls) $(docs) $(doc 0 '[.refresh_targets, .refreshing]')" '0 1 [[],[]]'
check "期限の前（claude あり）: stderr に何も出さない" "$(wc -c <"$tmp/err" | tr -d ' ')" "0"

# 9. ログインの期限（refreshTokenExpiresAt）を過ぎたコマンドは、更新できないので対象にしない（issue #94）。
#    対象にすると、5分ごとに「更新中…」と refresh_one の飛ばした行がくり返される。理由は /login が要ると出す
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)) $((NOW - 1)); api bb 10.0
run usage --json --refresh
check "ログインの期限切れ: 対象にせず、更新を走らせない" "$(calls) $(docs) $(doc 0 '[.refresh_targets, .refreshing]')" '0 1 [[],[]]'
check "ログインの期限切れ: 理由は /login が要る" "$(doc 0 '.accounts[] | select(.name == "bb") | [.status, (.reason | test("/login"))]')" '["notoken",true]'
check "ログインの期限切れ: stderr に何も出さない" "$(wc -c <"$tmp/err" | tr -d ' ')" "0"
cache bb $((NOW - 600))
run usage --json --refresh
check "ログインの期限切れと控え: 控えの値を出し、理由は /login が要る" \
    "$(doc 0 '.accounts[] | select(.name == "bb") | [.status, (.reason | test("/login"))]') $(calls)" '["cached",true] 0'
run usage
check "ログインの期限切れ: cam usage の行も /login を案内する" "$(grep -c 'bb .*/login' "$tmp/out")" "1"

#    Claude Code がログインの期限切れを書いた後（loginEnded、トークンは空、expiresAt は 0）も、/login が要ると出す
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
printf '{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0,"refreshTokenExpiresAt":%s,"loginEnded":"time_limit"}}\n' \
    "$(( (NOW - 3600) * 1000 ))" >"$CAM_TEST_KEYCHAIN/bb"
run usage --json --refresh
check "loginEnded: 対象にせず、理由は /login が要る" \
    "$(calls) $(doc 0 '.refresh_targets') $(doc 0 '.accounts[] | select(.name == "bb") | [.status, (.reason | test("/login"))]')" '0 [] ["notoken",true]'

# 10. 更新はできたが取り直しが 429 でも、止めずに2件目を出す
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 429
run usage --json --refresh
check "取り直しが 429: 1回走らせ、2件出して終了コード 0" "$(calls) $(docs) $(rc)" "1 2 0"
check "取り直しが 429: bb は対象から外れる（期限切れではなくなった）" "$(acct 1 bb) $(doc 1 '.refresh_targets')" '["limited",null] []'

# 11. claude が PATH に無ければ走らせず、理由を出す。試した時刻は残さない
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
run_noclaude usage --json --refresh
check "claude が無い: 理由を stderr に出す" "$(err_lines '^cam: .*cam refresh bb.*走らせなかった.*claude が見つからない')" "1"
check "claude が無い: 試した時刻（refresh-at）を残さない" "$([[ -e "$HOME/.cam/refresh-at/bb" ]] && echo left || echo none)" "none"
check "claude が無い: 2件出し、bb は元のまま、終了コード 0" "$(docs) $(acct 1 bb) $(rc)" '2 ["notoken",null] 0'

# 12. cam usage --json は読むだけ。対象を refresh_targets に出し、更新は走らせない
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
run usage --json
check "--json だけ: 更新しない" "$(calls)" "0"
check "--json だけ: JSON は1件で、対象は bb、refreshing は空" "$(docs) $(doc 0 '[.refresh_targets, .refreshing]')" '1 [["bb"],[]]'
check "--json だけ: API は aa を1回だけ" "$(api_calls)" "aa:1 "
check "--json だけ: stderr に何も出さない" "$(wc -c <"$tmp/err" | tr -d ' ')" "0"
run usage
check "cam usage: 更新しない" "$(calls)" "0"

# 13. --refresh は --json と一緒でなければ断る
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
run usage --refresh
check "--refresh だけ: 断って終了コード 1、更新しない" "$(rc) $(calls) $(err_lines 'json と一緒に使います')" "1 0 1"

# 14. CAM_TEST_USAGE（使用率だけを差し替える。menubar/preview.sh が使う）と --refresh は一緒に使えない。
#     Keychain と claude は差し替わらないので、更新まで進むと本物に触るため
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW - 60)); api bb 10.0
echo "bb notoken - - 0 0 0 expired" >"$tmp/rows"
export CAM_TEST_USAGE="$tmp/rows"
run usage --json --refresh
check "CAM_TEST_USAGE と --refresh: 断って終了コード 1、更新しない" "$(rc) $(calls) $(wc -c <"$tmp/out" | tr -d ' ')" "1 0 0"
run usage --json
check "CAM_TEST_USAGE と --json: 対象を出す" "$(doc 0 '.refresh_targets')" '["bb"]'
unset CAM_TEST_USAGE

exit $fail
