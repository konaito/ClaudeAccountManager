#!/bin/bash
# S12 の再現（プロファイルの .claude.json）: cam sync cto が ceo の .claude.json を書き換える間（sync_claude_json が
# ファイルを読んでから mv で置き換えるまで）に、ceo で動いている Claude Code が同じファイルへ書くと、その書き込みは消える。
# 重なりは、sync_claude_json の chmod（一時ファイル）の前で cam を待たせ、その間に Claude Code の役のハーネスが書いて決め打ちにする。
# 消えた値が、その後のふつうの cam sync で戻るかも見る。README の「共通にする `.claude.json` の項目」の節で「MCP の同期では大元が勝つので、こうして古い値に戻ったファイルは次の同期で直ります」と書く既知の制限の範囲を確かめる。
# 終了コード: 1 = 再現した（Claude Code の役が書いた値が消えた）、0 = 再現しない、2 = 中断
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/s12.sh"
setup_profiles
guard
P="$HOME/.cam/profiles"
run_cam base sync ceo        # 控え（台帳と共通の値の控え）を作る、ふだんの1回
# 大元に MCP b を足す（cam sync cto が ceo の .claude.json を書き換える理由を作る）
jq '.mcpServers.b = {"type":"http","url":"https://b"}' "$HOME/.claude.json" >"$G_TMP/x" && /bin/mv "$G_TMP/x" "$HOME/.claude.json"
export GATE_MATCH="$P/ceo/.claude.json.cam."
gate A.chmod.1 harness.done
run_cam A sync cto & s12_wait_and_write A.chmod.1 "$P/ceo/.claude.json"; wait
unset GATE_MATCH
after=$(s12_check "$P/ceo/.claude.json")
run_cam again sync ceo       # その後のふつうの同期
again=$(s12_check "$P/ceo/.claude.json")
echo "--- 合図の記録（時刻 秒）"; sort -n "$GATE_DIR/log" 
echo "--- cam sync cto の終了コード: $(cat "$GATE_DIR/rc.A")"
echo "--- 重なった書き込みの後の ceo: ${after}"
echo "--- 次の cam sync ceo の後の ceo: ${again}"
echo "--- 次の cam sync ceo の後の大元: $(s12_check "$HOME/.claude.json")"
echo "--- 次の cam sync ceo の後の cto: $(s12_check "$P/cto/.claude.json")"
# 対照: 重ならないとき（Claude Code の役が先に書き終え、その後で cam sync cto が ceo を書き換える）は消えないことを確かめる
s12_write "$P/ceo/.claude.json"
jq '.mcpServers.c = {"type":"http","url":"https://c"}' "$HOME/.claude.json" >"$G_TMP/x" && /bin/mv "$G_TMP/x" "$HOME/.claude.json"
run_cam control sync cto
control=$(s12_check "$P/ceo/.claude.json")
echo "--- 対照（重ならないとき）の後の ceo: $control"
[[ "$control" != *なし* ]] || { echo "中断: 重ならないときも消えた。再現の前提が崩れている"; exit 2; }
grep -q timeout "$GATE_DIR/log" && echo "注意: 待ちが打ち切られた（決めた順序にならなかった）"
if [[ "${after}" == *なし* ]]; then
    v="反例: ceo の Claude Code が書いた値が cam sync cto の書き込みで消えた（S12）。重なりの後: ${after}。次の同期の後: ${again}"
    echo "$v"; save_evidence S12-profile "$v"; exit 1
fi
v="再現しない: ${after}"; echo "$v"; save_evidence S12-profile "$v"; exit 0
