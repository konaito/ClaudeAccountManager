#!/bin/bash
# S11 の再現: 古いロック（1分より古い ~/.cam/.sync.lock）を2つの cam sync が同時に見ると、
# rmdir に負けたほうが 212行の `[[ … ]] && rmdir` で set -e により止まり、同期しないまま終了コード 1 で終わる。
# 重なりは、cam が外部コマンドとして呼ぶ find・rmdir・mkdir の前で合図を待つ偽物（formal/tla/gate/gatecmd）で決め打ちにする。
# 古いロックは touch -t で mtime を5分前に戻して作る（BSD の find -mmin は mtime を見る）。
# 順序: A と B が find で古いと見る → A が rmdir → B が rmdir（失敗）→ A が mkdir。TLA+ の反例 Lock_crash_exit と同じ並び。
# 終了コード: 1 = 再現した（B が同期の前に止まった）、0 = 再現しない（直った）、2 = 中断（待ちの打ち切りを含む）
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
setup_profiles
guard
export GATE_MATCH="$HOME/.cam/.sync.lock"
mkdir "$HOME/.cam/.sync.lock"
touch -t "$(date -v-5M +%Y%m%d%H%M.%S)" "$HOME/.cam/.sync.lock"
# #72 より後の cam では、古いロックを消すのは .sync.break を取った cam だけで、負けた cam は rmdir に来ない。
# 前の版の合図（A の mkdir は B の rmdir の後）は、そこで8秒の打ち切りを待ってから進んでいた（issue #76）。
# 今の合図は、どの版でも同じ「2つが古いと見る → A が先に消す → B が消そうとする（または消す役を取れずに進む）→ A がロックを取る」に決め打ちにする。
#   B は古いと見た後、A が消す役の中で読み直す（#72 より後）か、A が消す（#72 より前）まで戻らない。これで消す役は必ず A が取る
#   A のロックの mkdir は、B の rmdir（#72 より前）か、B のロックの mkdir（#72 より後）の後。B が止まったときは B の終わりの後
gate A.rmdir.1 done.B.find.1
gate_after B.find.1 "done.A.find.2|done.A.rmdir.1"
gate B.rmdir.1 done.A.rmdir.1
gate A.mkdir.1 "done.B.rmdir.1|done.B.mkdir.1|rc.B"
run_cam A sync ceo & run_cam B sync cto & wait
rcA=$(cat "$GATE_DIR/rc.A"); rcB=$(cat "$GATE_DIR/rc.B")
echo "--- 合図の記録（時刻 秒）"; cat "$GATE_DIR/log"
echo "--- A: 終了コード ${rcA}、B: 終了コード ${rcB}"
echo "--- B の標準エラー:"; cat "$GATE_DIR/err.B"
if grep -q timeout "$GATE_DIR/log"; then
    v="中断: 待ちが打ち切られた（決めた順序にならなかった）。B の終了コード ${rcB}"
    echo "$v"; save_evidence S11 "$v"; exit 2
fi
if [[ ${rcB} != 0 && ! -e "$GATE_DIR/start.B.mkdir.1" ]]; then
    v="反例: B（cam sync cto）は古いロックの rmdir に負け、ロックを取りにも行かずに終了コード ${rcB} で止まった（S11）"
    echo "$v"; save_evidence S11 "$v"; exit 1
fi
v="再現しない: B は止まらずに進んだ（終了コード ${rcB}）"
echo "$v"; save_evidence S11 "$v"; exit 0
