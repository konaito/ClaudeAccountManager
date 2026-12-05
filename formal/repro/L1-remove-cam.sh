#!/bin/bash
# L1 の反例の再現（issue #49）。cam remove cam が ~/.cam/bin/cam（cam 本体へのリンク）を消す。
# cam add は cam という名前を断り（cmd_add）、cam refresh も cam を名前として受け付けない（cmd_refresh）が、cmd_remove は断らない。
# HOME は一時ディレクトリで、本物の ~/.cam には触らない。
# 使い方: formal/repro/L1-remove-cam.sh   （反例が出れば終了コード 1、直れば 0、中断は 2）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/../.." && pwd)/cam}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
mkdir -p "$HOME/.cam/bin"; ln -s "$CAM" "$HOME/.cam/bin/cam"
[[ "$HOME/.cam/bin/cam" -ef "$CAM" ]] || { echo "中断: 偽 HOME の cam が試す cam を指していない"; exit 2; }
"$HOME/.cam/bin/cam" remove cam; rc=$?
echo "cam remove cam の終了コード: $rc"
if [[ ! -e "$HOME/.cam/bin/cam" && ! -L "$HOME/.cam/bin/cam" ]]; then
    echo "FAIL cam remove cam で ~/.cam/bin/cam が消えた（起動用コマンドの cam trust・cam sync と cam auto が動かなくなる）"
    exit 1
fi
echo "ok   cam remove cam は cam 本体を消さない"
