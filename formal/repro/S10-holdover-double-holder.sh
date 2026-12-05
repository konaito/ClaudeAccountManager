#!/bin/bash
# S10 の再現（その2、ロックを60秒を超えて持っている場合）: A がロックを持ったまま1分を超えると、後から来た B は
# A のロックを「止まった cam の残り」とみなして 212行で消し、自分も mkdir で取る。2つが同時にロックを持つ。
# その後、A の 227行の rmdir が B のロックを消し、B の 227行の rmdir は失敗して set -e で終了コード 1 になる。
# 1分の経過は、A がロックを取った後に touch -t でロックの mtime を5分前に戻して作る（A は解放の rmdir の前で待たせる）。
# TLA+ の反例 Lock_holdover_mutex と同じ並び。
# 終了コード: 1 = 再現した（2つが同時に持った）、0 = 再現しない、2 = 中断
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
setup_profiles
guard
export GATE_MATCH="$HOME/.cam/.sync.lock"
gate A.rmdir.1 done.B.mkdir.1      # A の解放（ロックが無い状態から始めたので、A の1回目の rmdir は 227行）
gate B.rmdir.2 done.A.rmdir.1
run_cam A sync ceo &
for ((i = 0; i < 200; i++)); do [[ -e "$GATE_DIR/done.A.mkdir.1" ]] && break; sleep 0.05; done
[[ -e "$GATE_DIR/done.A.mkdir.1" ]] || { echo "中断: A がロックを取らなかった"; wait; exit 2; }
touch -t "$(date -v-5M +%Y%m%d%H%M.%S)" "$HOME/.cam/.sync.lock"
echo "$(/usr/bin/perl -MTime::HiRes=time -e 'printf "%.3f", time') harness touch -t でロックの mtime を5分前にした（1分の経過の代わり）" >>"$GATE_DIR/log"
run_cam B sync cto &
wait
EVIDENCE=S10-holdover; source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/holders.sh"
