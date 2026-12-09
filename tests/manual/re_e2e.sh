#!/bin/bash
# cam re の本物の端末での通し確認（issue #40）。Claude Code を本当に起動するので、既定の試験（tests/*.sh）には入れない。
# cam re を変えたときに、手で1回走らせる。tests/re_test.sh は偽のプロセス表で試すので、Claude Code が hook を呼ぶ順番
# （起動時の SessionStart が ~/.claude/sessions/<pid>.json より先に走る、#36）はこの通し確認でしか見られない。
#
# 切り離した tmux（専用のソケット）の中で、次の4つを確かめる。
#   1. cam auto で開いて1通送り、閉じてから cam re で、同じ ID と同じ権限の指定で再開する
#   2. 同じ端末で claude -p /usage を走らせても、記録が増えない（/usage はモデルに聞かないローカルのコマンド）。
#      起動するアカウントを1つにするため、cam auto が選んだアカウントの起動用コマンド（~/.cam/bin/<名前>）で走らせる
#   3. 別の端末（tmux の別の窓。tty もシェルも違う）では cam re が断り、終了コードが 1 になる
#   4. cam re の hook（# cam-re）が会話に何も差し込まない（会話のファイルに残る hook の出力が空）
#
# 使うもの: 本物の ~/.claude、~/.cam、Keychain、使用率の API。起動するアカウントは cam auto が選ぶ1つだけ。
# モデルに送るのは、1回の通しで1通だけ（確認1の最初のメッセージ）。再開したセッションでは何も送らずに閉じる。
# hook が書く記録（~/.cam/re/<tty>）は、~/.cam/bin/cam（ふつうは本体の checkout の cam）の re --record が書く。
# CAM に別の cam を渡すと、cam auto と cam re だけをその cam で走らせる。hook はそのまま ~/.cam/bin/cam を呼ぶ。
#
# 使い方: tests/manual/re_e2e.sh
#   環境変数: CAM（既定 ~/.cam/bin/cam）、PERM（既定 "--permission-mode acceptEdits"）、
#             WORK（起動するフォルダ。既定 ~/Documents/cam/artifacts/re-e2e/work）、
#             ART（証拠の置き場。既定 ~/Documents/cam/artifacts/re-e2e/<時刻>）
# 終了コード: 0 = 4つとも通った、1 = どれかが落ちた、2 = 前提が足りず中断した
# 途中で落ちても、くり返し走らせない。1回走らせるたびに1通送るため。証拠のディレクトリを読んで原因を見る。
set -u
CAM="${CAM:-$HOME/.cam/bin/cam}"
PERM="${PERM:---permission-mode acceptEdits}"
STAMP=$(date +%Y%m%d-%H%M%S)
ART="${ART:-$HOME/Documents/cam/artifacts/re-e2e/$STAMP}"
WORK="${WORK:-$HOME/Documents/cam/artifacts/re-e2e/work}"
SOCK="cam-re-e2e-$$"
MSG="Reply with only the word: ok"
fail=0
results=()

log() { echo "$(date '+%H:%M:%S') $*" | tee -a "$ART/log.txt"; }
abort() { log "中断: $*"; exit 2; }
result() {  # result <ok|FAIL> <説明>
    results+=("$1 $2")
    log "$1 $2"
    [[ "$1" == ok ]] || fail=1
}
tm() { tmux -L "$SOCK" "$@"; }
cleanup() {
    # 消すのは、この台本が立てた専用のソケットの tmux だけ
    tm kill-server 2>/dev/null || true
}
trap cleanup EXIT

# judge4 <会話のファイル> <確認1の記録> <証拠のディレクトリ>: 確認4の判定。
# Claude Code（2.1.340 で確認）は、hook の出力を会話のファイルに attachment（hook_success、hook_additional_context）で残す。
# 出力の無い hook は残さない（出力が {} の別の hook は content が空で残る）。cam re の hook は出力を捨てるので、
# 残らないか、残っても content と stdout が空なら、何も差し込んでいない。hook が動いたことは、確認1の記録で別に確かめる。
# 記録の中身（shell_start などの項目）が、どの hook の出力にも入っていないことも見る。
judge4() {
    local tr="$1" rec="$2" out="$3" ran n bad leak
    ran=$(jq -r '.id // empty' "$rec" 2>/dev/null)
    jq -c 'select(.type == "attachment" and ((.attachment.command // "") | tostring | test("# cam-re")))
           | .attachment | {type, hookName, content, stdout, stderr, exitCode}' "$tr" >"$out/hook_attachments.jsonl" 2>/dev/null
    n=$(wc -l <"$out/hook_attachments.jsonl" | tr -d ' ')
    bad=$(jq -c 'select(((.content // "") | tostring) != "" or ((.stdout // "") | tostring) != "")' "$out/hook_attachments.jsonl" | wc -l | tr -d ' ')
    leak=$(jq -c 'select(.type == "attachment") | .attachment
                  | select(([.content, .stdout] | tostring) | test("shell_start|\\.cam/re/"))' "$tr" 2>/dev/null | wc -l | tr -d ' ')
    jq -c 'select(.type == "attachment") | .attachment | select(.type | test("^hook_")) | {type, hookName, empty: ((.content // "") == "")}' \
        "$tr" >"$out/hook_outputs.jsonl" 2>/dev/null
    if [[ -n "$ran" && "$bad" == 0 && "$leak" == 0 ]]; then
        result ok "4. cam re の hook は会話に何も差し込まない（hook は動いて ${ran} を記録した。会話のファイルにある cam re の hook の出力は ${n} 件で、空でないものは0件。記録の中身が入った hook の出力も0件）"
    elif [[ -z "$ran" ]]; then
        result FAIL "4. hook が動いた記録が無く、確かめられない"
    else
        result FAIL "4. cam re の hook の出力が会話に入った（空でない出力 ${bad} 件、記録の中身が入った出力 ${leak} 件）"
    fi
}

# 判定だけをやり直す: tests/manual/re_e2e.sh --judge4 <前の証拠のディレクトリ>（claude は起動しない）
if [[ "${1:-}" == --judge4 ]]; then
    [[ -f "${2:-}/transcript.jsonl" && -f "$2/record1.json" ]] || { echo "使い方: $0 --judge4 <証拠のディレクトリ>"; exit 2; }
    ART="$2"
    judge4 "$2/transcript.jsonl" "$2/record1.json" "$2"
    exit $fail
fi

# ---- 前提 ----
mkdir -p "$ART" "$WORK" || exit 2
command -v tmux >/dev/null || abort "tmux がありません"
command -v jq >/dev/null || abort "jq がありません"
command -v claude >/dev/null || abort "claude がありません"
[[ -x "$CAM" ]] || abort "cam がありません: $CAM"
[[ -x "$HOME/.cam/bin/cam" ]] || abort "hook が呼ぶ ~/.cam/bin/cam がありません"
# hook が入っていなければ、入れずに中断する（settings.json は本人のもの）
jq -e '[.hooks.SessionStart[]?.hooks[]?.command? // empty | strings | select(test("# cam-re$"))] | length > 0' \
    "$HOME/.claude/settings.json" >/dev/null 2>&1 \
    || abort "cam re の hook が ~/.claude/settings.json にありません。cam re --install-hook で入れてから走らせてください"
{
    echo "cam: $CAM -> $(readlink "$CAM" 2>/dev/null || echo "$CAM")"
    echo "hook の cam: $(readlink "$HOME/.cam/bin/cam" 2>/dev/null || echo "$HOME/.cam/bin/cam")"
    echo "claude: $(command -v claude) $(claude --version 2>/dev/null)"
    echo "tmux: $(tmux -V)"
    echo "権限の指定: $PERM"
    echo "フォルダ: $WORK"
} >"$ART/env.txt"
cat "$ART/env.txt" | tee -a "$ART/log.txt"

# pane_shell <窓>: その窓のシェルの pid
pane_shell() { tm display-message -p -t "e2e:$1" '#{pane_pid}'; }
pane_tty() { tm display-message -p -t "e2e:$1" '#{pane_tty}'; }
# child_claude <シェルの pid>: シェルの子の claude の pid（無ければ空）
child_claude() { ps -axo pid=,ppid=,comm= | awk -v p="$1" '$2 == p { n = split($3, a, "/"); if (a[n] == "claude") { print $1; exit } }'; }
capture() { tm capture-pane -p -t "e2e:$1" -S -200 >"$ART/$2.pane.txt" 2>/dev/null || true; }
# wait_for <秒> <説明> <コマンド...>: コマンドが成功するまで0.5秒おきに待つ
wait_for() {
    local limit=$(( $1 * 2 )) desc="$2" i=0
    shift 2
    while ! "$@"; do
        i=$((i + 1))
        [[ $i -ge $limit ]] && { log "時間切れ: $desc"; return 1; }
        sleep 0.5
    done
}
send_line() {  # send_line <窓> <文>: 文を打って、1秒おいて Enter を押す
    tm send-keys -t "e2e:$1" -l "$2"
    sleep 1
    tm send-keys -t "e2e:$1" Enter
}
# 端末の記録（~/.cam/re/<tty の名前>）のうち、そのシェルのものの行数と最後の行
records_of() { jq -c -R --argjson s "$2" 'fromjson? | select(.shell == $s)' "$HOME/.cam/re/$1" 2>/dev/null; }
count_records() { records_of "$1" "$2" | wc -l | tr -d ' '; }
# more_records <tty> <シェルの pid> <前の件数>: 記録が前の件数より増えたか（wait_for は引数を1回しか評価しないので関数にする）
more_records() { [[ "$(count_records "$1" "$2")" -gt "$3" ]]; }
has_assistant() { [[ -f "$1" ]] && jq -e 'select(.type == "assistant")' "$1" >/dev/null 2>&1; }
gone() { ! kill -0 "$1" 2>/dev/null; }
pane_has() { tm capture-pane -p -t "e2e:$1" -S -50 | grep -q -- "$2"; }
claude_up() { CL=$(child_claude "$1"); [[ -n "$CL" ]]; }

# ---- tmux を立てる（窓 a と b。b は確認3の別の端末） ----
# この台本を Claude Code の中から走らせると、CLAUDECODE、CLAUDE_PID、CLAUDE_CONFIG_DIR などが環境に入っている。
# 中の claude と hook に渡ると判定が変わる（hook は CLAUDE_PID を claude の pid として読む）ので、シェルは最小の環境で立てる
SHELL_CMD="env -i HOME='$HOME' USER='${USER:-}' LOGNAME='${LOGNAME:-}' PATH='$PATH' TERM=xterm-256color LANG='${LANG:-en_US.UTF-8}' SHELL=/bin/bash PS1='e2e\$ ' bash --norc --noprofile -i"
tm -f /dev/null new-session -d -s e2e -n a -x 200 -y 50 -c "$WORK" "$SHELL_CMD" || abort "tmux を立てられません"
tm new-window -d -t e2e -n b -c "$WORK" "$SHELL_CMD"
sleep 1
SH_A=$(pane_shell a); TTY_A=$(pane_tty a); TTY_A=${TTY_A#/dev/}
SH_B=$(pane_shell b); TTY_B=$(pane_tty b); TTY_B=${TTY_B#/dev/}
log "窓 a: シェル ${SH_A}、${TTY_A}。窓 b: シェル ${SH_B}、$TTY_B"
[[ "$TTY_A" != "$TTY_B" ]] || abort "2つの窓の tty が同じ"

# ---- 確認1: cam auto で開いて1通送り、閉じてから cam re で再開する ----
before=$(count_records "$TTY_A" "$SH_A")
send_line a "\"$CAM\" auto $PERM"
CL=""
wait_for 60 "cam auto の claude が起動する" claude_up "$SH_A" || { capture a start; abort "claude が起動しません（$ART/start.pane.txt）"; }
CL1=$CL
log "claude（cam auto）: pid ${CL1}、引数: $(ps -o args= -p "$CL1")"
ps -o args= -p "$CL1" >"$ART/claude1.args.txt"
ps eww -o command= -p "$CL1" | tr ' ' '\n' | grep '^CLAUDE_CONFIG_DIR=' >"$ART/claude1.config_dir.txt" || echo "CLAUDE_CONFIG_DIR=（~/.claude）" >"$ART/claude1.config_dir.txt"
log "アカウント: $(cat "$ART/claude1.config_dir.txt")"
wait_for 20 "hook が記録を足す" more_records "$TTY_A" "$SH_A" "$before" \
    || { capture a start; abort "hook が記録を足しません（#36 の形）。$ART/start.pane.txt"; }
rec1=$(records_of "$TTY_A" "$SH_A" | tail -1)
echo "$rec1" >"$ART/record1.json"
ID=$(jq -r .id <<<"$rec1"); TR=$(jq -r .transcript <<<"$rec1"); PERM1=$(jq -c .perm <<<"$rec1")
log "記録: ID ${ID}、権限 $PERM1"
# 入力の欄が出るまで少し待ってから、1通だけ送る
sleep 5
capture a ready
send_line a "$MSG"
log "1通送った: $MSG"
wait_for 120 "返事が会話に保存される" has_assistant "$TR" || { capture a reply; abort "返事が保存されません（$ART/reply.pane.txt）"; }
sleep 2
capture a reply
send_line a "/exit"
wait_for 30 "claude（cam auto）が終わる" gone "$CL1" || { capture a exit1; abort "/exit で終わりません"; }
capture a exit1
n_after_open=$(count_records "$TTY_A" "$SH_A")

send_line a "\"$CAM\" re"
CL=""
wait_for 60 "cam re の claude が起動する" claude_up "$SH_A" || { capture a re; abort "cam re で claude が起動しません（$ART/re.pane.txt）"; }
CL2=$CL
args2=$(ps -o args= -p "$CL2")
echo "$args2" >"$ART/claude2.args.txt"
log "claude（cam re）: pid ${CL2}、引数: $args2"
wait_for 20 "再開の hook が記録を足す" more_records "$TTY_A" "$SH_A" "$n_after_open" || true
rec2=$(records_of "$TTY_A" "$SH_A" | tail -1)
echo "$rec2" >"$ART/record2.json"
sleep 5
capture a re
send_line a "/exit"
wait_for 30 "claude（cam re）が終わる" gone "$CL2" || { capture a exit2; abort "再開したセッションが /exit で終わりません"; }
capture a exit2
want_perm=$(jq -r '.[]' <<<"$PERM1" | paste -sd' ' -)
ok1=1
[[ " $args2 " == *" --resume $ID "* ]] || { ok1=0; log "  --resume $ID がありません"; }
[[ -n "$want_perm" && " $args2 " == *" $want_perm "* ]] || { ok1=0; log "  権限の指定（${want_perm}）がありません"; }
[[ "$want_perm" == "$PERM" ]] || { ok1=0; log "  記録の権限の指定（${want_perm}）が、起動した指定（${PERM}）と違います"; }
# 再開した後の SessionStart の記録は参考に残す（--resume で ID が変わるかは Claude Code の版による）
log "  （参考）再開した後の記録: $rec2"
# 再開したセッションに、最初の1通の会話が入っているか（会話のファイルが同じで、返事が残っている）
[[ "$(jq -r .transcript <<<"$rec2" 2>/dev/null)" == "$TR" ]] && log "  （参考）再開した後も会話のファイルは同じ: $TR"
grep -q "セッション $ID を再開します（権限の指定: ${want_perm}）" "$ART/re.pane.txt" "$ART/exit2.pane.txt" 2>/dev/null \
    || log "  （参考）起動の前の行は Claude Code が画面を消すので、画面に残らないことがある"
if [[ $ok1 == 1 ]]; then result ok "1. cam re が同じ ID（${ID}）と同じ権限の指定（${want_perm}）で再開した"
else result FAIL "1. cam re の再開（引数: ${args2}）"; fi

# ---- 確認2: 同じ端末で claude -p /usage を走らせても記録が増えない ----
n2=$(count_records "$TTY_A" "$SH_A")
lines2=$(wc -l <"$HOME/.cam/re/$TTY_A" | tr -d ' ')
# 確認1で起動した claude の CLAUDE_CONFIG_DIR の末尾がアカウントの名前。無ければ（~/.claude のコマンド）素の claude を使う
ACC=$(sed -n 's|^CLAUDE_CONFIG_DIR=.*/profiles/||p' "$ART/claude1.config_dir.txt")
PCMD=claude
[[ -n "$ACC" && -x "$HOME/.cam/bin/$ACC" ]] && PCMD="$HOME/.cam/bin/$ACC"
log "確認2で走らせる: $PCMD -p /usage"
send_line a "\"$PCMD\" -p /usage >/dev/null 2>&1; echo \"p-rc=\$?\""
wait_for 90 "claude -p が終わる" pane_has a 'p-rc=[0-9]' || { capture a p; abort "claude -p が終わりません"; }
sleep 1
capture a p
prc=$(grep -o 'p-rc=[0-9][0-9]*' "$ART/p.pane.txt" | tail -1)
if [[ "$prc" != p-rc=0 ]]; then
    # claude -p が起動で落ちていると、記録が増えないのは当たり前で、確かめたことにならない
    result FAIL "2. claude -p /usage が終了コード 0 で終わらなかった（${prc}）"
elif [[ "$(count_records "$TTY_A" "$SH_A")" == "$n2" && "$(wc -l <"$HOME/.cam/re/$TTY_A" | tr -d ' ')" == "$lines2" ]]; then
    result ok "2. 同じ端末の claude -p /usage（${PCMD##*/}、終了コード 0）では記録が増えない（${n2} 件のまま）"
else
    result FAIL "2. claude -p で記録が増えた（$n2 → $(count_records "$TTY_A" "$SH_A")）"
fi

# ---- 確認3: 別の端末では断り、終了コードが 1 ----
send_line b "\"$CAM\" re; echo \"re-rc=\$?\""
if wait_for 30 "別の端末の cam re が終わる" pane_has b 're-rc=[0-9]'; then
    capture b other
    rc3=$(grep -o 're-rc=[0-9][0-9]*' "$ART/other.pane.txt" | tail -1)
    if [[ "$rc3" == re-rc=1 ]] && grep -q "記録がありません" "$ART/other.pane.txt"; then
        result ok "3. 別の端末（${TTY_B}）では cam re が断り、終了コード 1"
    else
        result FAIL "3. 別の端末の cam re（${rc3}）"
    fi
else
    # 断らずに claude を起動した。何も送らずに止める
    capture b other
    c3=$(child_claude "$SH_B")
    [[ -n "$c3" ]] && kill "$c3" 2>/dev/null
    result FAIL "3. 別の端末で cam re が断らずに起動した（pid ${c3:-?}）"
fi

# ---- 確認4: hook が会話に何も差し込まない ----
judge4 "$TR" "$ART/record1.json" "$ART"

cp "$TR" "$ART/transcript.jsonl" 2>/dev/null || true
{
    echo "== tests/manual/re_e2e.sh（${STAMP}）"
    cat "$ART/env.txt"
    echo "アカウント: $(cat "$ART/claude1.config_dir.txt")"
    echo "送ったメッセージ: 1通（${MSG}）"
    printf '%s\n' "${results[@]}"
} >"$ART/summary.txt"
cat "$ART/summary.txt"
echo "証拠: $ART"
exit $fail
