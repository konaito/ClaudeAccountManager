#!/bin/bash
# L3 の意図の確認の再現（issue #49）。~/.cam/bin の起動用コマンドに本人が足した行を、cam sync が消して今の形に作り直す。
# upgrade_launchers は「2行目が cam の形」のファイルを cam が作ったものとみなし、中身が今の形と違えば書き換える。
# 本人が足した行や、2行目を cam の形にした本人のスクリプトも、同じように書き換わる。
# HOME は一時ディレクトリで、本物の ~/.cam には触らない。
# 使い方: formal/repro/L3-user-line-dropped.sh   （書き換われば終了コード 1、残れば 0、中断は 2）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/../.." && pwd)/cam}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
B="$HOME/.cam/bin"; P="$HOME/.cam/profiles"
mkdir -p "$B" "$P/p3" "$HOME/.claude"; ln -s "$CAM" "$B/cam"
[[ "$B/cam" -ef "$CAM" ]] || { echo "中断: 偽 HOME の cam が試す cam を指していない"; exit 2; }
# 今の形の起動用コマンド（cam の launcher_text と同じ文面）の、exec の前に本人が1行足したもの
printf '%s\n' '#!/bin/bash' \
    "# cam: p3 は ~/.cam/profiles/p3 で起動する" \
    "\"$B/cam\" trust || true" \
    "\"$B/cam\" sync \"p3\" || true" \
    'export MY_VAR=本人が足した行' \
    "CLAUDE_CONFIG_DIR=\"$P/p3\" exec claude \"\$@\"" >"$B/p3"
chmod 755 "$B/p3"
"$B/cam" sync p3 >"$tmp/out" 2>&1; rc=$?
echo "cam sync p3 の終了コード: $rc"
cat "$tmp/out"
if ! grep -q '本人が足した行' "$B/p3"; then
    echo "FAIL 本人が ~/.cam/bin/p3 に足した行が、cam sync の後に消えた（L3 の「cam が作った」を「2行目が cam の形」と読むと、本人が足した行も書き換えの対象になる）"
    exit 1
fi
echo "ok   本人が足した行は cam sync の後も残る"
