#!/bin/bash
# A2b の反例の再現（issue #49）。#61 より前の choose_of は、Fable の週枠を見るコマンドで、全モデルの週枠と Fable の週枠のうち
# 残りの少ないほうを W にし、保護枠 R もその枠のリセット時刻で決めていた。
# Fable の週枠のリセットが近いと R が小さくなり、全モデルの週枠は保護枠（15%）を割るのに通常候補（normal）として選んだ。
# #61 で、見ている週枠のそれぞれで保護枠を残せるときだけ通常候補にする形に直した（README「cam auto の選び方」の手順2）。
# 例: 全モデルの週枠 84%（残り 0.16、リセットは5日後、R7 = 0.15）、Fable の週枠 85%（残り 0.15、リセットは1時間後、R = 0.00625）。
#     W − ΔW = 0.15 − 0.02 = 0.13 ≥ R なので normal。使った後の全モデルの週枠は 0.16 − 0.02 = 0.14 < R7 = 0.15。
# 比べるため、同じ値で Fable の週枠が分からない行（9列目が -）も選ばせる。こちらは保護枠を使う（fallback）と出る。
# HOME は一時ディレクトリ、使用率は CAM_TEST_USAGE。起動するモデルは決まらない（偽 HOME にアカウントが無い）ので Fable の週枠を見る。
# 使い方: formal/repro/A2b-fable-reserve.sh   （反例が出れば終了コード 1、直れば 0）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/../.." && pwd)/cam}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" CAM_TEST_USAGE="$tmp/usage" CAM_TEST_MANAGED_SETTINGS="$tmp/none.json"
mkdir -p "$HOME/.cam/bin" "$HOME/.claude" "$tmp/work"
NOW=1795671753
echo "aa ok 0.0 84.0 0 $((NOW + 5 * 86400)) $NOW - 85.0 $((NOW + 3600))" >"$CAM_TEST_USAGE"
with=$(cd "$tmp/work" && CAM_TEST_NOW=$NOW "$CAM" usage | grep -e '^cam auto:' -e '^モデル:')
echo "aa ok 0.0 84.0 0 $((NOW + 5 * 86400)) $NOW - - 0" >"$CAM_TEST_USAGE"
without=$(cd "$tmp/work" && CAM_TEST_NOW=$NOW "$CAM" usage | grep '^cam auto:')
echo "Fable の週枠 85%（1時間後にリセット）があるとき: $with"
echo "Fable の週枠が分からないとき:                   $without"
if [[ "$with" == *"cam auto: aa"* && "$with" != *保護枠* ]]; then
    echo "FAIL 全モデルの週枠は使った後に 14% で保護枠 15% を割るのに、Fable の週枠を見ると通常候補として選ぶ"
    exit 1
fi
echo "ok   通常候補は全モデルの週枠でも保護枠を残す"
