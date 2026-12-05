#!/bin/bash
# S10 の再現（その2、ロックを60秒を超えて持っている場合）: A がロックを持ったまま1分を超えても、後から来た B は A のロックを消さない。
# #72 より前の cam は、ロックの中に持ち主の情報が無いので、B は A のロックを「止まった cam の残り」とみなして消し、自分も mkdir で取った。
# 2つが同時にロックを持つ（TLA+ の Lock.tla では、#72 より前のモデルの Lock_holdover_mutex だった並び）。
# A は、ロックを手放し始める行（#72 の cam は rm -f "$lock/pid"、#77 で直した cam は mv "$lock" …、#72 より前の cam は rmdir "$lock"）の
# 前で、B が mkdir を1回終えるまで待つ。このとき A の pid はまだロックの中にある（#72 より前の cam には pid が無い）。
# 1分の経過は、A がそこで待っている間に touch -t でロックの mtime を5分前に戻して作る。
# 以前は A が mkdir を終えた直後に touch していたので、A が先に pid を消していると #77 の並びになり、結果が回ごとに変わった（issue #76・#77）。
# pid を消した後で1分を超える並びは S10-release-window-double-holder.sh で見る。
# 終了コード: 1 = 再現した（2つが同時に持った）、0 = 再現しない、2 = 中断（待ちの打ち切りを含む）
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
setup_profiles
guard
export GATE_MATCH="$HOME/.cam/.sync.lock"
gate A.rm.1 done.B.mkdir.1
gate A.mv.1 done.B.mkdir.1
gate A.rmdir.1 done.B.mkdir.1
run_cam A sync ceo &
wait_for "start.A.rm.1|start.A.mv.1|start.A.rmdir.1"
[[ -d "$HOME/.cam/.sync.lock" ]] || { echo "中断: A が手放し始める前にロックが無い"; wait; exit 2; }
touch -t "$(date -v-5M +%Y%m%d%H%M.%S)" "$HOME/.cam/.sync.lock"
harness_log "touch -t でロックの mtime を5分前にした（1分の経過の代わり）。中の pid: $(cat "$HOME/.cam/.sync.lock/pid" 2>/dev/null || echo なし)"
run_cam B sync cto &
wait
EVIDENCE=S10-holdover; source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/holders.sh"
