# formal/repro の S10・S11・S12・R4 の再現が使う共通の部品（source して使う）。
# 偽の HOME、CAM_TEST_*、偽の claude、合図を待つ偽コマンド（gatecmd。find・mkdir・rmdir・mktemp・chmod・mv・rm）を用意し、本物に触る経路をふさぐ。
# 走らせる前に guard で、HOME が一時ディレクトリで、cam の PATH で claude と gate のコマンドが偽物を指すことを確かめる。
# 中断は終了コード 2。
set -u
G_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# GATE_CAM で別の版の cam を渡せる（直す前の cam で同じ再現を流すとき。issue #77）
CAM="${GATE_CAM:-$(cd "$G_ROOT/../../.." && pwd)/cam}"
G_TMP=$(mktemp -d); G_TMP=$(cd "$G_TMP" && pwd -P)
trap 'rm -rf "$G_TMP"' EXIT
export HOME="$G_TMP/home"
export CAM_TEST_KEYCHAIN="$G_TMP/keychain"
export CAM_TEST_PS="$G_TMP/ps"
export CAM_TEST_USAGE="$G_TMP/usage-unused"
export CAM_TEST_MANAGED_SETTINGS="$G_TMP/managed-settings.json"
export GATE_DIR="$G_TMP/gate"
G_FAKE="$G_TMP/fakebin"      # 偽の claude
G_GATEBIN="$G_TMP/gatebin"   # 合図を待つ偽コマンド
G_CALLS="$G_TMP/claude-calls"
mkdir -p "$HOME/.claude" "$HOME/.cam/profiles" "$HOME/.cam/bin" "$CAM_TEST_KEYCHAIN" "$GATE_DIR" "$G_FAKE" "$G_GATEBIN" "$G_CALLS"
: >"$CAM_TEST_PS"
G_GATED="find mkdir rmdir mktemp chmod mv rm"
for c in $G_GATED; do ln -s "$G_ROOT/gatecmd" "$G_GATEBIN/$c"; done
# 偽の claude。呼ばれた時刻（始まりと終わり）を残し、Keychain の代わりのファイルの expiresAt を8時間先に延ばす
cat >"$G_FAKE/claude" <<FAKE
#!/bin/bash
# cam49-fake-claude
t() { /usr/bin/perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
d=\$(/usr/bin/mktemp -d "$G_CALLS/call.XXXXXX")
echo "\$(t) start \${GATE_ID:-x} \${CLAUDE_CONFIG_DIR:-}" >>"$G_CALLS/log"
/bin/sleep "\$(cat "$G_TMP/claude-sleep" 2>/dev/null || echo 0)"
name=\${CLAUDE_CONFIG_DIR##*/}
f="$CAM_TEST_KEYCHAIN/\$name"
[[ -f "\$f" ]] && jq -c --argjson e "\$(( (\$(date +%s) + 8 * 3600) * 1000 ))" '.claudeAiOauth.expiresAt = \$e' "\$f" >"\$d/k" && /bin/mv "\$d/k" "\$f"
echo "\$(t) end \${GATE_ID:-x}" >>"$G_CALLS/log"
echo '{"type":"result","subtype":"success"}'
FAKE
chmod +x "$G_FAKE/claude"
G_PATH="$G_GATEBIN:$G_FAKE:$PATH"

guard() {
    case "$HOME" in "$G_TMP"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    local c
    [[ "$(PATH="$G_PATH"; hash -r; command -v claude)" == "$G_FAKE/claude" ]] || { echo "中断: claude が偽物を指していない"; exit 2; }
    /usr/bin/grep -qx '# cam49-fake-claude' "$G_FAKE/claude" || { echo "中断: 偽の claude の目印が無い"; exit 2; }
    for c in $G_GATED; do
        [[ "$(PATH="$G_PATH"; hash -r; command -v $c)" == "$G_GATEBIN/$c" ]] || { echo "中断: $c が偽物を指していない"; exit 2; }
    done
    [[ -x "$CAM" ]] || { echo "中断: cam が無い: $CAM"; exit 2; }
}

# gate <鍵> <待つファイル...> : 鍵の呼び出しを、待つファイルがそろうまで止める
gate() { local k="$1"; shift; printf '%s\n' "$@" >"$GATE_DIR/wait.$k"; }
# gate_after <鍵> <待つファイル...> : 鍵の呼び出しが本物を終えた後、戻る前に、待つファイルがそろうまで止める
gate_after() { local k="$1"; shift; printf '%s\n' "$@" >"$GATE_DIR/after.$k"; }
# wait_for <待つファイル（a|b で、どれか）> : ハーネスが合図を待つ。来なければ終了コード 2 で中断
wait_for() {
    local i f IFS='|'
    for ((i = 0; i < 200; i++)); do
        for f in $1; do [[ -e "$GATE_DIR/$f" ]] && return 0; done
        sleep 0.05
    done
    echo "中断: $1 が来なかった"; wait; exit 2
}
# harness_log <文> : 合図の記録にハーネスのしたことを書く
harness_log() { echo "$(/usr/bin/perl -MTime::HiRes=time -e 'printf "%.3f", time') harness $*" >>"$GATE_DIR/log"; }
# run_cam <ID> <cam の引数...> : 偽コマンドを PATH の先頭にして cam を走らせる。終了コードを $GATE_DIR/rc.<ID> に残す
run_cam() {
    local id="$1"; shift
    ( export GATE_ID="$id" PATH="$G_PATH"; "$CAM" "$@" >"$GATE_DIR/out.$id" 2>"$GATE_DIR/err.$id"; echo $? >"$GATE_DIR/rc.$id" )
}
# 証拠を artifacts に写す: save_evidence <名前>
G_ART="${GATE_ART:-/Users/konaito/Documents/cam/artifacts/issue-49/tla}"
save_evidence() {
    local dst="$G_ART/$1"
    rm -rf "$dst"; mkdir -p "$dst"
    cp -R "$GATE_DIR" "$dst/gate"
    [[ -f "$G_CALLS/log" ]] && cp "$G_CALLS/log" "$dst/claude-calls.log"
    [[ -n "${2:-}" ]] && printf '%s\n' "$2" >"$dst/verdict.txt"
    return 0
}
# 2つのプロファイルと大元を作る（ceo と cto。MCP a を配った後の状態）
setup_profiles() {
    local n
    printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"}},"projects":{}}' >"$HOME/.claude.json"
    for n in ceo cto; do
        mkdir -p "$HOME/.cam/profiles/$n"
        printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"}}}' >"$HOME/.cam/profiles/$n/.claude.json"
        touch "$HOME/.cam/bin/$n"
    done
}
