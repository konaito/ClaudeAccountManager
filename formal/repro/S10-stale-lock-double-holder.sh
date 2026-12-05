#!/bin/bash
# S10 の再現（その1、古いロックが残っていた場合）: 2つの cam sync が同時に古いロックを見ると、
# A が rmdir→mkdir でロックを取った後に、B の 212行の rmdir が A のロックを消し、B も mkdir で取る。2つが同時にロックを持つ。
# その後、A の 227行の rmdir が B のロックを消し、B の 227行の rmdir は失敗して set -e で終了コード 1 になる。
# 順序: A・B が find で古いと見る → A rmdir → A mkdir → B rmdir（A のロックを消す）→ B mkdir → A の解放 → B の解放（失敗）。
# TLA+ の反例 Lock_crash_mutex と同じ並び（そちらは止まった cam のロックが古くなったところから始まる）。
# 古いロックは touch -t で mtime を5分前に戻して作る。
# 終了コード: 1 = 再現した（2つが同時に持った）、0 = 再現しない、2 = 中断
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
setup_profiles
guard
export GATE_MATCH="$HOME/.cam/.sync.lock"
mkdir "$HOME/.cam/.sync.lock"
touch -t "$(date -v-5M +%Y%m%d%H%M.%S)" "$HOME/.cam/.sync.lock"
gate A.rmdir.1 done.B.find.1
gate B.rmdir.1 done.A.mkdir.1
gate A.rmdir.2 done.B.mkdir.1      # A は B がロックを取るまで同期の中にとどまる
gate B.rmdir.2 done.A.rmdir.2
run_cam A sync ceo & run_cam B sync cto & wait
EVIDENCE=S10-stale; source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/holders.sh"
