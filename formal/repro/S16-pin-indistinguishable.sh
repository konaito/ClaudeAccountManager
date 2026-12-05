#!/bin/bash
# S16 の反例（README「/model と effort」に既知の制限として書いてある場合）。
# cam は settings.json の model に既定のモデルを書き、書いた値を ~/.cam/model-pin に控える。
# 本人が /model で控えと同じモデル（m-old）を選ぶと、cam は自分が書いた値と見分けられない（model_plan）。
# そのあと Claude Code の既定のモデルが m-new に変わると、cam は本人が選んだ m-old を m-new に書き換える。
# 偽の HOME で走らせる。本物の ~/.cam・~/.claude・Keychain には触らない。
# 終了コード: 1 = 本人の選んだモデルを書き換えた（既知の制限が残っている）、0 = 書き換えなかった、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"
mkdir -p "$P/ceo" "$HOME/.claude/cache/model-catalog"
printf '%s\n' '{"mcpServers":{}}' >"$HOME/.claude.json"
printf '%s\n' '{"mcpServers":{}}' >"$P/ceo/.claude.json"
# 前の同期で cam が書いた既定のモデル m-old と、その控え。本人はそのあと /model で m-old を選んだ（ファイルの中身は同じ）
printf '%s\n' '{"effortLevel":"high","model":"m-old"}' >"$HOME/.claude/settings.json"
printf '%s\n' m-old >"$HOME/.cam/model-pin"
# Claude Code の既定のモデルが m-new に変わった（公開カタログの控え。tests/share_all_test.sh と同じ形）
printf '{"source":"hosted","version":2,"document":{"surfaces":{"cc":{"model_selector_state":[{"id":"cc","model":"%s","selection_source":"global_default"}]}}}}\n' m-new \
    >"$HOME/.claude/cache/model-catalog/published-abc.json"

[[ "$(jq -r .model "$HOME/.claude/settings.json")" == m-old ]] || abort "同期の前の model が m-old ではない"

"$CAM" sync ceo >"$T/out" 2>&1; rc=$?
echo "cam sync ceo: 終了コード ${rc}"
sed 's/^/  /' "$T/out"
after=$(jq -r .model "$HOME/.claude/settings.json")
echo "settings.json の model: m-old → $after"
if [[ "$after" == m-old ]]; then
    echo "ok: 本人が選んだ m-old を書き換えなかった"
    exit 0
fi
echo "反例（既知）: 本人が /model で選んだ m-old を、控えと同じなので cam が既定の $after に書き換えた"
exit 1
