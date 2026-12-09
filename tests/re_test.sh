#!/bin/bash
# cam re が、打った端末で最後に閉じたセッションだけを再開することの試験（issue #36）。
# HOME を一時ディレクトリに替え、プロセスの表は CAM_TEST_PROCS（pid|ppid|tty|lstart|args）、
# cam auto の使用率は CAM_TEST_USAGE で差し替える。~/.cam/bin のコマンドは、受けた引数と今のフォルダを出すだけの偽物にする。
# 合否は、偽の起動コマンドが受けた引数（--resume <ID> と権限の指定）で決める。
# 前の版の cam は知らないサブコマンドに使い方を出して 0 で終わるので、終了コードだけでは見分けられない。
# 本物の claude・Keychain・API・起動用コマンド・~/.claude/settings.json には触らない。
# 走らせる前に、HOME が一時ディレクトリで、command -v claude が偽物を指し、~/.cam/bin が全部偽物であることを
# 確かめ、違えば中断する。偽の claude は呼ばれたら印を残し、最後に1回も呼ばれていないことを確かめる。
# 使い方: tests/re_test.sh   （失敗があれば終了コード 1、中断は 2）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/.." && pwd)/cam}"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
export HOME="$tmp/home"
export CAM_TEST_PROCS="$tmp/procs"
export CAM_TEST_USAGE="$tmp/usage"
FAKE="$tmp/fakebin"
MARK="# cam-test-fake"
mkdir -p "$FAKE"
export PATH="$FAKE:$PATH"
printf '#!/bin/bash\n# cam-test-fake-claude\necho called >>"%s"\n' "$tmp/claude-called" >"$FAKE/claude"
chmod +x "$FAKE/claude"

S1=11111111-1111-4111-8111-111111111111
S2=22222222-2222-4222-8222-222222222222
S3=33333333-3333-4333-8333-333333333333
T0="Wed Dec  2 01:00:00 2026"   # シェルの開始時刻
T1="Wed Dec  2 01:00:05 2026"   # claude の開始時刻
T9="Wed Dec  2 09:00:00 2026"   # 別のプロセスの開始時刻

guard() {
    local f
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ "$(command -v claude)" == "$FAKE/claude" ]] || { echo "中断: claude が偽物を指していない: $(command -v claude)"; exit 2; }
    grep -qx '# cam-test-fake-claude' "$(command -v claude)" || { echo "中断: 偽の claude の目印が無い"; exit 2; }
    for f in "$HOME/.cam/bin"/*; do
        [[ -x "$f" ]] && grep -qx "$MARK" "$f" || { echo "中断: 偽物ではないコマンドがある: $f"; exit 2; }
    done
}
check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}

# setup : HOME を作り直す。コマンドは aa の1つで、cam auto はいつも aa を選ぶ。
# 端末 ttys001 にシェル（pid 100）がいて、そこから cam re（pid 300）を打つ形にする
setup() {
    rm -rf "$HOME" "$tmp/work" "$tmp/else"
    mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles" "$HOME/.claude/sessions" "$HOME/.claude/projects/-w" "$tmp/work" "$tmp/else"
    printf '#!/bin/sh\n%s\necho "launched aa $*"\npwd -P\n' "$MARK" >"$HOME/.cam/bin/aa"
    chmod +x "$HOME/.cam/bin/aa"
    echo "aa ok 10.0 10.0 1893456000 1893801600 $(date +%s)" >"$CAM_TEST_USAGE"
    : >"$CAM_TEST_PROCS"
    proc 100 1 ttys001 "$T0" "-zsh"
    proc 300 100 ttys001 "$T9" "bash cam re"
}
proc() { echo "$1|$2|$3|$4|$5" >>"$CAM_TEST_PROCS"; }            # proc <pid> <ppid> <tty> <lstart> <args>
unproc() { grep -v "^$1|" "$CAM_TEST_PROCS" >"$tmp/p.t"; mv "$tmp/p.t" "$CAM_TEST_PROCS"; }
# sess <pid> <ID> [kind] [procStart] [entrypoint] : ~/.claude/sessions/<pid>.json を置く
sess() {
    printf '{"pid":%s,"sessionId":"%s","cwd":"%s","kind":"%s","procStart":"%s","entrypoint":"%s"}\n' \
        "$1" "$2" "$tmp/work" "${3:-interactive}" "${4:-$T1}" "${5-cli}" >"$HOME/.claude/sessions/$1.json"
}
talk() { echo '{"type":"user"}' >"$HOME/.claude/projects/-w/$1.jsonl"; }   # talk <ID> : 会話を保存する
# record <claude の pid> <ID> [cwd] : SessionStart の hook と同じ入力で cam re --record を呼ぶ。
# 出力を $tmp/rec.out、終了コードを $tmp/rec.rc に残す
record() {
    guard
    printf '{"session_id":"%s","transcript_path":"%s","cwd":"%s","hook_event_name":"SessionStart","source":"startup"}\n' \
        "$2" "$HOME/.claude/projects/-w/$2.jsonl" "${3:-$tmp/work}" \
        | CAM_TEST_CLAUDE_PID="$1" "$CAM" re --record >"$tmp/rec.out" 2>&1
    echo $? >"$tmp/rec.rc"
}
# open_session <claude の pid> <ID> <claude の引数> : シェル 100 から claude を起動し、hook が記録した形にする
open_session() {
    proc "$1" 100 ttys001 "$T1" "$3"
    sess "$1" "$2"
    record "$1" "$2"
}
# close_session <claude の pid> : claude が終わり、sessions のファイルも消えた形にする
close_session() { unproc "$1"; rm -f "$HOME/.claude/sessions/$1.json"; }
# run_re [引数] : $tmp/work で、シェル 100 の子（pid 300）として cam re を走らせる
run_re() {
    guard
    (cd "$tmp/work" && CAM_TEST_PID=300 "$CAM" re "$@" >"$tmp/out" 2>"$tmp/err")
    echo $? >"$tmp/rc"
}
launched() { head -1 "$tmp/out"; }
rc() { cat "$tmp/rc"; }
err_has() { grep -c -- "$1" "$tmp/err"; }
records() { cat "$HOME/.cam/re/ttys001" 2>/dev/null | wc -l | tr -d ' '; }

# 1. 閉じたセッションを、起動した時の権限の指定つきで再開する
setup
open_session 200 "$S1" "claude --dangerously-skip-permissions"
check "記録: 何も出さない" "$(cat "$tmp/rec.out")" ""
check "記録: 終了コード 0" "$(cat "$tmp/rec.rc")" "0"
check "記録: 1件残る" "$(records)" "1"
talk "$S1"
close_session 200
run_re
check "再開: 権限の指定と --resume <ID> を渡す" "$(launched)" "launched aa --dangerously-skip-permissions --resume $S1"
check "再開: 終了コードは起動先のもの" "$(rc)" "0"
check "再開: ID を起動の前に出す" "$(err_has "セッション $S1 を再開します")" "1"
check "再開: 足す権限の指定を出す" "$(err_has "権限の指定: --dangerously-skip-permissions")" "1"

# 2. 残りの引数は cam auto にそのまま渡す
run_re --model opus
check "引数: そのまま後ろに渡す" "$(launched)" "launched aa --dangerously-skip-permissions --resume $S1 --model opus"

# 3. 引数に権限の指定があれば、記録の権限は足さない
run_re --permission-mode plan
check "引数の権限: 記録のものは足さない" "$(launched)" "launched aa --resume $S1 --permission-mode plan"
check "引数の権限: そう出す" "$(err_has "権限の指定は引数のもの")" "1"

# 4. セッションを選ぶ引数は断る（--resume が2つになると、出した ID と違うセッションが開く）
for a in --resume -r -c --continue --session-id --fork-session; do
    run_re "$a" x
    check "断る: 引数の $a" "$(rc) $(launched)" "1 "
done

# 5. claude -p は記録を上書きしない（-p も sessions のファイルを書く。kind は interactive で、entrypoint が sdk-cli になる）
setup
open_session 200 "$S1" "claude --dangerously-skip-permissions"
talk "$S1"
close_session 200
proc 210 100 ttys001 "$T9" "claude -p say ok"
sess 210 "$S2" interactive "$T9" sdk-cli
record 210 "$S2"
talk "$S2"
close_session 210
check "-p: 記録は増えない" "$(records)" "1"
run_re
check "-p: 対話のセッションを再開する" "$(launched)" "launched aa --dangerously-skip-permissions --resume $S1"

# 6. kind が interactive で、entrypoint が cli のセッションだけを記録する
setup
proc 200 100 ttys001 "$T1" "claude"
sess 200 "$S1" bg
record 200 "$S1"
check "kind: interactive でなければ記録しない" "$(records)" "0"
sess 200 "$S1" interactive "$T1" ""
record 200 "$S1"
check "entrypoint: 無ければ記録しない" "$(records)" "0"

# 6-2. 起動時の SessionStart は、sessions のファイルが書かれる前に走る。hook が始まった後にファイルが現れても記録する
setup
proc 200 100 ttys001 "$T1" "claude --dangerously-skip-permissions"
(sleep 0.5; sess 200 "$S1") &
record 200 "$S1"
wait
check "遅れて現れる sessions のファイル: 記録する" "$(records)" "1"
check "遅れて現れる sessions のファイル: 何も出さず 0" "$(cat "$tmp/rec.out")$(cat "$tmp/rec.rc")" "0"

# 6-3. sessions のファイルが現れなければ、記録せずに hook の時間切れ（5秒）より前に終わる
setup
proc 200 100 ttys001 "$T1" "claude"
t=$SECONDS
record 200 "$S1"
check "現れない sessions のファイル: 記録せず、何も出さず 0" "$(records)$(cat "$tmp/rec.out")$(cat "$tmp/rec.rc")" "00"
check "現れない sessions のファイル: 5秒より前に終わる" "$(( SECONDS - t < 5 ))" "1"

# 7. tty の無い claude、端末のアプリから直接起動された claude は記録しない
setup
proc 200 100 "??" "$T1" "claude"
sess 200 "$S1"
record 200 "$S1"
check "tty なし: 記録しない" "$(ls "$HOME/.cam/re" 2>/dev/null | wc -l | tr -d ' ')" "0"
setup
proc 200 100 "??" "$T1" "claude"
t=$SECONDS
record 200 "$S1"
check "tty なし: sessions のファイルを待たずに終わる" "$(( SECONDS - t <= 1 ))" "1"
setup
proc 50 1 "??" "$T0" "terminal-app"
proc 200 50 ttys001 "$T1" "claude"
sess 200 "$S1"
record 200 "$S1"
check "親が同じ tty にいない: 記録しない" "$(records)" "0"

# 8. --record は、入力が壊れていても、書けなくても、何も出さず 0 で終わる
setup
guard
echo 'not json' | CAM_TEST_CLAUDE_PID=200 "$CAM" re --record >"$tmp/rec.out" 2>&1; echo $? >"$tmp/rec.rc"
check "壊れた入力: 何も出さない" "$(cat "$tmp/rec.out")" ""
check "壊れた入力: 終了コード 0" "$(cat "$tmp/rec.rc")" "0"
: | CAM_TEST_CLAUDE_PID=200 "$CAM" re --record >"$tmp/rec.out" 2>&1; echo $? >"$tmp/rec.rc"
check "空の入力: 何も出さず 0" "$(cat "$tmp/rec.out")$(cat "$tmp/rec.rc")" "0"
proc 200 100 ttys001 "$T1" "claude"
sess 200 "$S1"
echo x >"$HOME/.cam/re"   # 記録のフォルダを作れないようにする
record 200 "$S1"
check "書けない: 何も出さず 0" "$(cat "$tmp/rec.out")$(cat "$tmp/rec.rc")" "0"
rm -f "$HOME/.cam/re"
printf '{"session_id":"%s","transcript_path":"/x","cwd":"/x","hook_event_name":"SessionEnd"}\n' "$S1" \
    | CAM_TEST_CLAUDE_PID=200 "$CAM" re --record >"$tmp/rec.out" 2>&1
check "SessionStart でない入力: 記録しない" "$(records)$(cat "$tmp/rec.out")" "0"

# 9. tty が同じでも、シェルが違えば開かない（閉じた端末の tty の名前を、別の端末が使い回した形）
setup
open_session 200 "$S1" "claude --dangerously-skip-permissions"
talk "$S1"
close_session 200
unproc 100; unproc 300
proc 500 1 ttys001 "$T9" "-zsh"
proc 300 500 ttys001 "$T9" "bash cam re"
run_re
check "別のシェル（pid が違う）: 起動しない" "$(rc) $(launched)" "1 "
check "別のシェル: 記録が無いと出す" "$(err_has "記録がありません")" "1"
# pid が同じでも開始時刻が違えば、別のシェル
unproc 500; unproc 300
proc 100 1 ttys001 "$T9" "-zsh"
proc 300 100 ttys001 "$T9" "bash cam re"
run_re
check "別のシェル（pid が同じで開始時刻が違う）: 起動しない" "$(rc) $(launched)" "1 "
# 別の tty から打ったときも開かない
unproc 100; unproc 300
proc 100 1 ttys001 "$T0" "-zsh"
proc 600 1 ttys002 "$T0" "-zsh"
proc 300 600 ttys002 "$T9" "bash cam re"
run_re
check "別の tty: 起動しない" "$(rc) $(launched)" "1 "

# 10. tty の無いところから打ったら断る
setup
open_session 200 "$S1" "claude"
talk "$S1"
close_session 200
unproc 300
proc 300 100 "??" "$T9" "bash cam re"
run_re
check "tty なしで打つ: 起動しない" "$(rc) $(launched)" "1 "

# 11. まだ動いているセッションは開かない。残った sessions のファイル（pid が死んでいる、pid が使い回された）は動いていると数えない
setup
open_session 200 "$S1" "claude"
talk "$S1"
run_re
check "動いている: 起動しない" "$(rc) $(launched)" "1 "
check "動いている: pid を出す" "$(err_has "まだ動いています（pid 200）")" "1"
unproc 200   # kill -9 の後。sessions のファイルは残る
run_re
check "残った sessions のファイル（pid が死んでいる）: 再開する" "$(launched)" "launched aa --resume $S1"
proc 200 1 ttys009 "$T9" "vim"   # 同じ pid を別のプロセスが使っている
run_re
check "残った sessions のファイル（pid の使い回し）: 再開する" "$(launched)" "launched aa --resume $S1"
# 別の端末で同じセッションが動いているときも開かない
setup
open_session 200 "$S1" "claude"
talk "$S1"
close_session 200
proc 700 1 ttys005 "$T9" "-zsh"
proc 710 700 ttys005 "$T9" "claude --resume $S1"
sess 710 "$S1" interactive "$T9"
run_re
check "別の端末で動いている: 起動しない" "$(rc) $(launched) $(err_has "pid 710")" "1  1"

# 12. /clear と /resume: 同じ claude が新しい ID で SessionStart を出す。sessions のファイルが前の ID のままでも記録する
setup
open_session 200 "$S1" "claude --dangerously-skip-permissions"
talk "$S1"
record 200 "$S2"   # sessions/200.json の sessionId は S1 のまま
talk "$S2"
check "/clear: 新しい ID も記録する" "$(records)" "2"
close_session 200
run_re
check "/clear: 最後の ID を再開する" "$(launched)" "launched aa --dangerously-skip-permissions --resume $S2"

# 13. 会話が保存されていないセッションは飛ばし、飛ばしたと出す
setup
open_session 200 "$S1" "claude --dangerously-skip-permissions"
talk "$S1"
record 200 "$S2"   # /clear の直後に閉じた
close_session 200
proc 220 100 ttys001 "$T9" "claude"
sess 220 "$S3" interactive "$T9"
record 220 "$S3"   # 開いて何も送らずに閉じた
close_session 220
run_re
check "会話なし: 会話のあるいちばん新しいセッションを再開する" "$(launched)" "launched aa --dangerously-skip-permissions --resume $S1"
check "会話なし: 飛ばした ID を出す" "$(err_has "$S3 は会話が保存されていないので飛ばします") $(err_has "$S2 は会話が保存されていないので飛ばします")" "1 1"
rm -f "$HOME/.claude/projects/-w/$S1.jsonl"
run_re
check "会話なし: どれにも会話が無ければ起動しない" "$(rc) $(launched)" "1 "

# 14. プロファイルの下のパスで記録された会話は、~/.claude/projects でも探す
setup
proc 200 100 ttys001 "$T1" "claude"
sess 200 "$S1"
guard
printf '{"session_id":"%s","transcript_path":"%s","cwd":"%s","hook_event_name":"SessionStart"}\n' \
    "$S1" "$HOME/.cam/profiles/gone/projects/-w/$S1.jsonl" "$tmp/work" | CAM_TEST_CLAUDE_PID=200 "$CAM" re --record >/dev/null 2>&1
talk "$S1"
close_session 200
run_re
check "会話の場所: ~/.claude/projects で見つける" "$(launched)" "launched aa --resume $S1"

# 15. 権限の指定は、引数の頭からオプションが並んでいる間だけ読む
perm_case() {  # perm_case <説明> <claude の引数> <期待する起動の引数>
    setup
    open_session 200 "$S1" "$2"
    talk "$S1"
    close_session 200
    run_re
    check "権限: $1" "$(launched)" "launched aa $3"
}
perm_case "指定なし" "claude" "--resume $S1"
perm_case "プロンプトの中のフラグの文字は拾わない" "claude explain --dangerously-skip-permissions" "--resume $S1"
perm_case "値を取るオプションの後のプロンプトでも拾わない" "claude --model haiku explain --dangerously-skip-permissions" "--resume $S1"
perm_case "値を取らないオプションの後のプロンプトでも拾わない" "claude --verbose explain --dangerously-skip-permissions" "--resume $S1"
perm_case "文を取るオプションの値の中は拾わない" "claude --append-system-prompt x --dangerously-skip-permissions" "--resume $S1"
perm_case "ほかのオプションの後ろの指定は拾わない（#57）" "claude --model haiku --settings /x/s.json --dangerously-skip-permissions" "--resume $S1"
perm_case "--resume <ID> の後ろの指定は拾わない（#57）" "claude --resume $S2 --dangerously-skip-permissions" "--resume $S1"
perm_case "値の無い --resume の後ろの指定は拾わない（#57）" "claude --resume --dangerously-skip-permissions" "--resume $S1"
perm_case "値の中の語は拾わない（#57）" "claude --debug-file /tmp/x --dangerously-skip-permissions" "--resume $S1"
perm_case "先頭に続く指定は拾う" "claude --dangerously-skip-permissions --permission-mode plan --model haiku" "--dangerously-skip-permissions --permission-mode plan --resume $S1"
perm_case "--permission-mode <値>" "claude --permission-mode acceptEdits" "--permission-mode acceptEdits --resume $S1"
perm_case "--permission-mode=<値>" "claude --permission-mode=plan --model haiku" "--permission-mode=plan --resume $S1"
perm_case "知らない値の --permission-mode は、そこで読むのをやめる" "claude --permission-mode bogus --dangerously-skip-permissions" "--resume $S1"
perm_case "--allow-dangerously-skip-permissions" "claude --allow-dangerously-skip-permissions --model haiku" "--allow-dangerously-skip-permissions --resume $S1"
check "権限: 付けないときはそう出す" "$(err_has "権限の指定なし")" "0"
perm_case "指定なしの表示" "claude --model haiku" "--resume $S1"
check "権限: 付けないときはそう出す" "$(err_has "権限の指定なし")" "1"

# 15-2. 同じ権限の指定が重なっていれば、記録するときに1つにまとめる（#40）。
# alias の cam auto --dangerously-skip-permissions に同じ指定を足して開くと、claude の引数に同じ指定が2つ並ぶ。
# --permission-mode は、2語の形と = の形で同じ値なら同じ指定とみなし、先に出たほうを残す。値が違えば両方残す
perm_case "同じ指定が2つなら1つにする" "claude --dangerously-skip-permissions --dangerously-skip-permissions" "--dangerously-skip-permissions --resume $S1"
check "権限の重なり: 記録の perm も1つ" "$(jq -c '.perm' "$HOME/.cam/re/ttys001")" '["--dangerously-skip-permissions"]'
check "権限の重なり: 起動の前の行も1つ" "$(err_has "権限の指定: --dangerously-skip-permissions）")" "1"
perm_case "間に別の指定を挟んでも1つにする" \
    "claude --dangerously-skip-permissions --permission-mode plan --dangerously-skip-permissions --model haiku" \
    "--dangerously-skip-permissions --permission-mode plan --resume $S1"
perm_case "--permission-mode の同じ値を1つにする" "claude --permission-mode plan --permission-mode plan" "--permission-mode plan --resume $S1"
perm_case "--permission-mode の2語と = の同じ値を1つにする" "claude --permission-mode=plan --permission-mode plan" "--permission-mode=plan --resume $S1"
perm_case "--permission-mode の違う値は両方残す" "claude --permission-mode plan --permission-mode acceptEdits" "--permission-mode plan --permission-mode acceptEdits --resume $S1"

# 16. 記録のファイルに権限の指定でない語があっても、claude には渡さない
setup
open_session 200 "$S1" "claude"
talk "$S1"
close_session 200
jq -c '.perm = ["--add-dir", "/", "--dangerously-skip-permissions", 7, "--permission-mode", "plan", "--permission-mode=evil"]' \
    "$HOME/.cam/re/ttys001" >"$tmp/r.t" && mv "$tmp/r.t" "$HOME/.cam/re/ttys001"
run_re
check "記録の中の知らない語: 渡さない" "$(launched)" "launched aa --dangerously-skip-permissions --permission-mode plan --resume $S1"
# 読めない行が混ざっていても、読める行で再開する
echo 'broken {' >>"$HOME/.cam/re/ttys001"
run_re
check "記録の中の読めない行: 飛ばして再開する" "$(rc) $(sed -n 1p "$tmp/out" | cut -c1-21)" "0 launched aa --dangero"

# 17. 起動したフォルダが今と違えば、そのフォルダに移って起動する。フォルダが無ければ断る
setup
proc 200 100 ttys001 "$T1" "claude"
sess 200 "$S1"
record 200 "$S1" "$tmp/else"
talk "$S1"
close_session 200
run_re
check "フォルダ: 起動したフォルダに移る" "$(sed -n 2p "$tmp/out")" "$tmp/else"
check "フォルダ: 移ると出す" "$(err_has "フォルダに移って起動します: $tmp/else")" "1"
rmdir "$tmp/else"
run_re
check "フォルダ: 無ければ起動しない" "$(rc) $(launched)" "1 "
setup
open_session 200 "$S1" "claude"
talk "$S1"
close_session 200
run_re
check "フォルダ: 同じなら移ると出さない" "$(sed -n 2p "$tmp/out") $(err_has "移って起動")" "$tmp/work 0"

# 18. 記録は端末ごとに 20 件まで
setup
proc 200 100 ttys001 "$T1" "claude"
sess 200 "$S1"
for i in $(seq 1 25); do record 200 "$S1"; done
check "記録: 20 件まで残す" "$(records)" "20"

# 19. cam re --install-hook: 既存の hook を1本も変えずに1本足す。2回走らせても増えない
setup
SET="$HOME/.claude/settings.json"
cat >"$SET" <<'EOF'
{
  "model": "x",
  "hooks": {
    "SessionStart": [
      {"matcher": "startup|resume", "hooks": [{"type": "command", "command": "/a/one.sh # one", "timeout": 10, "async": true}]},
      {"hooks": [{"type": "command", "command": "S=$(printf '%s' \"é\"); echo two", "timeout": 20}]}
    ],
    "SessionEnd": [{"hooks": [{"type": "command", "command": "/a/end.sh"}]}],
    "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "/a/guard.py"}]}]
  },
  "permissions": {"allow": ["Bash(ls:*)"]}
}
EOF
cp "$SET" "$tmp/settings.orig"
chmod 644 "$SET"
guard
"$CAM" re --install-hook >"$tmp/out" 2>"$tmp/err"; echo $? >"$tmp/rc"
check "登録: 終了コード 0" "$(rc)" "0"
check "登録: JSON として読める" "$(jq -e 'type == "object"' "$SET" >/dev/null 2>&1; echo $?)" "0"
check "登録: SessionStart が1本増える" "$(jq '.hooks.SessionStart | length' "$SET" 2>/dev/null)" "3"
check "登録: 足した hook は cam re --record を呼び、出力を捨てる" \
    "$(jq -r '.hooks.SessionStart[-1].hooks[0].command' "$SET" 2>/dev/null)" \
    '"$HOME/.cam/bin/cam" re --record >/dev/null 2>&1 || true # cam-re'
check "登録: 既存の hook と設定は変わらない" \
    "$(jq -S 'del(.hooks.SessionStart[-1])' "$SET" 2>/dev/null)" "$(jq -S . "$tmp/settings.orig")"
check "登録: 原本の控えが残る" "$(cat "$SET".bak-cam-* 2>/dev/null)" "$(cat "$tmp/settings.orig")"
check "登録: 権限のビットを保つ" "$(stat -f %Lp "$SET")" "644"
cp "$SET" "$tmp/settings.once"
"$CAM" re --install-hook >"$tmp/out" 2>"$tmp/err"; echo $? >"$tmp/rc"
check "登録2回目: 終了コード 0" "$(rc)" "0"
check "登録2回目: 何も変えない" "$(cat "$SET")" "$(cat "$tmp/settings.once")"
check "登録2回目: 控えは増えない" "$(ls "$SET".bak-cam-* 2>/dev/null | wc -l | tr -d ' ')" "1"
# 足した hook の文を sh で走らせると、cam が無くても何も出さず 0 で終わる
check "hook の文: cam が無くても何も出さず 0" \
    "$(echo '{}' | HOME="$tmp/nohome" /bin/sh -c "$(jq -r '.hooks.SessionStart[-1].hooks[0].command' "$SET" 2>/dev/null)" 2>&1; echo $?)" "0"

# 20. settings.json が無ければ作る。読めなければ変えない。リンクなら変えない
setup
guard
"$CAM" re --install-hook >"$tmp/out" 2>"$tmp/err"; echo $? >"$tmp/rc"
check "登録（settings.json なし）: 作る" "$(rc) $(jq '.hooks.SessionStart | length' "$SET" 2>/dev/null)" "0 1"
echo '{ broken' >"$SET"
"$CAM" re --install-hook >"$tmp/out" 2>"$tmp/err"; echo $? >"$tmp/rc"
check "登録（読めない settings.json）: 変えずに断る" "$(rc) $(cat "$SET")" "1 { broken"
echo '{}' >"$tmp/real.json"
rm -f "$SET"; ln -s "$tmp/real.json" "$SET"
"$CAM" re --install-hook >"$tmp/out" 2>"$tmp/err"; echo $? >"$tmp/rc"
check "登録（リンクの settings.json）: 変えずに断る" "$(rc) $(cat "$tmp/real.json") $([[ -L "$SET" ]] && echo link)" "1 {} link"

# 21. 記録が無いとき、hook が入っていなければ入れ方を出す
setup
run_re
check "記録なし: 起動しない" "$(rc) $(launched)" "1 "
check "記録なし（hook なし）: 入れ方を出す" "$(err_has "cam re --install-hook")" "1"
"$CAM" re --install-hook >/dev/null 2>&1
run_re
check "記録なし（hook あり）: 入れ方は出さない" "$(rc) $(err_has "cam re --install-hook")" "1 0"

# 22. cam auto が --session-id と --name を足して開いたセッションも、起動した時の権限の指定つきで再開する。
# cam re は ps の引数を claude の直後から権限の指定が続く間だけ読むので、足す引数が権限の指定より前にあると権限が落ちる。
# claude の引数は、この試験の中で cam auto を走らせ、偽の aa が受けた引数をそのまま使う
printf '#!/bin/sh\necho 0A1B2C3D-0000-4000-8000-000000000000\n' >"$FAKE/uuidgen"
chmod +x "$FAKE/uuidgen"
auto_args() {  # auto_args <cam auto の引数...> : cam auto が起動用コマンドに渡した引数を1行で出す
    setup
    guard
    (cd "$tmp/work" && "$CAM" auto "$@" 2>/dev/null) | head -1 | sed 's/^launched aa //'
}
auto_perm_case() {  # auto_perm_case <期待する権限の指定> <cam auto の引数...>
    local want="$1" a; shift
    a=$(auto_args "$@")
    check "cam auto $* は名前を足す（${a}）" "$([[ "$a" == *"--name work-0a1b2c3d"* ]] && echo yes)" "yes"
    perm_case "cam auto $* で開いたセッション" "claude $a" "$want --resume $S1"
}
auto_perm_case "--dangerously-skip-permissions" --dangerously-skip-permissions
auto_perm_case "--permission-mode bypassPermissions" --permission-mode bypassPermissions
auto_perm_case "--permission-mode=plan" --permission-mode=plan --model opus
auto_perm_case "--allow-dangerously-skip-permissions --permission-mode acceptEdits" \
    --allow-dangerously-skip-permissions --permission-mode acceptEdits "fix the bug"
# alias の cam auto --dangerously-skip-permissions に同じ指定を足して開いた形（#40）
auto_perm_case "--dangerously-skip-permissions" --dangerously-skip-permissions --dangerously-skip-permissions

check "偽の claude は1回も呼ばれていない" "$([[ -e "$tmp/claude-called" ]] && echo called || echo none)" "none"

exit $fail
