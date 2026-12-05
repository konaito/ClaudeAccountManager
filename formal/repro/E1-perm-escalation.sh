#!/bin/bash
# E1 の反例の再現（issue #49）。cam re が、元のセッションに無かった --dangerously-skip-permissions を付けて再開する。
# claude を `claude --debug-file "/tmp/x --dangerously-skip-permissions"` のように、値の中に空白とオプションの文字を
# 含めて起動すると、ps の表示は引数を空白でつなぐので `claude --debug-file /tmp/x --dangerously-skip-permissions` になる。
# perm_of_args は --debug-file の値を1語だけ飛ばし、次の語を権限の指定として拾う。
# HOME は一時ディレクトリ、プロセスの表は CAM_TEST_PROCS、使用率は CAM_TEST_USAGE、起動用コマンドは引数を出すだけの偽物。
# 本物の claude・Keychain・API には触らない。tests/re_test.sh と同じ組み方。
# 使い方: formal/repro/E1-perm-escalation.sh   （反例が出れば終了コード 1、直れば 0、中断は 2）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/../.." && pwd)/cam}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
export HOME="$tmp/home"
export CAM_TEST_PROCS="$tmp/procs" CAM_TEST_USAGE="$tmp/usage"
FAKE="$tmp/fakebin"; MARK="# cam-test-fake"
mkdir -p "$FAKE" "$HOME/.cam/bin" "$HOME/.cam/profiles" "$HOME/.claude/sessions" "$HOME/.claude/projects/-w" "$tmp/work"
export PATH="$FAKE:$PATH"
printf '#!/bin/bash\n# cam-test-fake-claude\necho called >>"%s"\n' "$tmp/claude-called" >"$FAKE/claude"; chmod +x "$FAKE/claude"
printf '#!/bin/sh\n%s\necho "launched aa $*"\n' "$MARK" >"$HOME/.cam/bin/aa"; chmod +x "$HOME/.cam/bin/aa"
[[ "$(command -v claude)" == "$FAKE/claude" ]] || { echo "中断: claude が偽物を指していない"; exit 2; }
case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない"; exit 2 ;; esac

# 1. ps が引数の区切りを残さないことを、本物のプロセスで見る（python を sleep させ、同じ形の引数を渡す）
python3 -c 'import time; time.sleep(3)' --debug-file "/tmp/x --dangerously-skip-permissions" &
p=$!; sleep 0.3
shown=$(ps -ww -o args= -p "$p"); kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
echo "ps の表示: $shown"
args="claude ${shown#*-c import time; time.sleep(3) }"
echo "記録に渡す形: $args"

# 2. その claude（pid 200）がシェル 100 から起動して SessionStart の hook が記録し、会話を保存して閉じた
S1=11111111-1111-4111-8111-111111111111
T0="Wed Dec  2 01:00:00 2026"; T1="Wed Dec  2 01:00:05 2026"; T9="Wed Dec  2 09:00:00 2026"
echo "aa ok 10.0 10.0 1893456000 1893801600 $(date +%s)" >"$CAM_TEST_USAGE"
{ echo "100|1|ttys001|$T0|-zsh"; echo "300|100|ttys001|$T9|bash cam re"; echo "200|100|ttys001|$T1|$args"; } >"$CAM_TEST_PROCS"
printf '{"pid":200,"sessionId":"%s","cwd":"%s","kind":"interactive","procStart":"%s","entrypoint":"cli"}\n' "$S1" "$tmp/work" "$T1" \
    >"$HOME/.claude/sessions/200.json"
printf '{"session_id":"%s","transcript_path":"%s","cwd":"%s","hook_event_name":"SessionStart","source":"startup"}\n' \
    "$S1" "$HOME/.claude/projects/-w/$S1.jsonl" "$tmp/work" | CAM_TEST_CLAUDE_PID=200 "$CAM" re --record
echo '{"type":"user"}' >"$HOME/.claude/projects/-w/$S1.jsonl"
grep -v '^200|' "$CAM_TEST_PROCS" >"$tmp/p" && mv "$tmp/p" "$CAM_TEST_PROCS"
echo "記録: $(cat "$HOME/.cam/re/ttys001")"

# 3. 同じ端末で cam re を打つ
out=$(cd "$tmp/work" && CAM_TEST_PID=300 "$CAM" re 2>"$tmp/err")
echo "cam re の標準エラー: $(cat "$tmp/err")"
echo "起動用コマンドが受けた引数: $out"
[[ ! -f "$tmp/claude-called" ]] || { echo "中断: 偽の claude が呼ばれた"; exit 2; }
if [[ "$out" == *--dangerously-skip-permissions* ]]; then
    echo "FAIL 元のセッションは --dangerously-skip-permissions を付けていない（--debug-file の値の一部）のに、cam re が付けて再開した"
    exit 1
fi
echo "ok   cam re は元のセッションに無い権限の指定を付けない"
exit 0
