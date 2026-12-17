#!/bin/bash
# CamBar（メニューバーのアプリ）が cam を呼ぶところの試験（issue #32、#37）。
# CamBar --poll は、メニューバーに何も出さず、アプリと同じ1回ぶんの読み取り（Cam.poll）を走らせる確かめ用の入口。
# 画面の状態は --display on|off|asleep で渡すので、本物の画面は見ないし、消しもしない。
# HOME を一時ディレクトリに替え、CAM_BIN でこのリポジトリの cam を指し、Keychain は CAM_TEST_KEYCHAIN、
# API は CAM_TEST_API、動いている claude の一覧は CAM_TEST_PS で差し替える。
# 偽の claude は $HOME/.local/bin/claude に置く。CamBar は cam に渡す PATH を自分で決める（--print-path で出る）ので、
# 走らせる前に、その PATH で command -v claude が偽物を指すことを確かめ、違えば中断する。
# 本物の claude・Keychain・API・~/.cam・動いている CamBar には触らない。
# 使い方: tests/cambar_poll_test.sh   （失敗があれば終了コード 1、中断は 2。先に swift build する）
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CAM="$ROOT/cam"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

(cd "$ROOT/menubar" && swift build -q) || { echo "中断: swift build が失敗した"; exit 2; }
BIN="$(cd "$ROOT/menubar" && swift build --show-bin-path)/CamBar"
[[ -x "$BIN" ]] || { echo "中断: CamBar が無い: $BIN"; exit 2; }

export HOME="$tmp/home"
export CAM_BIN="$CAM"
export CAM_TEST_KEYCHAIN="$tmp/keychain"
export CAM_TEST_API="$tmp/api"
export CAM_TEST_API_LOG="$tmp/api-log"
export CAM_TEST_PS="$tmp/ps"
CALLS="$tmp/calls"
MARK="# cam-test-fake"
NOW=$(date +%s)
HOLD='PreventUserIdleSystemSleep named: "CamBar: refreshing expired tokens'

# 偽の claude を $HOME/.local/bin に置く。呼ばれた名前を $CALLS/<回数>/name に残し、CamBar が
# アイドルスリープを止めているか（pmset -g assertions に CamBar の行があるか）を hold に残す。
# CamBar は、cam が出した1件目を読んでからスリープ止めを立てる。cam はその後に claude を起動するので、
# 起動から1秒まで待って見る（本物の claude が更新を送るのは、起動の約0.7秒後。#23 の実測）。
# $tmp/mode が extend なら、Keychain の代わりのファイルの expiresAt を今から8時間後にする。
fake_claude() {
    mkdir -p "$HOME/.local/bin"
    cat >"$HOME/.local/bin/claude" <<EOF
#!/bin/bash
# cam-test-fake-claude
n=\$(( \$(ls "$CALLS" 2>/dev/null | wc -l) + 1 ))
d="$CALLS/\$n"; mkdir -p "\$d"
name=\${CLAUDE_CONFIG_DIR##*/}
echo "\$name" >"\$d/name"
hold=0
for i in 1 2 3 4 5 6 7 8 9 10; do
    hold=\$(pmset -g assertions | grep -c '$HOLD')
    [[ "\$hold" != 0 ]] && break
    /bin/sleep 0.1
done
echo "\$hold \$i" >"\$d/hold"
f="$tmp/keychain/\$name"
case "\$(cat "$tmp/mode")" in
    extend) jq -c --argjson e "\$(( (\$(date +%s) + 8 * 3600) * 1000 ))" '.claudeAiOauth.expiresAt = \$e' "\$f" >"\$f.t" && mv "\$f.t" "\$f" ;;
esac
echo '{"type":"result","subtype":"success","num_turns":0}'
EOF
    chmod +x "$HOME/.local/bin/claude"
}

# CamBar が cam に渡す PATH で見つかる claude（無ければ空）
claude_seen_by_cambar() {
    local p
    p=$("$BIN" --print-path) || { echo "中断: CamBar --print-path が失敗した" >&2; exit 2; }
    env PATH="$p" /bin/bash -c 'command -v claude'
}

# guard <claude が偽物を指すはずなら fake、見つからないはずなら none>
guard() {
    local f seen
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    case "$CAM_BIN" in "$CAM"|"$tmp"/*) ;; *) echo "中断: CAM_BIN がこのリポジトリの cam でも一時ファイルでもない: $CAM_BIN"; exit 2 ;; esac
    seen=$(claude_seen_by_cambar)
    if [[ "$1" == fake ]]; then
        [[ "$seen" == "$HOME/.local/bin/claude" ]] || { echo "中断: CamBar の PATH で claude が偽物を指していない: $seen"; exit 2; }
        grep -qx '# cam-test-fake-claude' "$seen" || { echo "中断: 偽の claude の目印が無い"; exit 2; }
    else
        [[ -z "$seen" ]] || { echo "中断: CamBar の PATH で claude が見つかる: $seen"; exit 2; }
    fi
    for f in "$HOME/.cam/bin"/*; do
        [[ -x "$f" ]] && grep -qx "$MARK" "$f" || { echo "中断: 偽物ではないコマンドがある: $f"; exit 2; }
    done
}

# setup <名前...> : コマンドとプロファイルと偽の claude を作り直す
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
    fake_claude
}
key() {  # key <名前> <expiresAt の秒> : Keychain の代わりのファイルを置く
    printf '{"claudeAiOauth":{"accessToken":"at","refreshToken":"old","expiresAt":%s,"refreshTokenExpiresAt":%s}}\n' \
        "$(( $2 * 1000 ))" "$(( (NOW + 86400) * 1000 ))" >"$CAM_TEST_KEYCHAIN/$1"
}
api() {  # api <名前> <5時間枠の使用率> : API が 200 で返す本文を置く
    printf '%s\n%s' "{\"five_hour\":{\"utilization\":$2,\"resets_at\":\"2030-01-01T00:00:00+00:00\"},\"seven_day\":{\"utilization\":10.0,\"resets_at\":\"2030-01-05T00:00:00+00:00\"}}" 200 >"$CAM_TEST_API/$1"
}
check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}
calls() { ls "$CALLS" | wc -l | tr -d ' '; }
called() { local d; for d in $(ls "$CALLS" | sort -n); do cat "$CALLS/$d/name"; done | tr '\n' ' '; }
# poll <on|off|asleep> [fake|none] : CamBar --poll を走らせ、標準出力を $tmp/out、標準エラーを $tmp/err、終了コードを $tmp/rc に残す
poll() {
    guard "${2:-fake}"
    : >"$CAM_TEST_API_LOG"
    "$BIN" --poll --display "$1" >"$tmp/out" 2>"$tmp/err" </dev/null
    echo $? >"$tmp/rc"
}
out_line() { sed -n "$1p" "$tmp/out"; }
out_lines() { wc -l <"$tmp/out" | tr -d ' '; }
err_lines() { grep -c "$1" "$tmp/err"; }
api_calls() { sort "$CAM_TEST_API_LOG" 2>/dev/null | uniq -c | awk '{printf "%s:%s ", $2, $1}'; }
rc() { cat "$tmp/rc"; }
STAMP='^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9] '

# aa は期限内で 5h 95%。bb は期限切れで控えが無い（更新の対象）
scene() {
    setup aa bb
    key aa $((NOW + 3600)); api aa 95.0
    key bb $((NOW - 60)); api bb 10.0
}

# 1. 画面がついていて対象がある: 今の値を先に受け取り、bb を更新し、取り直した値を受け取る。
#    claude は CamBar が渡す PATH（~/.local/bin を足したもの）で見つかる
scene
poll on
check "ついている: 1件目は今の値で、bb は更新中" "$(out_line 1)" "usage best=aa refreshing=bb targets=bb accounts=aa:ok:95,bb:notoken:-"
check "ついている: 2件目は取り直した値" "$(out_line 2)" "usage best=bb refreshing= targets= accounts=aa:ok:95,bb:ok:10"
check "ついている: 受け取るのは2件" "$(out_lines) $(rc)" "2 0"
check "ついている: CamBar の PATH で claude が見つかり、bb を1回更新する" "$(calls) $(called)" "1 bb "
check "ついている: claude が走っている間、アイドルスリープを止めている" "$(cut -d' ' -f1 "$CALLS/1/hold")" "1"
echo "     （スリープ止めが見えたのは、claude の起動から $(cut -d' ' -f2 "$CALLS/1/hold") 回目の確認）"
check "ついている: 終わったらスリープ止めを外している" "$(pmset -g assertions | grep -c "$HOLD")" "0"
check "ついている: 更新を試したことを時刻と生の値つきで残す" \
    "$(err_lines "${STAMP}期限切れのトークンの更新を試す（対象: bb。ついている画面 1 枚、.*スリープの通知 なし）")" "1"
check "ついている: cam の更新の結果を時刻つきで残す" "$(err_lines "${STAMP}cam: .*cam refresh bb.*更新した")" "1"
check "ついている: API は1回ずつ" "$(api_calls)" "aa:1 bb:1 "

# 2. 画面が消えていて対象がある: 読むだけにし、更新は走らせず、飛ばしたことを1行残す
scene
poll off
check "消えている: 受け取るのは今の値の1件" "$(out_lines) $(out_line 1)" "1 usage best=aa refreshing= targets=bb accounts=aa:ok:95,bb:notoken:-"
check "消えている: 更新を走らせない" "$(calls) $([[ -e "$HOME/.cam/refresh-at/bb" ]] && echo left || echo none)" "0 none"
check "消えている: 飛ばしたことを時刻と生の値つきで1行残す" \
    "$(err_lines "${STAMP}画面が消えているので、期限切れのトークンの更新を飛ばした（対象: bb。ついている画面 0 枚、")" "1"
check "消えている: 残すのはその1行だけ" "$(wc -l <"$tmp/err" | tr -d ' ')" "1"

# 3. 画面はついているが、スリープに入る通知の後で、起きた通知がまだ来ていない: 更新を走らせない
scene
poll asleep
check "スリープの通知の後: 更新を走らせない" "$(calls) $(out_lines)" "0 1"
check "スリープの通知の後: 飛ばした行に理由と通知の状態を残す" \
    "$(err_lines "${STAMP}スリープに入った後で、起きた通知がまだ来ていないので、期限切れのトークンの更新を飛ばした（対象: bb。ついている画面 1 枚、.*スリープの通知 あり")" "1"

# 3b. 画面はついていて起きた通知も来たが、そこから PowerWatch.settle（10秒）たっていない: 更新を走らせない（#34）
scene
poll waking
check "起きた直後: 更新を走らせず、1件だけ受け取る" "$(calls) $(out_lines) $([[ -e "$HOME/.cam/refresh-at/bb" ]] && echo left || echo none)" "0 1 none"
check "起きた直後: 飛ばした行に理由と通知の状態を残す" \
    "$(err_lines "${STAMP}起きた通知から 10 秒たっていないので、期限切れのトークンの更新を飛ばした（対象: bb。ついている画面 1 枚、.*スリープの通知 なし（起きた通知から 10 秒たっていない）")" "1"

# 4. 画面がついていて対象が無い: 1件だけ受け取り、API は1回ずつ、ログには何も残さない
setup aa bb
key aa $((NOW + 3600)); api aa 95.0
key bb $((NOW + 3600)); api bb 10.0
poll on
check "対象なし: 1件だけ受け取る" "$(out_lines) $(out_line 1)" "1 usage best=bb refreshing= targets= accounts=aa:ok:95,bb:ok:10"
check "対象なし: 更新を走らせず、API は1回ずつ、ログは空" "$(calls) $(api_calls)$(wc -c <"$tmp/err" | tr -d ' ')" "0 aa:1 bb:1 0"

# 5. 画面が消えていて対象が無い: 飛ばした行は残さない
poll off
check "消えていて対象なし: ログは空" "$(out_lines) $(wc -c <"$tmp/err" | tr -d ' ')" "1 0"

# 6. claude が CamBar の PATH に無い: 走らせず、理由をログに残し、試した時刻は残さない
scene
rm -f "$HOME/.local/bin/claude"
if [[ -n "$(claude_seen_by_cambar)" ]]; then
    echo "skip claude が無いとき（この機械では CamBar の PATH に本物の claude があるので流さない）"
else
    poll on none
    check "claude が無い: 理由をログに残す" "$(err_lines "${STAMP}cam: .*cam refresh bb.*走らせなかった: claude が見つからない")" "1"
    check "claude が無い: 試した時刻を残さず、2件受け取って終了コード 0" \
        "$([[ -e "$HOME/.cam/refresh-at/bb" ]] && echo left || echo none) $(out_lines) $(rc)" "none 2 0"
fi

# 7. --refresh を知らない前の版の cam（このブランチを切った main の d096787）と組んでも、読み取りは今までどおり動く。
#    前の版は --refresh を読み飛ばし、複数行に整形した JSON を1件出す
if git -C "$ROOT" cat-file -e d096787:cam 2>/dev/null; then
    scene
    git -C "$ROOT" show d096787:cam >"$tmp/cam-old"
    chmod +x "$tmp/cam-old"
    CAM_BIN="$tmp/cam-old" poll on
    check "前の版の cam: 1件受け取り、更新は走らず、終了コード 0" \
        "$(out_lines) $(out_line 1) $(calls) $(rc)" "1 usage best=aa refreshing= targets= accounts=aa:ok:95,bb:notoken:- 0 0"
else
    echo "skip 前の版の cam（d096787 がこのリポジトリに無い）"
fi

# 8. CAM_BIN か CAM_TEST_KEYCHAIN が無ければ --poll は断る（本物の cam と Keychain で更新を走らせないため）
scene
env -u CAM_BIN "$BIN" --poll --display on >"$tmp/out" 2>"$tmp/err" </dev/null
check "CAM_BIN なしの --poll: 断って終了コード 2、何も走らせない" "$? $(calls) $(wc -c <"$tmp/out" | tr -d ' ')" "2 0 0"
env -u CAM_TEST_KEYCHAIN "$BIN" --poll --display on >"$tmp/out" 2>"$tmp/err" </dev/null
check "CAM_TEST_KEYCHAIN なしの --poll: 断って終了コード 2、何も走らせない" "$? $(calls) $(wc -c <"$tmp/out" | tr -d ' ')" "2 0 0"

# 9. bb の claude が動いていても、期限切れなら cam が更新する（issue #37）。CamBar の Swift は変えていない。
#    ログ（標準エラー）の行に、動いていた数が「claude が N 個動いていた」と時刻つきで残る
scene
printf '%s\n' \
    "111 claude PATH=/bin CLAUDE_CONFIG_DIR=$HOME/.cam/profiles/bb TERM=x" \
    "112 claude --resume PATH=/bin CLAUDE_CONFIG_DIR=$HOME/.cam/profiles/bb" >"$CAM_TEST_PS"
poll on
check "動いている claude: bb を1回更新し、取り直した値を受け取る" \
    "$(calls) $(called)$(out_line 2)" "1 bb usage best=bb refreshing= targets= accounts=aa:ok:95,bb:ok:10"
check "動いている claude: ログの行に動いていた数を時刻つきで残す" \
    "$(err_lines "${STAMP}cam: .*cam refresh bb.*更新した（期限 .* まで。claude が 2 個動いていた）$")" "1"
check "動いている claude: 「個動いていた」で引けるのはその1行だけ" "$(err_lines '個動いていた')" "1"

# 10. ~/Library/Logs の掃除でログが消されても、同じ場所に開き直して残す（issue #94）。
#     launchd が開いた標準エラーは消されたファイル（リンク数0）を指したままになり、書いた行を誰も読めなかった。
#     標準エラーを開いてから消し、CamBar を起動する。画面が消えている読み取りは、飛ばした行を1行残す
scene
mkdir -p "$HOME/Library/Logs"
LOGF="$HOME/Library/Logs/cam-menubar.err.log"
guard fake
(exec 2>"$LOGF"; rm -f "$LOGF"; exec "$BIN" --poll --display off >"$tmp/out" </dev/null)
check "ログが消された後: 同じ場所に開き直し、飛ばした行を残す" \
    "$(grep -c "${STAMP}画面が消えているので、期限切れのトークンの更新を飛ばした" "$LOGF" 2>/dev/null || echo none)" "1"
check "ログが消された後: 読み取りは続ける" "$(out_lines)" "1"

exit $fail
