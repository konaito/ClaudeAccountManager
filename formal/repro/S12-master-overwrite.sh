#!/bin/bash
# S12 の再現（大元の ~/.claude.json）: cam trust（起動用コマンドが毎回呼ぶ trust_cwd）が ~/.claude.json を書き換える間
# （jq がファイルを読んでから mv で置き換えるまで）に、~/.claude で動いている Claude Code が同じファイルへ書くと、その書き込みは消える。
# 重なりは、trust_cwd の chmod（一時ファイル）の前で cam を待たせ、その間に Claude Code の役のハーネスが書いて決め打ちにする。
# 消えた値が、その後のふつうの cam sync で戻るかも見る。
# 終了コード: 1 = 再現した、0 = 再現しない、2 = 中断
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/s12.sh"
setup_profiles
guard
P="$HOME/.cam/profiles"
run_cam base sync ceo
mkdir -p "$G_TMP/work/newdir"
export GATE_MATCH="$HOME/.claude.json.cam."
gate A.chmod.1 harness.done
( cd "$G_TMP/work/newdir" && run_cam A trust ) & s12_wait_and_write A.chmod.1 "$HOME/.claude.json"; wait
unset GATE_MATCH
after=$(s12_check "$HOME/.claude.json")
trusted_new=$(jq -r --arg k "$G_TMP/work/newdir" '.projects[$k].hasTrustDialogAccepted // false' "$HOME/.claude.json")
run_cam again sync ceo
again=$(s12_check "$HOME/.claude.json")
echo "--- 合図の記録（時刻 秒）"; sort -n "$GATE_DIR/log"
echo "--- cam trust の終了コード: $(cat "$GATE_DIR/rc.A")、cam trust が書いた信頼（newdir）: $trusted_new"
echo "--- 重なった書き込みの後の大元: ${after}"
echo "--- 次の cam sync ceo の後の大元: ${again}"
echo "--- 次の cam sync ceo の後の ceo: $(s12_check "$P/ceo/.claude.json")"
# 対照: 重ならないとき（Claude Code の役が先に書き終え、その後で別のフォルダで cam trust）は消えないことを確かめる
s12_write "$HOME/.claude.json"
mkdir -p "$G_TMP/work/newdir2"
( cd "$G_TMP/work/newdir2" && run_cam control trust )
control=$(s12_check "$HOME/.claude.json")
echo "--- 対照（重ならないとき）の後の大元: $control"
[[ "$control" != *なし* ]] || { echo "中断: 重ならないときも消えた。再現の前提が崩れている"; exit 2; }
grep -q timeout "$GATE_DIR/log" && echo "注意: 待ちが打ち切られた（決めた順序にならなかった）"
if [[ "${after}" == *なし* ]]; then
    v="反例: ~/.claude.json に Claude Code が書いた値が cam trust の書き込みで消えた（S12）。重なりの後: ${after}。次の同期の後: ${again}"
    echo "$v"; save_evidence S12-master "$v"; exit 1
fi
v="再現しない: ${after}"; echo "$v"; save_evidence S12-master "$v"; exit 0
