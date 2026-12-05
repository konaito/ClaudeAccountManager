#!/bin/bash
# S6 の反例: 共通の項目に明示的な null（例: "theme": null）があるファイルは、SYNC_PLAN の書くファイルの一覧（need）に入らないが、
# sync_claude_json（apply_share）を当てると中身が変わる（null のキーを消す）。
# SHARE_PLAN の topof は null を「無い」と同じに扱い、need の判定（.top != $top）は同じとみなす。apply_share は c.top の null を
# 「消す」と読み、has(key) なら del する。意味の上ではどちらも既定なので、Claude Code の動きは変わらない（影響なし）。
# 偽の HOME で走らせる。本物の ~/.cam・~/.claude・Keychain には触らない。
# 終了コード: 1 = need と、中身が変わるファイルがずれた、0 = 一致した、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"
mkdir -p "$P/ceo" "$P/cto"
printf '%s\n' '{"mcpServers":{}}' >"$HOME/.claude.json"
printf '%s\n' '{"mcpServers":{},"theme":null}' >"$P/cto/.claude.json"
# ceo は初めての起動。共通の値（c）が計画に出て、書くファイルに当てられる回にする

# 本物の cam sync の前に、計画の need と、全ファイルに sync_claude_json を当てたときに変わるファイルを比べる（偽 HOME の写しで）
cp -Rp "$HOME" "$T/ana"
res=$(
    export HOME="$T/ana"
    source_cam
    plan=$(sync_plan 1 1 1) || abort "sync_plan が失敗した"
    { IFS= read -r add; IFS= read -r keys; IFS= read -r mcp; IFS= read -r trusted; IFS= read -r c; } <<<"$plan"
    need=$(tail -n +8 <<<"$plan" | sed "s|^$HOME/||" | tr '\n' ' ')
    i0=$(stat -f %i "$PROFILES/cto/.claude.json")
    sync_claude_json "$PROFILES/cto" "$mcp" "$trusted" "$c"
    i1=$(stat -f %i "$PROFILES/cto/.claude.json")
    echo "need（ceo は初めての起動なので別に書く）: ${need:-（なし）}"
    echo "c.top.theme: $(jq -c '.top.theme' <<<"$c")"
    [[ "$i0" != "$i1" ]] && echo "cto に sync_claude_json を当てると: 書き換わる（$(jq -c '{theme}' "$PROFILES/cto/.claude.json") 、has(theme)=$(jq 'has("theme")' "$PROFILES/cto/.claude.json")）" \
        || echo "cto に sync_claude_json を当てると: 変わらない"
    [[ " $need " == *" .cam/profiles/cto/.claude.json "* ]] && echo NEED=1 || echo NEED=0
    [[ "$i0" != "$i1" ]] && echo CHANGED=1 || echo CHANGED=0
)
grep -v '^NEED=\|^CHANGED=' <<<"$res"
"$CAM" sync ceo >/dev/null 2>&1 || abort "cam sync が失敗した"
echo "本物の cam sync の後の cto: has(theme)=$(jq 'has("theme")' "$P/cto/.claude.json")、ceo: has(theme)=$(jq 'has("theme")' "$P/ceo/.claude.json")"
need=$(grep -o 'NEED=[01]' <<<"$res" | cut -d= -f2); changed=$(grep -o 'CHANGED=[01]' <<<"$res" | cut -d= -f2)
[[ -n "$need" && -n "$changed" ]] || abort "解析の結果を読めない"
if [[ "$need" == "$changed" ]]; then
    echo "ok: need と中身が変わるファイルが一致した"
    exit 0
fi
echo "反例: cto は need に入らない（NEED=${need}）のに、sync_claude_json を当てると中身が変わる（CHANGED=${changed}）"
exit 1
