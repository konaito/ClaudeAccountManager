#!/bin/bash
# S10 の再現（その3、issue #77、ロックを手放す途中で1分を超えて止まった場合）。
# #72 の cam の sync_lock_release は、rm -f "$lock/pid" をしてから rmdir "$lock" をする。この間のロックは pid の無いロックに見えるので、
# A がそこで1分を超えて止まると、B は古いロックとして消して mkdir で取る。B が mkdir してから pid を書くまでの間に A の rmdir が来ると、
# A は B の空のロックを消す。B はロックを持っているつもりのまま、ロックが無くなり、3つ目の C も mkdir で取る。B と C が同時に持つ。
# （pid を消すとロックの mtime は新しくなるので、実際に起きるのは A が rm と rmdir の間で1分を超えて止まったとき。2026-12-05 に APFS で確かめた）
# 合図（直す前と後の cam の両方で同じ所に置く）:
#   A は、ロックの名前を手放す行（#72 の cam は rmdir "$lock"、#77 で直した cam は mv "$lock" …）の前で、B が mkdir を1回終えるまで待つ
#   ハーネスは A がそこに来たら、touch -t でロックの mtime を5分前に戻し（1分の経過の代わり）、B を走らせる
#   B は mkdir を1回終えた後（成功しても失敗しても）、pid を書く前に、A が名前を手放し、C が mkdir を1回終えるまで待つ
#   ハーネスは A が名前を手放したら C を走らせる
# TLA+ の Lock_v72_mutex と Lock_v72_work の反例と同じ並び。
# 終了コード: 1 = 再現した（2つが同時に持った）、0 = 再現しない、2 = 中断（待ちの打ち切りを含む）
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
setup_profiles
guard
export GATE_MATCH="$HOME/.cam/.sync.lock"
gate A.rmdir.1 done.B.mkdir.1
gate A.mv.1 done.B.mkdir.1
gate_after B.mkdir.1 "done.A.rmdir.1|done.A.mv.1" done.C.mkdir.1
run_cam A sync ceo &
wait_for "start.A.rmdir.1|start.A.mv.1"
[[ -d "$HOME/.cam/.sync.lock" ]] || { echo "中断: A が名前を手放す前にロックが無い"; wait; exit 2; }
harness_log "A が名前を手放す行に来た。中の pid: $(cat "$HOME/.cam/.sync.lock/pid" 2>/dev/null || echo なし)"
touch -t "$(date -v-5M +%Y%m%d%H%M.%S)" "$HOME/.cam/.sync.lock"
harness_log "touch -t でロックの mtime を5分前にした（1分の経過の代わり）"
run_cam B sync cto &
wait_for "done.A.rmdir.1|done.A.mv.1"
run_cam C sync ceo &
wait
EVIDENCE=S10-release-window; source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/holders.sh"
