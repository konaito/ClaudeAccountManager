#!/bin/bash
# formal/runtime の検査を全部流し直す。どれかが失敗なら 1、どれかが中断（範囲が空、偽物を指していない など）なら 2、全部通れば 0。
# 全部で 1 時間ほどかかる（refresh_check が 6480 通りで大半）。--quick を付けると refresh_check だけ小さい範囲にする。
# 各検査のログは /Users/konaito/Documents/cam/artifacts/issue-49/runtime/<名前>.log に残る。
# cambar_check は usage_check が残した JSON を読むので、usage_check の後に流す。
set -u
here="$(cd "$(dirname "$0")" && pwd)"
worst=0
for c in refresh_check usage_check re_check launcher_check cambar_check; do
    start=$(date +%s)
    if [[ $c == refresh_check && "${1:-}" == --quick ]]; then "$here/$c.sh" --quick; else "$here/$c.sh"; fi
    rc=$?
    echo "== $c: 終了コード ${rc}（$(( $(date +%s) - start )) 秒）"
    if [[ $rc == 2 ]]; then worst=2; elif [[ $rc != 0 && $worst == 0 ]]; then worst=1; fi
done
echo "== run.sh: 終了コード $worst"
exit $worst
