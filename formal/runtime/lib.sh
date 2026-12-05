#!/bin/bash
# formal/runtime の検査が共通に使う部品。source して使う。
# HOME を一時ディレクトリに替え、Keychain・API・ps・managed settings を CAM_TEST_* でふさぎ、
# PATH の先頭に偽の claude を置く。本物の cam（~/Documents/cam/cam）、~/.cam、Keychain、API には触らない。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CAM="$ROOT/cam"
EVID="${CAM49_EVID:-/Users/konaito/Documents/cam/artifacts/issue-49/runtime}"
mkdir -p "$EVID"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
export HOME="$tmp/home"
export CAM_TEST_KEYCHAIN="$tmp/keychain"
export CAM_TEST_PS="$tmp/ps"
export CAM_TEST_MANAGED_SETTINGS="$tmp/managed-settings.json"
FAKE="$tmp/fakebin"
CALLS="$tmp/calls"
MARK="# cam-test-fake"
mkdir -p "$FAKE" "$CALLS"
export PATH="$FAKE:$PATH"
NOW=$(date +%s)
pass=0; fail=0

# 偽の claude。呼ばれるたびに $CALLS/<回数>/ に引数・cwd・cwd の中身の数・標準入力・環境変数・名前を残し、
# $tmp/mode が extend なら Keychain の代わりのファイルの expiresAt を8時間後にする（noop なら何もしない）。
# CLAUDE_CONFIG_DIR が無ければ $tmp/default_name の名前のファイルを書き換える。
cat >"$FAKE/claude" <<EOF
#!/bin/bash
# cam-test-fake-claude
n=\$(( \$(ls "$CALLS" 2>/dev/null | wc -l) + 1 ))
d="$CALLS/\$n"; mkdir -p "\$d"
printf '%s\n' "\$@" >"\$d/args"
pwd -P >"\$d/pwd"
ls -A | wc -l | tr -d ' ' >"\$d/entries"
cat >"\$d/stdin"
env >"\$d/env"
if [[ -n "\${CLAUDE_CONFIG_DIR:-}" ]]; then name=\${CLAUDE_CONFIG_DIR##*/}; else name=\$(cat "$tmp/default_name" 2>/dev/null); fi
echo "\$name" >"\$d/name"
f="$tmp/keychain/\$name"
if [[ "\$(cat "$tmp/mode" 2>/dev/null)" == extend && -f "\$f" ]]; then
    jq -c --argjson e "\$(( (\$(date +%s) + 8 * 3600) * 1000 ))" '.claudeAiOauth.expiresAt = \$e' "\$f" >"\$f.t" && mv "\$f.t" "\$f"
fi
echo '{"type":"result","subtype":"success","num_turns":0}'
exit 0
EOF
chmod +x "$FAKE/claude"
echo noop >"$tmp/mode"

# 走らせる前の確かめ。HOME が一時ディレクトリで、claude が偽物を指す（無いはずの回は none を渡す）。
# ~/.cam/bin に偽物でないコマンドがあれば中断する（L3 の検査は guard_bin_skip=1 で ~/.cam/bin の確かめを外す）
guard() {
    local f
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ -n "${CAM_TEST_KEYCHAIN:-}" && -n "${CAM_TEST_PS:-}" ]] || { echo "中断: CAM_TEST_KEYCHAIN か CAM_TEST_PS が無い"; exit 2; }
    if [[ "${1:-fake}" == none ]]; then
        [[ -z "$(command -v claude)" ]] || { echo "中断: claude が見つかる: $(command -v claude)"; exit 2; }
    else
        [[ "$(command -v claude)" == "$FAKE/claude" ]] || { echo "中断: claude が偽物を指していない: $(command -v claude)"; exit 2; }
        grep -qx '# cam-test-fake-claude' "$(command -v claude)" || { echo "中断: 偽の claude の目印が無い"; exit 2; }
    fi
    [[ "${guard_bin_skip:-0}" == 1 ]] && return 0
    for f in "$HOME/.cam/bin"/*; do
        [[ -e "$f" ]] || continue
        [[ "${f##*/}" == cam ]] && continue
        [[ -s "$f" ]] || continue   # 空のファイル（名前だけのコマンド）は起動されない検査でだけ置く
        grep -qx "$MARK" "$f" || { echo "中断: 偽物ではないコマンドがある: $f"; exit 2; }
    done
}

# check <説明> <実際の値> <期待する値>。失敗だけを出し、全部を証拠のログに残す
LOG="${LOG:-/dev/null}"
check() {
    if [[ "$2" == "$3" ]]; then
        pass=$((pass + 1)); echo "ok   $1" >>"$LOG"
    else
        fail=$((fail + 1)); printf 'FAIL %s\n     want: %s\n     got:  %s\n' "$1" "$3" "$2" | tee -a "$LOG"
    fi
}
calls() { ls "$CALLS" | wc -l | tr -d ' '; }

# key <名前> <expiresAt の秒か none> <refreshTokenExpiresAt の秒か none> [accessToken]
key() {
    local e r
    mkdir -p "$CAM_TEST_KEYCHAIN"
    if [[ "$2" == none ]]; then e=null; else e=$(( $2 * 1000 )); fi
    if [[ "$3" == none ]]; then r=null; else r=$(( $3 * 1000 )); fi
    jq -cn --argjson e "$e" --argjson r "$r" --arg t "${4-at}" \
        '{claudeAiOauth: ({accessToken: $t, refreshToken: "old", expiresAt: $e, refreshTokenExpiresAt: $r} | with_entries(select(.value != null)))}' \
        >"$CAM_TEST_KEYCHAIN/$1"
}

# cam の関数だけを使うため、末尾の case より前を読む（cam は書き換えない）
cam_functions() { sed -n '1,/^case "\${1:-}" in$/p' "$CAM" | sed '$d'; }

finish() {
    echo "$1: pass=$pass fail=$fail" | tee -a "$LOG"
    [[ $fail -eq 0 ]]
}
