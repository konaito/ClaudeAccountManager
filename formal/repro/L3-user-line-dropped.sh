#!/bin/bash
# L3 の読み方の確かめ（issue #49、#73）。~/.cam/bin の起動用コマンドに本人が足した行を、cam sync が消して今の形に作り直す。
# upgrade_launchers は「2行目が cam の形」のファイルを cam が作ったものとみなし、中身が今の形と違えば丸ごと書き換える。
# 本人が足した行や、2行目を cam の形にした本人のスクリプトも、同じように書き換わる。
# 本人が #73 でこれを意図どおりと決め、README に「手で行を足さない」と書いた。なので、足した行が消えるのが見込みどおり。
# ほかの formal/repro と違い、今の cam で終了コード 0 になる（run_all.sh の見込みも 0）。
# HOME は一時ディレクトリで、本物の ~/.cam には触らない。
# 使い方: formal/repro/L3-user-line-dropped.sh   （足した行が消えて今の形になれば 0、残るか今の形でなければ 1、中断は 2）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/../.." && pwd)/cam}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp"
B="$HOME/.cam/bin"; P="$HOME/.cam/profiles"
mkdir -p "$B" "$P/p3" "$HOME/.claude"; ln -s "$CAM" "$B/cam"
[[ "$B/cam" -ef "$CAM" ]] || { echo "中断: 偽 HOME の cam が試す cam を指していない"; exit 2; }
# 今の形の起動用コマンド（cam の launcher_text_v と同じ文面。#84 で前段を cam sync <名前> --trust の1行にした。
# #95 で継いだトークンの変数を外す行と、setup-token のトークンを Keychain から読む行を足した。
# #101 段2 で前段を、裏で起動した cam sync <名前> --trust --bg から1行を読む形にした）
current() {
    printf '%s\n' '#!/bin/bash' \
        "# cam: p3 は ~/.cam/profiles/p3 で起動する" \
        "IFS= read -r _ < <(\"$B/cam\" sync \"p3\" --trust --bg &) || true" \
        "unset CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR CLAUDE_CODE_OAUTH_REFRESH_TOKEN" \
        "if [[ -f \"$HOME/.cam/setup-token/p3\" ]]; then" \
        "    t=\$(security find-generic-password -s cam-setup-token -a \"p3\" -w 2>/dev/null) || t=\"\"" \
        "    re='^sk-ant-oat01-[A-Za-z0-9_-]{20,}\$'" \
        "    [[ \"\$t\" =~ \$re ]] || { echo \"cam: p3 の setup-token を Keychain から読めません。cam token p3 で入れ直すか、cam token p3 --remove で /login に戻してください\" >&2; exit 1; }" \
        "    export CLAUDE_CODE_OAUTH_TOKEN=\"\$t\"" \
        "fi" \
        "CLAUDE_CONFIG_DIR=\"$P/p3\" exec claude \"\$@\""
}
# その exec の前に、本人が1行足したもの
current | sed '$i\
export MY_VAR=本人が足した行
' >"$B/p3"
chmod 755 "$B/p3"
grep -q '本人が足した行' "$B/p3" || { echo "中断: 足した行を置けなかった"; exit 2; }
"$B/cam" sync p3 >"$tmp/out" 2>&1; rc=$?
echo "cam sync p3 の終了コード: $rc"
cat "$tmp/out"
if grep -q '本人が足した行' "$B/p3"; then
    echo "FAIL 本人が ~/.cam/bin/p3 に足した行が、cam sync の後も残った（#73 で決めた「丸ごと作り直す」に合わない）"
    exit 1
fi
if [[ "$(cat "$B/p3")" != "$(current)" ]]; then
    echo "FAIL ~/.cam/bin/p3 が今の形になっていない"
    exit 1
fi
echo "ok   本人が足した行は消え、~/.cam/bin/p3 は今の形に作り直された（#73 で意図どおりと決めた動き）"
