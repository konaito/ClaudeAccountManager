#!/bin/bash
# S2 の反例: 別の cam が新しい同期のロック（~/.cam/.sync.lock）を持っているとき、cam sync は約5秒待ってからロック無しで進む
# （sync_all_claude_json の got=0）。ロックが無いと取り込み（adopt）をしないまま、sync_claude_json の
# `.mcpServers = $m` が大元の mcpServers で全プロファイルを上書きするので、プロファイルにだけある MCP（大元にも台帳にも無い名前）が消える。
# 偽の HOME で走らせる。本物の ~/.cam・~/.claude・Keychain には触らない。
# 終了コード: 1 = 不具合あり（MCP が消えた）、0 = 直っている（b が残る）、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"
mkdir -p "$P/ceo" "$P/cto"
printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"}}}' >"$HOME/.claude.json"
printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"}}}' >"$P/ceo/.claude.json"
printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"},"b":{"type":"http","url":"https://b"}}}' >"$P/cto/.claude.json"
printf '%s\n' '["a"]' >"$HOME/.cam/mcp-distributed.json"
# 別の cam が持っている新しいロック
mkdir "$HOME/.cam/.sync.lock"

# 準備の確認: ロックは新しい（1分以内）、同期の前に cto には b がある
[[ -z "$(find "$HOME/.cam/.sync.lock" -maxdepth 0 -mmin +1)" ]] || abort "ロックが新しくない"
[[ "$(jq -c '.mcpServers | keys' "$P/cto/.claude.json")" == '["a","b"]' ]] || abort "同期の前に cto に b が無い"

start=$(date +%s)
"$CAM" sync ceo >"$T/out" 2>&1; rc=$?
echo "cam sync ceo: 終了コード ${rc}、$(( $(date +%s) - start )) 秒"
[[ -d "$HOME/.cam/.sync.lock" ]] || abort "別の cam のロックが消えた（この再現の前提が崩れた）"
for f in "$HOME/.claude.json" "$P/ceo/.claude.json" "$P/cto/.claude.json"; do
    echo "${f#$HOME/}: $(jq -c '.mcpServers | keys' "$f")"
done
if [[ "$(jq -c '.mcpServers | has("b")' "$P/cto/.claude.json")" == true ]] \
    || [[ "$(jq -c '.mcpServers | has("b")' "$HOME/.claude.json")" == true ]]; then
    echo "ok: プロファイルで足した MCP b は消えていない"
    exit 0
fi
echo "反例: ロックを取れなかった cam sync が、cto にだけあった MCP b を消した"
exit 1
