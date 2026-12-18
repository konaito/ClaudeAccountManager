#!/bin/bash
# 起動用コマンドの裏の同期（cam sync <名前> --trust --bg、issue #101 段2）の試験。
# 起動用コマンドは、起動するプロファイルの .claude.json を書いた時点で claude を exec し、残りの .claude.json は cam が裏で書く。
# 裏の cam は、formal/tla/gate/gatecmd でほかのプロファイルの一時ファイルの chmod の手前に止め、その間に偽の claude から様子を見る。
# HOME を一時ディレクトリに替え、PATH の先頭に偽の claude を置くので、本物の設定と Claude Code には触らない。
# 使い方: tests/sync_bg_test.sh   （失敗があれば終了コード 1、中断は 2）
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CAM="$ROOT/cam"
GATECMD="$ROOT/formal/tla/gate/gatecmd"
OLD_REV=3d07e97   # 段2より前の cam（--bg を知らない版）
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
real_home="$HOME"
unset CLAUDE_CONFIG_DIR
tmproot=$(cd "${TMPDIR:-/tmp}" && pwd -P)

mkdir -p "$tmp/fakebin" "$tmp/gatebin"
for c in chmod; do ln -s "$GATECMD" "$tmp/gatebin/$c"; done
# 偽の claude。呼ばれた時の様子を $tmp/seen に書く。CLAUDE_HOOK があれば、それを source して続きを走らせる
cat >"$tmp/fakebin/claude" <<'EOF'
#!/bin/bash
seen="$TEST_TMP/seen"
{
    echo "dir=$(pwd -P)"
    echo "config=${CLAUDE_CONFIG_DIR:-}"
    echo "args=$*"
    for f in "$HOME/.claude.json" "$HOME/.cam/profiles"/*/.claude.json; do
        echo "trust ${f#$HOME/} $(jq -c --arg p "$(pwd -P)" '.projects[$p].hasTrustDialogAccepted' "$f" 2>/dev/null)"
    done
} >"$seen"
if [[ -n "${CLAUDE_HOOK:-}" ]]; then . "$CLAUDE_HOOK"; fi
exit 0
EOF
chmod +x "$tmp/fakebin/claude"
jqdir=$(dirname "$(command -v jq)"); gitdir=$(dirname "$(command -v git)")
export TEST_TMP="$tmp"

ok() { echo "ok   $1"; }
ng() { echo "FAIL $1"; fail=1; }
check() {  # check <説明> <得た値> <期待値>
    if [[ "$2" == "$3" ]]; then ok "$1"; else ng "$1"; echo "     want: $3"; echo "     got:  $2"; fi
}
trusted() { jq -c --arg p "$2" '.projects[$p].hasTrustDialogAccepted' "$1" 2>/dev/null; }
state_of() { sed -n "s/^$1=//p" "$HOME/.cam/sync-bg.state" 2>/dev/null | tail -1; }
seen_of() { sed -n "s#^$1##p" "$tmp/seen" 2>/dev/null; }
# 生きている cam がロックを持っているか（pid のまだ無いロックは、取った直後とみなす）
lock_held() {
    local p
    [[ -d "$HOME/.cam/.sync.lock" ]] || return 1
    p=$(cat "$HOME/.cam/.sync.lock/pid" 2>/dev/null)
    [[ -z "$p" ]] || kill -0 "$p" 2>/dev/null
}
# 裏の同期が終わるまで待つ。ロックが外れ、状態ファイルが「running で pid のプロセスが生きている」でなくなるまで
wait_sync_bg() {
    local i
    for ((i = 0; i < 600; i++)); do
        if ! lock_held && ! { [[ "$(state_of status)" == running ]] && kill -0 "$(state_of pid)" 2>/dev/null; }; then return 0; fi
        sleep 0.05
    done
    echo "     裏の同期が30秒で終わらない" >&2
    return 1
}

# home <名前>: 一時 HOME を作る。大元と、ログイン済みのプロファイル p1・p2 と、その起動用コマンド
home() {
    export HOME="$tmp/$1"
    if [[ "$HOME" == "$real_home" || "$HOME" != "$tmproot"/* ]]; then
        echo "中断: HOME が一時ディレクトリではありません: $HOME" >&2; exit 2
    fi
    export PATH="$tmp/fakebin:$HOME/.cam/bin:$jqdir:$gitdir:/usr/bin:/bin:/usr/sbin:/sbin"
    [[ "$(command -v claude)" == "$tmp/fakebin/claude" ]] || { echo "中断: claude が偽物を指していません: $(command -v claude)" >&2; exit 2; }
    case ":$PATH:" in *":$real_home/.cam/bin:"*) echo "中断: PATH に本物の ~/.cam/bin が残っています" >&2; exit 2 ;; esac
    B="$HOME/.cam/bin" P="$HOME/.cam/profiles"
    mkdir -p "$HOME/.claude" "$B" "$P/p1" "$P/p2"
    ln -sfn "${2:-$CAM}" "$B/cam"
    printf '%s\n' '{"mcpServers":{"m":{"type":"http","url":"https://m"}},"theme":"dark","projects":{}}' >"$HOME/.claude.json"
    printf '%s\n' '{"projects":{}}' >"$P/p1/.claude.json"
    printf '%s\n' '{"projects":{}}' >"$P/p2/.claude.json"
    "$CAM" add p1 --no-login >/dev/null 2>&1
    "$CAM" add p2 --no-login >/dev/null 2>&1
    [[ -x "$B/p1" && -x "$B/p2" ]] || { echo "中断: 起動用コマンドを作れませんでした" >&2; exit 2; }
    # 空走り。初めての同期（共通の値の控えなど）を済ませる
    mkdir -p "$tmp/work-$1"
    (cd "$tmp/work-$1" && "$CAM" sync p1 --trust >/dev/null 2>&1)
}
# launch <フォルダ> <名前> [引数...]: pty の中で起動用コマンドを呼び、終了コードを返す。pty に出た文字（標準出力と標準エラー）は $tmp/err
launch() {
    local dir="$1" name="$2"; shift 2
    rm -f "$tmp/seen"
    mkdir -p "$dir"
    (cd "$dir" && script -q /dev/null "$B/$name" "$@" </dev/null >"$tmp/pty" 2>&1); local rc=$?
    # script は標準入力の終わりを pty に ^D として送り、その表示（^D と後退2つ）が出る
    LC_ALL=C sed $'s/\\^D\b\b//g; s/\r$//' "$tmp/pty" >"$tmp/err"
    return $rc
}

# ---- 1. 起動用コマンドの形 ----
home h1
grep -q -- '--trust --bg &) || true$' "$B/p1" && ok "1. 起動用コマンドは cam sync <名前> --trust --bg を裏で起動して1行を待つ" || ng "1. 起動用コマンドの形（$(sed -n 3p "$B/p1")）"

# ---- 2. self を書いたら claude を exec し、残りは裏で書く。裏は端末の fd を持たず、HUP で止まらない ----
G="$tmp/gate2"; mkdir -p "$G"
echo go >"$G/wait.A.chmod.1"
cat >"$tmp/hook2" <<'EOF'
st=$(sed -n 's/^status=//p' "$HOME/.cam/sync-bg.state" 2>/dev/null | tail -1)
pid=$(sed -n 's/^pid=//p' "$HOME/.cam/sync-bg.state" 2>/dev/null | tail -1)
echo "state=$st" >>"$TEST_TMP/seen"
echo "tty=$(tty)" >>"$TEST_TMP/seen"
if [[ "$st" == running ]] && kill -0 "$pid" 2>/dev/null; then
    echo "alive=1" >>"$TEST_TMP/seen"
    lsof -p "$pid" -a -d 0,1,2 -Fn 2>/dev/null | sed -n 's/^n//p' | tr '\n' '|' | sed 's/^/fds=/;s/|$//' >>"$TEST_TMP/seen"; echo >>"$TEST_TMP/seen"
    holders=$(lsof -t "$(tty)" 2>/dev/null | tr '\n' ' ')
    kids=$(pgrep -P "$pid" | tr '\n' ' ')
    held=""
    for k in $pid $kids; do [[ " $holders " == *" $k "* ]] && held="$held $k"; done
    echo "pty_held=${held:-none}" >>"$TEST_TMP/seen"
    kill -HUP "$pid" 2>/dev/null
    sleep 0.3
    kill -0 "$pid" 2>/dev/null && echo "after_hup=alive" >>"$TEST_TMP/seen" || echo "after_hup=dead" >>"$TEST_TMP/seen"
fi
: >"$GATE_DIR/go"
EOF
cp -R "$HOME" "$tmp/h1-copy"
W2="$tmp/work2/repo"
( export GATE_DIR="$G" GATE_ID=A GATE_MATCH="$P/p2/.claude.json.cam." GATE_TIMEOUT=30 CLAUDE_HOOK="$tmp/hook2" PATH="$tmp/gatebin:$PATH"; launch "$W2" p1 --resume x ); rc=$?
check "2. 起動用コマンドの終了コードは 0" "$rc" 0
check "2. claude は起動したフォルダ・プロファイル・引数で呼ばれる" "$(seen_of dir=)|$(seen_of config=)|$(seen_of args=)" "$W2|$P/p1|--resume x"
check "2. claude が呼ばれた時、起動するプロファイルは信頼済み" "$(seen_of 'trust .cam/profiles/p1/.claude.json ')" true
check "2. claude が呼ばれた時、ほかのプロファイルはまだ書いていない（裏で書く）" "$(seen_of 'trust .cam/profiles/p2/.claude.json ')" null
check "2. claude が呼ばれた時、大元もまだ書いていない（裏で書く）" "$(seen_of 'trust .claude.json ')" null
check "2. claude が呼ばれた時、裏の cam は動いていて、状態は running" "$(seen_of state=)|$(seen_of alive=)" "running|1"
check "2. 裏の cam の fd 0・1・2 は /dev/null とログ" "$(seen_of fds=)" "/dev/null|$HOME/.cam/sync-bg.log|$HOME/.cam/sync-bg.log"
[[ "$(seen_of tty=)" == /dev/tty* ]] && ok "2. claude は pty の中で呼ばれた（$(seen_of tty=)）" || ng "2. claude が pty の中で呼ばれていない（$(seen_of tty=)）"
check "2. 裏の cam とその子は pty を握っていない（lsof）" "$(seen_of pty_held=)" none
check "2. 裏の cam は HUP で止まらない" "$(seen_of after_hup=)" alive
wait_sync_bg || ng "2. 裏の同期が終わらない"
check "2. 裏が終わると、ほかのプロファイルと大元も信頼済み" "$(trusted "$P/p2/.claude.json" "$W2")|$(trusted "$HOME/.claude.json" "$W2")" "true|true"
check "2. 状態は ok で、続けて失敗した回数は 0" "$(state_of status)|$(state_of failures)" "ok|0"
[[ ! -d "$HOME/.cam/.sync.lock" ]] && ok "2. ロックは手放した" || ng "2. ロックが残った"
grep -q '書き終えた' "$HOME/.cam/sync-bg.log" && ok "2. ログに書き終えたことが残る" || ng "2. ログに書き終えた行が無い"
[[ ! -s "$tmp/err" ]] && ok "2. 端末には何も出さない" || { ng "2. 端末に出た"; cat "$tmp/err"; }
# 同じ場面で、同期の cam sync p1 --trust が書く中身と同じ
(cd "$W2" && HOME="$tmp/h1-copy" "$CAM" sync p1 --trust >/dev/null 2>&1)
same=1
for f in .claude.json .cam/profiles/p1/.claude.json .cam/profiles/p2/.claude.json .cam/shared-config.json; do
    cmp -s <(sed "s#$tmp/h1-copy#H#g" "$tmp/h1-copy/$f") <(sed "s#$HOME#H#g" "$HOME/$f") || { same=0; echo "     違う: $f"; }
done
check "2. 裏で書き終えた中身は、同期の cam sync <名前> --trust が書く中身と同じ" "$same" 1

# ---- 3. 書くものが無い起動では、裏の cam もログも状態ファイルの書き込みも無い ----
before=$(cksum "$HOME/.cam/sync-bg.state" "$HOME/.cam/sync-bg.log" | tr '\n' ' ')
launch "$W2" p1; rc=$?
check "3. 書くものが無い起動も終了コード 0 で claude を呼ぶ" "$rc|$(seen_of config=)" "0|$P/p1"
wait_sync_bg
check "3. 状態ファイルとログは変わらない" "$(cksum "$HOME/.cam/sync-bg.state" "$HOME/.cam/sync-bg.log" | tr '\n' ' ')" "$before"

# ---- 4. 裏の同期が失敗したら状態ファイルに残し、次の起動で知らせる前に1行だけ出す ----
chmod 555 "$P/p2"
launch "$tmp/work4/a" p1; rc=$?
check "4. 裏の書き込みが失敗しても、起動は終了コード 0" "$rc|$(seen_of config=)" "0|$P/p1"
wait_sync_bg
check "4. 状態は failed で、続けて失敗した回数は 1" "$(state_of status)|$(state_of failures)" "failed|1"
[[ "$(state_of last_error)" == *"$P/p2/.claude.json を書けませんでした"* ]] && ok "4. 最後のエラーが残る" || ng "4. 最後のエラー（$(state_of last_error)）"
grep -q "$P/p2/.claude.json を書けませんでした" "$HOME/.cam/sync-bg.log" && ok "4. ログにエラーが残る" || ng "4. ログにエラーが無い"
[[ ! -d "$HOME/.cam/.sync.lock" ]] && ok "4. 失敗してもロックは手放す" || ng "4. ロックが残った"
launch "$tmp/work4/b" p1
check "4. 次の起動は、標準エラーに1行だけ出す" "$(grep -c '前回の裏の同期が失敗しました（~/.cam/sync-bg.log）' "$tmp/err")|$(wc -l <"$tmp/err" | tr -d ' ')" "1|1"
wait_sync_bg
check "4. また失敗すると、続けて失敗した回数は 2" "$(state_of status)|$(state_of failures)" "failed|2"
chmod 755 "$P/p2"
launch "$tmp/work4/c" p1
check "4. 新しい失敗の後の起動も1行出す" "$(grep -c '前回の裏の同期が失敗しました' "$tmp/err")" 1
wait_sync_bg
check "4. 直った後は ok で、続けて失敗した回数は 0" "$(state_of status)|$(state_of failures)" "ok|0"
check "4. 直った後の裏は、ほかのプロファイルにも書く" "$(trusted "$P/p2/.claude.json" "$tmp/work4/c")" true
launch "$tmp/work4/c" p1
check "4. 成功の後の起動は何も出さない" "$(wc -c <"$tmp/err" | tr -d ' ')" 0

# ---- 5. 裏の cam が途中で kill されても .claude.json は壊れず、次の起動で知らせ、同期は進む ----
G="$tmp/gate5"; mkdir -p "$G"
echo go >"$G/wait.A.chmod.1"
cat >"$tmp/hook5" <<'EOF'
pid=$(sed -n 's/^pid=//p' "$HOME/.cam/sync-bg.state" 2>/dev/null | tail -1)
kill -KILL "$pid" 2>/dev/null
: >"$GATE_DIR/go"
EOF
W5="$tmp/work5/a"
( export GATE_DIR="$G" GATE_ID=A GATE_MATCH="$P/p2/.claude.json.cam." GATE_TIMEOUT=30 CLAUDE_HOOK="$tmp/hook5" PATH="$tmp/gatebin:$PATH"; launch "$W5" p1 ); rc=$?
check "5. 起動は終了コード 0" "$rc" 0
sleep 0.5
bad=0
for f in "$HOME/.claude.json" "$P"/*/.claude.json; do jq -e . "$f" >/dev/null 2>&1 || { bad=1; echo "     読めない: $f"; }; done
check "5. kill の後も全部の .claude.json は JSON として読める" "$bad" 0
check "5. kill された裏は状態を running のまま残す" "$(state_of status)" running
launch "$tmp/work5/b" p1; rc=$?
check "5. 次の起動は知らせる1行を出し、claude を呼ぶ" "$rc|$(grep -c '前回の裏の同期が失敗しました' "$tmp/err")|$(seen_of config=)" "0|1|$P/p1"
wait_sync_bg
# 大元には信頼済みフォルダの和を写さない（S4 はプロファイルだけ）ので、kill された回のフォルダはプロファイルにだけ入る。段1で同期の途中に止めたときも同じ
check "5. 古いロックを越えて同期が進み、kill された回のフォルダもほかのプロファイルに入る" "$(trusted "$P/p2/.claude.json" "$W5")|$(trusted "$P/p2/.claude.json" "$tmp/work5/b")|$(trusted "$HOME/.claude.json" "$tmp/work5/b")" "true|true|true"
check "5. 途中で止まった回を最後のエラーに残し、その後の成功で 0 に戻す" "$(state_of status)|$(state_of failures)|$(state_of last_error | sed 's/[0-9][0-9]*/N/')" "ok|0|裏の同期が途中で止まりました（pid N）"

# ---- 6. 知らせを書かずに cam が終わっても、起動用コマンドは claude を exec する ----
mv "$P/p2" "$tmp/p2-away"
launch "$tmp/work6" p2 --x; rc=$?
check "6. cam sync が知らせの前に止まっても、終了コード 0 で claude を呼ぶ" "$rc|$(seen_of config=)|$(seen_of args=)" "0|$P/p2|--x"
grep -q 'プロファイルがありません: p2' "$tmp/err" && ok "6. 止まった理由は端末に出る" || ng "6. 止まった理由が出ない（$(cat "$tmp/err")）"
mv "$tmp/p2-away" "$P/p2"

# ---- 8. 例外の3つは、前の版と同じく claude の起動より前に書く ----
# MCP を大元に取り込む回と、読めないファイルがある回は、全部を書いてから claude を起動する。settings.json の model は知らせる前に書く。
# 裏の cam は gate でほかのプロファイルの書き込みの手前に止める。止めている間に claude が見た値は、知らせる前に書いたもの
cat >"$tmp/hook8" <<'EOF'
{
    echo "state=$(sed -n 's/^status=//p' "$HOME/.cam/sync-bg.state" 2>/dev/null | tail -1)"
    echo "files=$([[ -e "$HOME/.cam/sync-bg.state" ]] && echo state)$([[ -e "$HOME/.cam/sync-bg.log" ]] && echo log)"
    echo "master_n2=$(jq -c '.mcpServers | has("n2")' "$HOME/.claude.json" 2>/dev/null)"
    echo "self_n2=$(jq -c '.mcpServers | has("n2")' "$HOME/.cam/profiles/p1/.claude.json" 2>/dev/null)"
    echo "model=$(jq -r '.model // "none"' "$HOME/.claude/settings.json" 2>/dev/null)"
} >>"$TEST_TMP/seen"
if [[ -n "${GATE_DIR:-}" ]]; then : >"$GATE_DIR/go"; fi
EOF
launch8() {  # launch8 <フォルダ> <gate のディレクトリ>
    mkdir -p "$2"; echo go >"$2/wait.A.chmod.1"
    ( export GATE_DIR="$2" GATE_ID=A GATE_MATCH="$P/p2/.claude.json.cam." GATE_TIMEOUT=30 CLAUDE_HOOK="$tmp/hook8" PATH="$tmp/gatebin:$PATH"; launch "$1" p1 )
}
home h8a
jq '.mcpServers = {"n2": {"type": "http", "url": "https://n2"}}' "$P/p2/.claude.json" >"$tmp/p2.json" && mv "$tmp/p2.json" "$P/p2/.claude.json"
W8="$tmp/work8/a"
launch8 "$W8" "$tmp/gate8a"; rc=$?
check "8. 取り込み: 終了コード 0 で claude を呼ぶ" "$rc|$(seen_of config=)" "0|$P/p1"
check "8. 取り込み: claude が呼ばれた時、大元と起動するプロファイルに取り込んだ MCP がある" "$(seen_of master_n2=)|$(seen_of self_n2=)" "true|true"
check "8. 取り込み: claude が呼ばれた時、ほかのプロファイルと大元も信頼済み（全部を先に書く）" "$(seen_of 'trust .cam/profiles/p2/.claude.json ')|$(seen_of 'trust .claude.json ')" "true|true"
check "8. 取り込み: 裏に回さないので、状態ファイルもログも作らない" "$(seen_of files=)|$([[ -e "$HOME/.cam/sync-bg.state" || -e "$HOME/.cam/sync-bg.log" ]] && echo made)" "|"

home h8b
printf '{\n' >"$P/p2/.claude.json"
W8="$tmp/work8/b"
launch8 "$W8" "$tmp/gate8b"; rc=$?
check "8. 読めないファイル: 終了コード 0 で claude を呼ぶ" "$rc|$(seen_of config=)" "0|$P/p1"
check "8. 読めないファイル: claude が呼ばれた時、起動するプロファイルと大元は信頼済み" "$(seen_of 'trust .cam/profiles/p1/.claude.json ')|$(seen_of 'trust .claude.json ')" "true|true"
check "8. 読めないファイル: 裏に回さないので、状態ファイルもログも作らない" "$(seen_of files=)|$([[ -e "$HOME/.cam/sync-bg.state" || -e "$HOME/.cam/sync-bg.log" ]] && echo made)" "|"

home h8c
printf '{"permissions":{}}\n' >"$HOME/.claude/settings.json"
mkdir -p "$HOME/.claude/cache/model-catalog"
printf '%s\n' '{"document":{"surfaces":{"cc":{"model_selector_state":[{"id":"cc","selection_source":"global_default","model":"opus-x"}]}}}}' \
    >"$HOME/.claude/cache/model-catalog/published-1.json"
W8="$tmp/work8/c"
launch8 "$W8" "$tmp/gate8c"; rc=$?
check "8. model: claude が呼ばれた時、裏はまだ動いていて、ほかのプロファイルはまだ書いていない" "$rc|$(seen_of state=)|$(seen_of 'trust .cam/profiles/p2/.claude.json ')" "0|running|null"
check "8. model: claude が呼ばれた時、settings.json に既定のモデルが書いてある" "$(seen_of model=)" opus-x
grep -q 'settings.json の model が無いので、Claude Code の既定のモデル opus-x を書きました' "$tmp/err" && ok "8. model: 書いたことは claude の起動の前に端末に出る" || ng "8. model: 書いた文言が端末に出ない（$(cat "$tmp/err")）"
wait_sync_bg
check "8. model: 裏が終わると状態は ok" "$(state_of status)" ok

# ---- 7. 前の版の cam は --bg を見ず、今までどおり全部を書いてから claude を exec する ----
git -C "$ROOT" show "$OLD_REV:cam" >"$tmp/cam_old" 2>/dev/null || { echo "中断: $OLD_REV の cam を読めません" >&2; exit 2; }
chmod +x "$tmp/cam_old"
home h7
ln -sfn "$tmp/cam_old" "$B/cam"
grep -q -- '--trust --bg &) || true$' "$B/p1" || { echo "中断: 7 の起動用コマンドが新しい形でない" >&2; exit 2; }
W7="$tmp/work7/a"
launch "$W7" p1; rc=$?
check "7. 前の版の cam でも終了コード 0 で claude を呼ぶ" "$rc|$(seen_of config=)" "0|$P/p1"
check "7. claude が呼ばれた時には、ほかのプロファイルと大元にも書いてある（同期で動く）" "$(seen_of 'trust .cam/profiles/p1/.claude.json ')|$(seen_of 'trust .cam/profiles/p2/.claude.json ')|$(seen_of 'trust .claude.json ')" "true|true|true"
[[ ! -e "$HOME/.cam/sync-bg.state" && ! -e "$HOME/.cam/sync-bg.log" ]] && ok "7. 前の版は状態ファイルもログも作らない" || ng "7. 前の版で状態ファイルかログができた"

exit $fail
