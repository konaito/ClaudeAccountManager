#!/bin/bash
# S5 の反例: プロファイルを初めて起動した（.claude.json がまだ無い）同期の直後は、何も変えずにもう1回同期しても
# ~/.cam/shared-config.json（共通の値の控え）を書き直す。
# 1回目の SYNC_PLAN は、起動するプロファイルの .claude.json がまだ無い時点で控えの files を作る（SHARE_PLAN の ledger は
# $objs、つまり読めたファイルだけ）。1回目で .claude.json ができるので、2回目は files が1つ増え、控えが前と違うとして書く。3回目は書かない。
# 書くのは cam の控えだけで、.claude.json は書かない。
# 偽の HOME で走らせる。本物の ~/.cam・~/.claude・Keychain には触らない。
# 終了コード: 1 = 2回目が控えを書いた（不具合あり）、0 = 書かなかった、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"
mkdir -p "$P/ceo" "$P/cto"
printf '%s\n' '{"mcpServers":{}}' >"$HOME/.claude.json"
printf '%s\n' '{"mcpServers":{}}' >"$P/cto/.claude.json"
# ceo は初めての起動（.claude.json が無い）
[[ ! -e "$P/ceo/.claude.json" ]] || abort "ceo に .claude.json がある"

"$CAM" sync ceo >/dev/null 2>&1 || abort "1回目の cam sync が失敗した"
[[ -f "$P/ceo/.claude.json" && -f "$HOME/.cam/shared-config.json" ]] || abort "1回目で .claude.json か控えができなかった"
st() { stat -f '%i %Fm' "$HOME/.cam/shared-config.json"; }
f1=$(jq -c '.files | map(sub(".*/home/"; "~/"))' "$HOME/.cam/shared-config.json"); s1=$(st)
"$CAM" sync ceo >/dev/null 2>&1 || abort "2回目の cam sync が失敗した"
f2=$(jq -c '.files | map(sub(".*/home/"; "~/"))' "$HOME/.cam/shared-config.json"); s2=$(st)
"$CAM" sync ceo >/dev/null 2>&1 || abort "3回目の cam sync が失敗した"
s3=$(st)
echo "1回目の後の控えの files: $f1"
echo "2回目の後の控えの files: $f2"
[[ "$s2" == "$s3" ]] && echo "3回目は控えを書かなかった" || echo "3回目も控えを書いた"
if [[ "$s1" == "$s2" ]]; then
    echo "ok: 2回目の同期は何も書かなかった"
    exit 0
fi
echo "反例: 何も変えていないのに、2回目の同期が ~/.cam/shared-config.json を書き直した"
exit 1
