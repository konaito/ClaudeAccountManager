#!/bin/bash
# S10 の再現（その1、古いロックが残っていた場合）: 2つの cam sync が同時に古いロックを見ると、
# A が rmdir→mkdir でロックを取った後に、B の 212行の rmdir が A のロックを消し、B も mkdir で取る。2つが同時にロックを持つ。
# その後、A の 227行の rmdir が B のロックを消し、B の 227行の rmdir は失敗して set -e で終了コード 1 になる。
# 順序: A・B が find で古いと見る → A rmdir → A mkdir → B rmdir（A のロックを消す）→ B mkdir → A の解放 → B の解放（失敗）。
# TLA+ の反例 Lock_crash_mutex と同じ並び（そちらは止まった cam のロックが古くなったところから始まる）。
# 古いロックは touch -t で mtime を5分前に戻して作る。
# 終了コード: 1 = 再現した（2つが同時に持った）、0 = 再現しない、2 = 中断（待ちの打ち切りを含む）
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
setup_profiles
guard
export GATE_MATCH="$HOME/.cam/.sync.lock"
mkdir "$HOME/.cam/.sync.lock"
touch -t "$(date -v-5M +%Y%m%d%H%M.%S)" "$HOME/.cam/.sync.lock"
# 合図はどの版でも同じ「2つが古いと見る → A が消して取る → B が消そうとする」に決め打ちにする（issue #76）。
# 前の版の合図（B の rmdir は A の mkdir の後）は、#72 より後の cam では B が先に .sync.break を取る回があり、
# そのときは待ちの打ち切りを経て進んでいた。今は B を、古いと見た後、A がロックを取るまで止める。
# #72 より後の cam の B は、消す役の中で読み直して A のロックを消さない。#72 より前の cam の B は A のロックを消して取る。
gate A.rmdir.1 done.B.find.1
gate_after B.find.1 done.A.mkdir.1
gate A.rmdir.2 done.B.mkdir.1      # A は B がロックの mkdir を1回終えるまで同期の中にとどまる（#72 より前と #72 の cam の解放）
gate A.mv.1 done.B.mkdir.1         # 同じ（#77 で直した cam の解放）
gate B.rmdir.2 done.A.rmdir.2
run_cam A sync ceo & run_cam B sync cto & wait
EVIDENCE=S10-stale; source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/holders.sh"
