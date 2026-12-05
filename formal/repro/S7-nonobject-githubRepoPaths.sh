#!/bin/bash
# S7 の反例（前提の外の入力）: あるプロファイルの .claude.json の githubRepoPaths がオブジェクトでない（例: []）とき、
# ほかのファイルに githubRepoPaths の値があると、apply_share の `.githubRepoPaths[$e.key] = $e.value` が
# 「Cannot index array with string」で失敗する。sync_claude_json は set -e の下で呼ばれるので、cam sync は終了コード 5 で止まる。
# ロックを取った後で止まるので、~/.cam/.sync.lock が残り、1分のあいだ次の cam sync はロック無しで進む（S2 の反例の条件になる）。
# SHARE_PLAN はオブジェクトでない githubRepoPaths を {} として読むが、apply_share は形を確かめずに書く。
# 偽の HOME で走らせる。終了コード: 1 = 止まった（そろわない）、0 = そろった、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"; mkdir -p "$P/ceo" "$P/cto"
printf '%s\n' '{"mcpServers":{}}' >"$HOME/.claude.json"
printf '%s\n' '{"mcpServers":{},"githubRepoPaths":[]}' >"$P/ceo/.claude.json"
printf '%s\n' '{"mcpServers":{},"githubRepoPaths":{"o/r":["/src/r"]}}' >"$P/cto/.claude.json"
"$CAM" sync ceo >"$T/out" 2>&1; e=$?
echo "cam sync ceo: 終了コード ${e}"
sed 's/^/  /' "$T/out" | head -3
echo "ロック ~/.cam/.sync.lock: $([[ -d "$HOME/.cam/.sync.lock" ]] && echo 残った || echo 無い)"
for f in "$HOME/.claude.json" "$P/ceo/.claude.json" "$P/cto/.claude.json"; do
    echo "${f#$HOME/}: githubRepoPaths=$(jq -c '.githubRepoPaths' "$f")"
done
g=$(for f in "$HOME/.claude.json" "$P/ceo/.claude.json" "$P/cto/.claude.json"; do jq -c '.githubRepoPaths | if type == "object" then . else {} end' "$f"; done | sort -u | wc -l | tr -d ' ')
if [[ $e == 0 && $g == 1 && ! -d "$HOME/.cam/.sync.lock" ]]; then echo "ok: 止まらずにそろった"; exit 0; fi
echo "反例: cam sync が終了コード ${e} で止まり、githubRepoPaths がそろわない（${g} 通り）"
exit 1
