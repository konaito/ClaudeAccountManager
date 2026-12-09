#!/bin/bash
# S7 の反例（前提の外の入力、#64）: あるプロファイルの .claude.json の projects がオブジェクトでない（例: []）とき、
# ほかのファイルに信頼済みのフォルダかローカル MCP があると、SYNC_PLAN の `$c.projects[.]` と sync_claude_json の
# `.projects[$p].hasTrustDialogAccepted = true`、apply_share の `.projects[$p].mcpServers = ...` が
# 「Cannot index array with string」で失敗する。sync_claude_json は set -e の下で呼ばれるので、cam sync が止まり、ロックが残る。
# 偽の HOME で走らせる。終了コード: 1 = 止まった（そろわない）、0 = そろった、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"; mkdir -p "$P/ceo" "$P/cto"
printf '%s\n' '{"mcpServers":{}}' >"$HOME/.claude.json"
printf '%s\n' '{"mcpServers":{},"projects":[]}' >"$P/ceo/.claude.json"
printf '%s\n' '{"mcpServers":{},"projects":{"/w/x":{"hasTrustDialogAccepted":true,"mcpServers":{"a":{"type":"http","url":"https://v1"}}}}}' >"$P/cto/.claude.json"
"$CAM" sync ceo >"$T/out" 2>&1; e=$?
echo "cam sync ceo: 終了コード ${e}"
sed 's/^/  /' "$T/out" | head -3
lock=$([[ -d "$HOME/.cam/.sync.lock" ]] && echo 残った || echo 無い)
echo "ロック ~/.cam/.sync.lock: $lock"
for f in "$HOME/.claude.json" "$P/ceo/.claude.json" "$P/cto/.claude.json"; do
    echo "${f#$HOME/}: projects=$(jq -c '.projects' "$f")"
done
# 信頼済みのフォルダとローカル MCP が、大元とログイン済みの全プロファイルにそろったか
g=$(for f in "$HOME/.claude.json" "$P/ceo/.claude.json" "$P/cto/.claude.json"; do
    jq -c '.projects | if type == "object" then .["/w/x"] else null end | if type == "object" then {t: .hasTrustDialogAccepted, m: .mcpServers} else null end' "$f"
done | sort -u)
t=$(for f in "$P/ceo/.claude.json" "$P/cto/.claude.json"; do jq -r '.projects | if type == "object" then .["/w/x"].hasTrustDialogAccepted else null end' "$f"; done | sort -u)
m=$(for f in "$HOME/.claude.json" "$P/ceo/.claude.json" "$P/cto/.claude.json"; do jq -c '.projects | if type == "object" then .["/w/x"].mcpServers else null end' "$f"; done | sort -u | wc -l | tr -d ' ')
if [[ $e == 0 && $t == true && $m == 1 && $lock == 無い ]]; then echo "ok: 止まらずにそろった"; exit 0; fi
echo "反例: cam sync が終了コード ${e} で止まり、信頼済みのフォルダ（${t//$'\n'/,}）かローカル MCP（${m} 通り）がそろわない"
exit 1
