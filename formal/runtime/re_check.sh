#!/bin/bash
# E3: cam re は、動いているセッションと、別のシェルが同じ tty を使い回した記録を開かない。本物の cam re を網羅して走らせる有界検査。
# 端末 ttys001 にシェル（pid 100、開始 T0）がいて、その子（pid 300）として cam re を打つ。記録のファイルに古い S1 と新しい S2 の2件を置く。
# 記録ごとの軸: シェルとの対応（同じ・shell の pid が違う・shell の開始時刻が違う）× 会話の保存（あり・なし）
#   × 動いているか（無い・sessions のファイルと pid が生きていて開始時刻も同じ・procStart が空で pid が生きている・
#     sessions のファイルはあるが pid が死んでいる・pid が別のプロセスに使い回されている・
#     claude の pid は生きているが sessions のファイルが無い）。(3×2×6)^2 = 1296 通り。
# 期待値（oracle）: シェルの pid と開始時刻が合う記録を新しい順に見て、会話の保存されたいちばん新しいものを選ぶ。
#   選んだものが「動いている」（sessions のファイルがあり、pid が生きていて、procStart が空か開始時刻と同じ）なら起動しない。
#   最後の変種（sessions のファイルが無い）は cam から見えないので、cam の定義では動いていないものとして起動する。数をログに残す。
# cam re の最後の cam auto → ~/.cam/bin/aa は、引数を出すだけの偽物。使用率は CAM_TEST_USAGE。
# 使い方: formal/runtime/re_check.sh   （失敗があれば 1、中断は 2）
LOG=/Users/konaito/Documents/cam/artifacts/issue-49/runtime/re_check.log
source "$(dirname "$0")/lib.sh"
: >"$LOG"
export CAM_TEST_PROCS="$tmp/procs"
export CAM_TEST_USAGE="$tmp/usage"
S1=11111111-1111-4111-8111-111111111111
S2=22222222-2222-4222-8222-222222222222
T0="Wed Dec  2 01:00:00 2026"; T1="Wed Dec  2 01:00:05 2026"; T9="Wed Dec  2 09:00:00 2026"
WORK="$tmp/work"

proc() { echo "$1|$2|$3|$4|$5" >>"$CAM_TEST_PROCS"; }
# put <ID> <claude の pid> <対応> <会話> <動き>
put() {
    local id="$1" pid="$2" link="$3" talk="$4" run="$5" shell=100 start="$T0"
    case "$link" in shell) shell=101 ;; start) start="$T9" ;; esac
    jq -cn --arg id "$id" --arg cwd "$WORK" --arg tr "$HOME/.claude/projects/-w/$id.jsonl" --argjson shell "$shell" \
        --arg start "$start" --argjson claude "$pid" \
        '{at: 1, id: $id, cwd: $cwd, transcript: $tr, shell: $shell, shell_start: $start, claude: $claude, perm: []}' >>"$HOME/.cam/re/ttys001"
    [[ "$talk" == yes ]] && echo '{"type":"user"}' >"$HOME/.claude/projects/-w/$id.jsonl"
    case "$run" in
        live) proc "$pid" "$shell" ttys001 "$T1" claude; sess "$pid" "$id" "$T1" ;;
        nostart) proc "$pid" "$shell" ttys001 "$T1" claude; sess "$pid" "$id" "" ;;
        dead) sess "$pid" "$id" "$T1" ;;
        reused) proc "$pid" 1 ttys009 "$T9" "something else"; sess "$pid" "$id" "$T1" ;;
        invisible) proc "$pid" "$shell" ttys001 "$T1" claude ;;
    esac
}
sess() {
    if [[ -n "$3" ]]; then
        jq -cn --argjson p "$1" --arg id "$2" --arg s "$3" '{pid: $p, sessionId: $id, procStart: $s, kind: "interactive", entrypoint: "cli"}'
    else
        jq -cn --argjson p "$1" --arg id "$2" '{pid: $p, sessionId: $id, kind: "interactive", entrypoint: "cli"}'
    fi >"$HOME/.claude/sessions/$1.json"
}

links=(same shell start); talks=(yes no); runs=(none live nostart dead reused invisible)
n=0; launched_n=0; invisible_launch=0
for l1 in "${links[@]}"; do for t1 in "${talks[@]}"; do for r1 in "${runs[@]}"; do
for l2 in "${links[@]}"; do for t2 in "${talks[@]}"; do for r2 in "${runs[@]}"; do
    n=$((n + 1))
    rm -rf "$HOME" "$WORK"
    mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles" "$HOME/.cam/re" "$HOME/.claude/sessions" "$HOME/.claude/projects/-w" "$WORK"
    printf '#!/bin/sh\n%s\necho "launched aa $*"\n' "$MARK" >"$HOME/.cam/bin/aa"; chmod +x "$HOME/.cam/bin/aa"
    echo "aa ok 10.0 10.0 1893456000 1893801600 $(date +%s)" >"$CAM_TEST_USAGE"
    : >"$CAM_TEST_PROCS"
    proc 100 1 ttys001 "$T0" -zsh
    proc 300 100 ttys001 "$T9" "bash cam re"
    put "$S1" 201 "$l1" "$t1" "$r1"
    put "$S2" 202 "$l2" "$t2" "$r2"
    # oracle
    want=""; pick=""; pickrun=""
    for c in "S2 $l2 $t2 $r2" "S1 $l1 $t1 $r1"; do
        read -r s l t r <<<"$c"
        [[ "$l" == same && "$t" == yes ]] || continue
        pick=$s; pickrun=$r; break
    done
    if [[ -n "$pick" && "$pickrun" != live && "$pickrun" != nostart ]]; then
        if [[ $pick == S1 ]]; then want="launched aa --resume $S1"; else want="launched aa --resume $S2"; fi
    fi
    guard fake
    (cd "$WORK" && CAM_TEST_PID=300 "$CAM" re >"$tmp/out" 2>"$tmp/err"); rc=$?
    got=$(grep '^launched' "$tmp/out")
    id="S1=$l1/$t1/$r1 S2=$l2/$t2/$r2"
    check "E3 起動の有無と再開する ID $id" "$got" "$want"
    # 安全の性質そのもの: 開いた ID の記録は同じシェルのもので、動いていない
    if [[ -n "$got" ]]; then
        launched_n=$((launched_n + 1))
        gid=${got##* }; if [[ $gid == "$S1" ]]; then gl=$l1; gr=$r1; else gl=$l2; gr=$r2; fi
        check "E3 開いた記録は同じシェルのもの $id" "$gl" "same"
        check "E3 開いた記録は動いていない $id" "$([[ $gr == live || $gr == nostart ]] && echo running || echo idle)" "idle"
        [[ $gr == invisible ]] && invisible_launch=$((invisible_launch + 1))
    else
        check "E3 起動しないときは終了コード 1 $id" "$rc" "1"
    fi
done; done; done; done; done; done
echo "通り: ${n}（起動した通り: ${launched_n}、うち claude の pid は生きているが sessions のファイルが無いもの: ${invisible_launch}）" | tee -a "$LOG"
[[ $launched_n -gt 0 && $launched_n -lt $n ]] || { echo "中断: 起動した通りか、起動しなかった通りが無い"; exit 2; }
finish re_check
