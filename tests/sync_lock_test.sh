#!/bin/bash
# cam sync の同期のロック（~/.cam/.sync.lock）と、書き込みの重なりの回帰テスト（issue #54・#55・#56・#77）。
# HOME を一時ディレクトリに替えて動かすので、本物の設定には触らない。
# 2つの cam の並びは、formal/tla/gate/gatecmd（find・mkdir・rmdir・mktemp・chmod・mv・rm の前で合図を待つ偽物）で決め打ちにする。
# 使い方: tests/sync_lock_test.sh   （失敗があれば終了コード 1）
#   SYNC_LOCK_TEST_CAM で別の版の cam を渡せる（直す前の cam で落ちることを確かめるとき）
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CAM="${SYNC_LOCK_TEST_CAM:-$ROOT/cam}"
GATECMD="$ROOT/formal/tla/gate/gatecmd"
[[ -x "$GATECMD" ]] || { echo "FAIL $GATECMD が無い"; exit 1; }
fail=0
tmp=$(mktemp -d); tmp=$(cd "$tmp" && pwd -P)
bg=()
trap 'for p in ${bg[@]+"${bg[@]}"}; do kill "$p" 2>/dev/null; done; rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
P="$HOME/.cam/profiles"
LOCK="$HOME/.cam/.sync.lock"
mkdir -p "$HOME/.claude" "$P/ceo" "$P/cto" "$tmp/gatebin"
for c in find mkdir rmdir mktemp chmod mv rm; do ln -s "$GATECMD" "$tmp/gatebin/$c"; done

ok() { echo "ok   $1"; }
ng() { echo "FAIL $1"; [[ -n "${2:-}" ]] && echo "     $2"; fail=1; }
check() { if [[ "$2" == "$3" ]]; then ok "$1"; else ng "$1" "want: $3 / got: $2"; fi; }
reset() {
    rm -rf "$LOCK" "$HOME/.cam/.sync.break"
    printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"}},"projects":{}}' >"$HOME/.claude.json"
    printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"}}}' >"$P/ceo/.claude.json"
    printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"},"b":{"type":"http","url":"https://b"}}}' >"$P/cto/.claude.json"
    printf '%s\n' '["a"]' >"$HOME/.cam/mcp-distributed.json"
}
old() { touch -t "$(date -v-5M +%Y%m%d%H%M.%S)" "$1"; }
keys() { jq -c '.mcpServers | keys' "$1"; }

# 1. 止まった cam（pid のプロセスが無い）のロックは、新しくても待たずに消して取る
reset
sleep 0 & dead=$!; wait "$dead"
mkdir "$LOCK"; echo "$dead" >"$LOCK/pid"
start=$(date +%s)
"$CAM" sync ceo >/dev/null 2>&1; rc=$?
took=$(( $(date +%s) - start ))
check "止まった cam のロック: 終了コード 0" "$rc" 0
[[ $took -lt 3 ]] && ok "止まった cam のロック: 5秒待たずに取る（${took} 秒）" || ng "止まった cam のロック: 5秒待たずに取る" "${took} 秒"
check "止まった cam のロック: ロックを取れたので b を大元へ取り込む" "$(keys "$HOME/.claude.json")" '["a","b"]'
[[ -e "$LOCK" ]] && ng "止まった cam のロック: 同期のあとにロックを残さない" || ok "止まった cam のロック: 同期のあとにロックを残さない"

# 2. 生きている cam のロックは、1分より古くても消さない。取れないまま進んでも、プロファイルで足した MCP は消さない（#54）
reset
sleep 60 & alive=$!; bg+=("$alive")
mkdir "$LOCK"; echo "$alive" >"$LOCK/pid"; old "$LOCK"
"$CAM" sync ceo >/dev/null 2>&1; rc=$?
check "生きている cam の古いロック: 終了コード 0" "$rc" 0
check "生きている cam の古いロック: 消さない" "$(cat "$LOCK/pid" 2>/dev/null)" "$alive"
check "生きている cam の古いロック: cto の b は残る" "$(keys "$P/cto/.claude.json")" '["a","b"]'
check "生きている cam の古いロック: 大元の MCP は ceo に配る" "$(keys "$P/ceo/.claude.json")" '["a"]'
kill "$alive" 2>/dev/null; wait "$alive" 2>/dev/null

# 3. 台帳にある名前（大元から消した MCP）は、ロックを取れなくても今までどおりプロファイルから消す
reset
printf '%s\n' '["a","b"]' >"$HOME/.cam/mcp-distributed.json"
mkdir "$LOCK"   # pid の無い新しいロック（mkdir した直後の cam）は消さない
"$CAM" sync ceo >/dev/null 2>&1
check "取れないとき: 台帳にある b は cto から消す" "$(keys "$P/cto/.claude.json")" '["a"]'
[[ -d "$LOCK" ]] && ok "pid の無い新しいロックは消さない" || ng "pid の無い新しいロックは消さない"

# 4. 古いロックを2つの cam が同時に古いと見ても、先に消して取り直した cam のロックを、後の cam は消さない（S10）。
#    A と B がどちらも古いと見る → B が消す役（.sync.break）を取って消し、ロックを取る → A が消す役を取る。
#    A は消す役の中で読み直し、B が生きているので消さない。A は B が手放した後に取る。
reset
mkdir "$LOCK"; old "$LOCK"
G="$tmp/gate4"; mkdir -p "$G"
w() { local k="$1"; shift; printf '%s\n' "$@" >"$G/wait.$k"; }
w B.find.1 done.A.find.1           # 2つとも古いと見る
w A.mkdir.1 done.B.mkdir.2         # A の消す役の mkdir は、B がロックを取った後
w B.rmdir.3 done.A.rmdir.1         # B は、A が消す役を手放すまでロックを持つ（#77 より前の cam の解放）
w B.mv.1 done.A.rmdir.1            # 同じ（#77 で直した cam の解放は mv "$lock" …）
run() { local id="$1"; shift; ( export GATE_DIR="$G" GATE_ID="$id" GATE_MATCH="$HOME/.cam/.sync" PATH="$tmp/gatebin:$PATH"; "$CAM" "$@" >"$G/out.$id" 2>&1; echo $? >"$G/rc.$id" ); }
run A sync ceo & run B sync cto & wait
log=$(sort -n "$G/log")
grep -q timeout <<<"$log" && ng "S10: 決めた順に進む（待ちの打ち切りなし）" "$(grep timeout <<<"$log")" || ok "S10: 決めた順に進む（待ちの打ち切りなし）"
check "S10: 終了コード A B" "$(cat "$G/rc.A") $(cat "$G/rc.B")" "0 0"
# 持っている区間: ロックの mkdir の成功から、その cam がロックの名前を手放す（rmdir "$lock" か mv "$lock" …）のが終わるまで。
# 出すのは「同時に持った数の最大」と「持ち主以外がロックの名前を rmdir・mv した回数」
holders() {
    awk -v lock="$LOCK" '
        $2 == "end" { split($3, k, "."); id = k[1]; name = k[2] }
        $2 == "start" { split($3, k, "."); path[$3] = $4 }
        $2 == "end" && path[$3] == lock && name == "mkdir" && $4 == "rc=0" { held[id] = 1; n = 0; for (x in held) n += held[x]; if (n > m) m = n }
        $2 == "end" && path[$3] == lock && (name == "rmdir" || name == "mv") { if (held[id]) held[id] = 0; else for (x in held) if (held[x] && x != id) hit = 1 }
        END { print (m + 0) " " (hit + 0) }'
}
bad=$(holders <<<"$log")
check "S10: 同時にロックを持った数の最大、持ち主以外がロックを消した回数" "$bad" "1 0"
grep -q '^[0-9.]* end A.find.2 ' <<<"$log" && ng "S10: A は消す役の中で、生きている B のロックを古いと見ない" "A が pid の無いロックとして読み直した" \
    || ok "S10: A は消す役の中で、生きている B のロックを古いと見ない"
check "S10: ロックは最後に残らない" "$([[ -e "$LOCK" ]] && echo あり || echo なし)" なし

# 7. ロックを手放す途中で1分を超えて止まっても、ほかの cam は消さない（#77）。
#    #77 より前の cam は pid を消してから rmdir したので、その間に B が古いロックとして消して取り、A の rmdir が B の空のロックを
#    消した。B は持っているつもりのまま、C も取れた。合図は、A が名前を手放す行（rmdir "$lock" か mv "$lock" …）の前で止め、
#    ロックの mtime を5分前に戻してから B を走らせる。B は mkdir の直後（pid を書く前）で、A が手放して C が mkdir するまで待つ
reset
G="$tmp/gate7"; mkdir -p "$G"
w() { local k="$1"; shift; printf '%s\n' "$@" >"$G/wait.$k"; }
w A.rmdir.1 done.B.mkdir.1
w A.mv.1 done.B.mkdir.1
printf '%s\n' "done.A.rmdir.1|done.A.mv.1" done.C.mkdir.1 >"$G/after.B.mkdir.1"
run() { local id="$1"; shift; ( export GATE_DIR="$G" GATE_ID="$id" GATE_MATCH="$LOCK" PATH="$tmp/gatebin:$PATH"; "$CAM" "$@" >"$G/out.$id" 2>&1; echo $? >"$G/rc.$id" ); }
seen() { local f IFS='|' i; for ((i = 0; i < 200; i++)); do for f in $1; do [[ -e "$G/$f" ]] && return 0; done; sleep 0.05; done; return 1; }
run A sync ceo &
if seen "start.A.rmdir.1|start.A.mv.1" && [[ -d "$LOCK" ]]; then
    old "$LOCK"
    run B sync cto &
    seen "done.A.rmdir.1|done.A.mv.1" || ng "#77: A が名前を手放した"
    run C sync ceo &
    wait
    log=$(sort -n "$G/log")
    grep -q timeout <<<"$log" && ng "#77: 決めた順に進む（待ちの打ち切りなし）" "$(grep timeout <<<"$log")" || ok "#77: 決めた順に進む（待ちの打ち切りなし）"
    check "#77: 終了コード A B C" "$(cat "$G/rc.A") $(cat "$G/rc.B") $(cat "$G/rc.C")" "0 0 0"
    check "#77: 同時にロックを持った数の最大、持ち主以外がロックを消した回数" "$(holders <<<"$log")" "1 0"
    check "#77: ロックも手放したロックの残りも、最後に残らない" "$(ls -a "$HOME/.cam" | grep -c '^\.sync\.lock')" 0
else
    wait
    ng "#77: A が名前を手放す行に、ロックを持ったまま来た"
fi

# 8. pid を読んでから kill -0 までの間に、持ち主が手放して終わり、別の cam が取り直したロックを、古いとみなさない（#77 の TLC）。
#    sync_lock_stale は bash の組み込み（$(<…) と kill）だけで読むので、合図では止められない。cam から関数を取り出し、
#    kill を「呼ばれた時点でロックを別の cam のものに替えて、失敗を返す」関数に差し替えて呼ぶ
reset
fn=$(awk '/^sync_lock_stale\(\) \{/ {p=1} p {print} p && /^}/ {exit}' "$CAM")
if [[ -z "$fn" ]]; then
    ng "読み直し: cam から sync_lock_stale を取り出せない"
else
    mkdir "$LOCK"; echo 11111 >"$LOCK/pid"
    r=$( eval "$fn"
         kill() { echo 22222 >"$LOCK/pid"; return 1; }   # 読んだ 11111 は終わり、22222 の cam が取り直した
         if sync_lock_stale "$LOCK"; then echo 古い; else echo 古くない; fi )
    check "読み直し: kill -0 の間にロックが替わったら、古いとみなさない" "$r" 古くない
    rm -rf "$LOCK"; mkdir "$LOCK"; echo 11111 >"$LOCK/pid"
    r=$( eval "$fn"
         kill() { return 1; }   # 11111 は終わっていて、ロックはそのまま
         if sync_lock_stale "$LOCK"; then echo 古い; else echo 古くない; fi )
    check "読み直し: 止まった cam のロックがそのままなら、古いとみなす" "$r" 古い
fi

# 5. 書き込みの重なり（#56）: cam が ceo の .claude.json を読んでから置き換えるまでに別のプロセスが書いても、その値は消えない
reset
"$CAM" sync ceo >/dev/null 2>&1
jq '.mcpServers.c = {"type":"http","url":"https://c"}' "$HOME/.claude.json" >"$tmp/x" && /bin/mv "$tmp/x" "$HOME/.claude.json"
G="$tmp/gate5"; mkdir -p "$G"
printf '%s\n' writer.done >"$G/wait.A.chmod.1"
( export GATE_DIR="$G" GATE_ID=A GATE_MATCH="$P/ceo/.claude.json.cam." PATH="$tmp/gatebin:$PATH"; "$CAM" sync cto >"$G/out.A" 2>&1; echo $? >"$G/rc.A" ) &
for ((i = 0; i < 200; i++)); do [[ -e "$G/start.A.chmod.1" ]] && break; sleep 0.05; done
jq '.numStartups = 7 | .mcpServers.added = {"type":"http","url":"https://added"}' "$P/ceo/.claude.json" >"$tmp/y" && /bin/mv "$tmp/y" "$P/ceo/.claude.json"
: >"$G/writer.done"
wait
check "重なり: 終了コード" "$(cat "$G/rc.A")" 0
check "重なり: 別のプロセスの書いた値が残り、cam の写す MCP（b、c）も入る" \
    "$(jq -c '[.numStartups, (.mcpServers | keys)]' "$P/ceo/.claude.json")" '[7,["a","added","b","c"]]'
check "重なり: 一時ファイルを残さない" "$(ls "$P/ceo" | grep -c '\.cam\.')" 0

# 6. 重なったファイルに共通の項目を当てられなかったときは、控えを書かない。書くと、次の同期で当てられなかったファイルの
#    古い値を「変えたもの」とみなし、全部に写してしまう。cto で変えた theme は、次の同期で全部にそろう
overlap_theme() {  # overlap_theme <書き手が ceo に書く jq の式>
    reset
    "$CAM" sync ceo >/dev/null 2>&1
    jq '.theme = "light"' "$P/cto/.claude.json" >"$tmp/z" && /bin/mv "$tmp/z" "$P/cto/.claude.json"
    G="$tmp/gate6.$RANDOM"; mkdir -p "$G"
    printf '%s\n' writer.done >"$G/wait.A.chmod.1"
    ( export GATE_DIR="$G" GATE_ID=A GATE_MATCH="$P/ceo/.claude.json.cam." PATH="$tmp/gatebin:$PATH"; "$CAM" sync cto >"$G/out.A" 2>&1; echo $? >"$G/rc.A" ) &
    for ((i = 0; i < 200; i++)); do [[ -e "$G/start.A.chmod.1" ]] && break; sleep 0.05; done
    [[ -e "$G/start.A.chmod.1" ]] || ng "共通の項目の重なり: cam が ceo の書き込みに来た"
    jq "$1" "$P/ceo/.claude.json" >"$tmp/y" && /bin/mv "$tmp/y" "$P/ceo/.claude.json"
    : >"$G/writer.done"
    wait
    "$CAM" sync ceo >/dev/null 2>&1
}
overlap_theme '.numStartups = 7'
check "共通の項目の重なり: cto で変えた theme が、次の同期で大元・ceo・cto にそろう" \
    "$(jq -r '.theme' "$HOME/.claude.json") $(jq -r '.theme' "$P/ceo/.claude.json") $(jq -r '.theme' "$P/cto/.claude.json")" "light light light"
check "共通の項目の重なり: 書き手の値が残る" "$(jq -r '.numStartups' "$P/ceo/.claude.json")" 7
# 書き手も theme を変えたときは、どちらが勝つかは変更時刻で決まる。3つが同じ値にそろい、元の値（無い）に戻らないことだけを見る
overlap_theme '.numStartups = 7 | .theme = "dark"'
t=$(jq -r '.theme' "$HOME/.claude.json")
check "共通の項目の重なり（書き手も theme を変える）: 3つが同じ値にそろい、無い状態に戻らない" \
    "$(jq -r '.theme' "$P/ceo/.claude.json") $(jq -r '.theme' "$P/cto/.claude.json") $([[ "$t" == light || "$t" == dark ]] && echo 新しい値 || echo "$t")" "$t $t 新しい値"


# 9. ロックを取った後で cam が止まっても（ここでは ceo の .claude.json を書けずに die する）、ロックを残さない（#64）。
#    前の版は残し、次の同期が古いロックとして消すまで（pid が無ければ1分）ロック無しで進む条件になった
reset
chmod 555 "$P/ceo"
"$CAM" sync cto >"$tmp/out9" 2>&1; rc=$?
chmod 755 "$P/ceo"
check "止まった同期: 終了コード 1（ceo を書けない）" "$rc" 1
grep -q 'を書けませんでした' "$tmp/out9" && ok "止まった同期: ceo を書けずに止まった" || ng "止まった同期: ceo を書けずに止まった" "$(head -3 "$tmp/out9")"
[[ -e "$LOCK" ]] && ng "止まった同期: ロックを残さない" "$(ls -la "$LOCK" 2>&1 | head -3)" || ok "止まった同期: ロックを残さない"
check "止まった同期: 解放の途中の名前（.sync.lock.rel.*）も残さない" "$(ls "$HOME/.cam" | grep -c '^\.sync\.lock\.rel\.')" 0

exit $fail
