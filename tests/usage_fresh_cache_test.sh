#!/bin/bash
# cam usage と cam auto が、直前に取った使用率の控えを API の代わりに返す試験（issue #51）。
# 控え（~/.cam/usage-cache/<名前>）の取った時刻が CAM_USAGE_FRESH_SECONDS（既定60）秒以内なら、
# そのコマンドは Keychain も使用率の API も呼ばない。--refresh は控えを飛ばして取り直し、その値で控えを書く。
# HOME を一時ディレクトリに替え、Keychain は CAM_TEST_KEYCHAIN、API は CAM_TEST_API（コマンドごとのファイル）で差し替える。
# API を呼んだ回数は CAM_TEST_API_LOG で数える。起動用コマンドは名前を出すだけの偽物にする。
# 本物の claude・Keychain・API・起動用コマンドには触らない。走らせる前に、HOME が一時ディレクトリで、
# command -v claude が偽物を指し、~/.cam/bin が全部偽物であることを確かめ、違えば中断する。
# usage_row は CAM_TEST_NOW を読まず本物の時刻を使うので、控えの時刻は試験の中で date +%s から作る。
# 境目ちょうどの秒は走る時間でずれるので、境目の両側は余裕をとった秒数で試す。
# 使い方: tests/usage_fresh_cache_test.sh   （失敗があれば終了コード 1、中断は 2）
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
unset CAM_USAGE_FRESH_SECONDS CAM_TEST_USAGE CAM_TEST_NOW
FAKE="$tmp/fakebin"
MARK="# cam-test-fake"
mkdir -p "$FAKE"
export PATH="$FAKE:$PATH"
NOW=$(date +%s)

# 偽の claude。呼ばれたら印を残す（この試験では呼ばれないはず）
cat >"$FAKE/claude" <<EOF
#!/bin/bash
# cam-test-fake-claude
echo called >>"$tmp/claude-called"
echo '{"type":"result","subtype":"success","num_turns":0}'
EOF
chmod +x "$FAKE/claude"
# cam auto は新しいセッションに --session-id と --name を足す（tests/auto_name_test.sh）。出力が決まるよう、
# uuidgen を偽物にし、cam auto は決まったフォルダ（$tmp/w）で走らせる
printf '#!/bin/sh\necho 00000000-0000-4000-8000-000000000000\n' >"$FAKE/uuidgen"
chmod +x "$FAKE/uuidgen"
mkdir -p "$tmp/w"

guard() {
    local f
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ "$(command -v claude)" == "$FAKE/claude" ]] || { echo "中断: claude が偽物を指していない: $(command -v claude)"; exit 2; }
    grep -qx '# cam-test-fake-claude' "$(command -v claude)" || { echo "中断: 偽の claude の目印が無い"; exit 2; }
    for f in "$HOME/.cam/bin"/*; do
        [[ -x "$f" ]] && grep -qx "$MARK" "$f" || { echo "中断: 偽物ではないコマンドがある: $f"; exit 2; }
    done
}

# setup <名前...> : コマンドとプロファイルを作り直す。トークンは1時間後まで有効
setup() {
    local n
    rm -rf "$HOME" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API" "$tmp/claude-called"
    mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API"
    : >"$CAM_TEST_PS"
    for n in "$@"; do
        mkdir -p "$HOME/.cam/profiles/$n"
        printf '#!/bin/sh\n%s\necho "launched %s $*"\n' "$MARK" "$n" >"$HOME/.cam/bin/$n"
        chmod +x "$HOME/.cam/bin/$n"
        key "$n" $((NOW + 3600))
    done
}
# key <名前> <expiresAt の秒> : Keychain の代わりのファイルを置く
key() {
    printf '{"claudeAiOauth":{"accessToken":"at","refreshToken":"r","expiresAt":%s,"refreshTokenExpiresAt":%s}}\n' \
        "$(( $2 * 1000 ))" "$(( (NOW + 86400) * 1000 ))" >"$CAM_TEST_KEYCHAIN/$1"
}
# api <名前> <5時間枠の使用率> : API が 200 で返す本文を置く（7日枠 10%、リセットは 2030 年）
api() {
    printf '%s\n%s' "{\"five_hour\":{\"utilization\":$2,\"resets_at\":\"2030-01-01T00:00:00+00:00\"},\"seven_day\":{\"utilization\":10.0,\"resets_at\":\"2030-01-05T00:00:00+00:00\"}}" 200 >"$CAM_TEST_API/$1"
}
# cache <名前> <取った時刻の何秒前> [5時間枠の使用率] [5時間枠のリセット] : 状態 ok で書いた形（7列）の控えを置く
cache() {
    mkdir -p "$HOME/.cam/usage-cache"
    echo "${3:-30.0} 10.0 ${4:-1893456000} 1893801600 $(( $(date +%s) - $2 )) - 0" >"$HOME/.cam/usage-cache/$1"
}
check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}
# run <cam の引数...> : 標準出力を $tmp/out、標準エラーを $tmp/err、終了コードを $tmp/rc に残す。API の記録は毎回空にする
run() {
    guard
    : >"$CAM_TEST_API_LOG"
    "$CAM" "$@" </dev/null >"$tmp/out" 2>"$tmp/err"
    echo $? >"$tmp/rc"
}
api_calls() { sort "$CAM_TEST_API_LOG" 2>/dev/null | uniq -c | awk '{printf "%s:%s ", $2, $1}'; }
doc() { jq -sc ".[$1] | $2" "$tmp/out" 2>/dev/null; }  # doc <何件目（0 から）> <jq の式>
# acct <名前> : 1件目の JSON のそのコマンドの status、5時間枠の使用率（切り捨て）、from_cache
acct() { doc 0 ".accounts[] | select(.name == \"$1\") | [.status, (.five_hour | if . == null then null else floor end), .from_cache]"; }
cache_of() { cat "$HOME/.cam/usage-cache/$1" 2>/dev/null; }
rc() { cat "$tmp/rc"; }

# 1. 続けて2回 cam usage --json を呼ぶ。1回目は API を呼んで控えを書き、2回目は控えから返して API を呼ばない
setup aa bb
api aa 10.0; api bb 20.0
run usage --json
check "1回目: API を各コマンド1回呼ぶ" "$(api_calls)" "aa:1 bb:1 "
check "1回目: 取った値は from_cache が false" "$(acct aa)" '["ok",10,false]'
at1=$(awk '{print $5}' "$HOME/.cam/usage-cache/aa")
api aa 50.0; api bb 60.0
run usage --json
check "2回目（60秒以内）: API を呼ばない" "$(api_calls)" ""
check "2回目: 控えの値を状態 ok、from_cache true で返す" "$(acct aa) $(acct bb)" '["ok",10,true] ["ok",20,true]'
check "2回目: as_of は控えを取った時刻" "$(doc 0 '.accounts[] | select(.name == "aa") | .as_of')" "$at1"
check "2回目: 控えを書き直さない（取った時刻が延びない）" "$(awk '{print $5}' "$HOME/.cam/usage-cache/aa")" "$at1"
check "2回目: best は控えの値で選ぶ" "$(doc 0 '[.best, .choice]')" '["aa","normal"]'

# 2. 人に見せる cam usage は、控えから返した行に何秒前の値かを出す
run usage
check "cam usage: API を呼ばない" "$(api_calls)" ""
check "cam usage: 控えの行に「秒前に取った値」と出す" "$(grep -c '^  aa .*※ [0-9][0-9]*秒前に取った値' "$tmp/out") $(grep -c '^  bb .*※ [0-9][0-9]*秒前に取った値' "$tmp/out")" "1 1"
check "cam usage: 取り直し方を1行出す" "$(grep -c 'CAM_USAGE_FRESH_SECONDS=0 cam usage' "$tmp/out")" "1"
check "cam usage: cam auto の行は控えの値で選ぶ" "$(grep '^cam auto: ' "$tmp/out")" "cam auto: aa"

# 3. cam auto も控えから返し、API を呼ばずに起動する
(cd "$tmp/w" && run auto)
check "cam auto: API を呼ばずに aa で起動する" "$(api_calls)|$(cat "$tmp/out")|$(rc)" \
    "|launched aa --session-id 00000000-0000-4000-8000-000000000000 --name w-00000000|0"

# 4. --refresh は控えを飛ばして取り直し、取り直した値で控えを書く
run usage --json --refresh
check "--refresh: 60秒以内の控えがあっても API を呼ぶ" "$(api_calls)" "aa:1 bb:1 "
check "--refresh: 取り直した値を from_cache false で返す" "$(acct aa)" '["ok",50,false]'
check "--refresh: 取り直した値で控えを書く" "$(awk '{print $1}' "$HOME/.cam/usage-cache/aa")" "50.0"
check "--refresh: claude は呼ばない" "$(cat "$tmp/claude-called" 2>/dev/null)" ""

# 5. 60秒を過ぎた控えは使わず API を呼ぶ。60秒以内（30秒前）は呼ばない
setup aa
api aa 10.0
cache aa 90
run usage --json
check "90秒前の控え: API を呼ぶ" "$(api_calls)" "aa:1 "
check "90秒前の控え: 取った値を返す" "$(acct aa)" '["ok",10,false]'
cache aa 30
run usage --json
check "30秒前の控え: API を呼ばない" "$(api_calls)" ""
check "30秒前の控え: 控えの値を返す" "$(acct aa)" '["ok",30,true]'

# 6. CAM_USAGE_FRESH_SECONDS で時間を変えられる。0 なら控えを使わない。数字でなければ既定の60秒
cache aa 200
CAM_USAGE_FRESH_SECONDS=300 run usage --json
check "CAM_USAGE_FRESH_SECONDS=300、200秒前: API を呼ばない" "$(api_calls)" ""
cache aa 400
CAM_USAGE_FRESH_SECONDS=300 run usage --json
check "CAM_USAGE_FRESH_SECONDS=300、400秒前: API を呼ぶ" "$(api_calls)" "aa:1 "
cache aa 5
CAM_USAGE_FRESH_SECONDS=0 run usage --json
check "CAM_USAGE_FRESH_SECONDS=0、5秒前: API を呼ぶ" "$(api_calls)" "aa:1 "
cache aa 30
CAM_USAGE_FRESH_SECONDS=abc run usage --json
check "CAM_USAGE_FRESH_SECONDS=abc、30秒前: 既定の60秒で API を呼ばない" "$(api_calls)" ""
cache aa 90
CAM_USAGE_FRESH_SECONDS=abc run usage --json
check "CAM_USAGE_FRESH_SECONDS=abc、90秒前: 既定の60秒で API を呼ぶ" "$(api_calls)" "aa:1 "

# 7. 控えから返すときは Keychain も読まない（Keychain の代わりのファイルが無くても ok で返す）
rm -f "$CAM_TEST_KEYCHAIN/aa"
cache aa 10
run usage --json
check "Keychain が読めなくても60秒以内の控えを ok で返す" "$(api_calls)|$(acct aa)" '|["ok",30,true]'
key aa $((NOW + 3600))

# 8. 時計が戻った（控えの取った時刻が今より先）ときは控えを使わず API を呼び、今の時刻で控えを書き直す
cache aa -100
run usage --json
check "時計が戻った: API を呼ぶ" "$(api_calls)" "aa:1 "
check "時計が戻った: 控えの時刻を今に書き直す" "$(( $(awk '{print $5}' "$HOME/.cam/usage-cache/aa") <= $(date +%s) ))" "1"

# 9. 壊れた控え、前の版の5列の控え、列の多い控えは使わず API を呼び、取れた値で書き直す
echo "garbage" >"$HOME/.cam/usage-cache/aa"
run usage --json
check "壊れた控え: API を呼ぶ" "$(api_calls)" "aa:1 "
check "壊れた控え: 取れた値で書き直す" "$(awk '{print NF, $1}' "$HOME/.cam/usage-cache/aa")" "7 10.0"
echo "30.0 10.0 1893456000 1893801600 $(date +%s)" >"$HOME/.cam/usage-cache/aa"
run usage --json
check "5列の控え: API を呼ぶ" "$(api_calls)" "aa:1 "
echo "30.0 10.0 1893456000 1893801600 $(date +%s) - 0 x" >"$HOME/.cam/usage-cache/aa"
run usage --json
check "列の多い控え: API を呼ぶ" "$(api_calls)" "aa:1 "
: >"$HOME/.cam/usage-cache/aa"
run usage --json
check "空の控え: API を呼ぶ" "$(api_calls)" "aa:1 "

# 10. 控えのリセット時刻を過ぎた枠があれば、60秒以内でも取り直す（100% の枠が戻った直後に「使えない」と出さない）
cache aa 10 100.0 $(( $(date +%s) - 5 ))
run usage --json
check "リセット時刻を過ぎた控え: API を呼ぶ" "$(api_calls)" "aa:1 "
check "リセット時刻を過ぎた控え: 取った値を返す" "$(acct aa)" '["ok",10,false]'

# 11. 書きかけの一時ファイル（.aa.XXXXXX）は控えとして読まない
rm -f "$HOME/.cam/usage-cache/aa"
echo "30.0 10.0 1893456000 1893801600 $(date +%s) - 0" >"$HOME/.cam/usage-cache/.aa.tmp123"
run usage --json
check "書きかけの一時ファイルだけ: API を呼ぶ" "$(api_calls)" "aa:1 "

exit $fail
