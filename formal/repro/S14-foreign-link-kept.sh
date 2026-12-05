#!/bin/bash
# S14 の反例（意図の確認が要る）: プロファイルに元からある、~/.claude の外を指すリンクは、PER_ACCOUNT に当たらない名前でも
# ~/.claude へのリンクに張り替えない。sync_profile の `if [[ -L "$dir/$f" ]]; then continue`（194行）がリンクなら何でも飛ばすため。
# 本人が dotfiles などへ張ったリンクを残す意図かもしれない。S14 の文面（それ以外の名前は ~/.claude へのリンクになる）とは合わない。
# 偽の HOME で走らせる。終了コード: 1 = 外を指すリンクが残った、0 = ~/.claude へのリンクになった、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
D="$HOME/.cam/profiles/ceo"; mkdir -p "$D" "$T/elsewhere"
printf '{"from":"master"}\n' >"$HOME/.claude/settings.json"
printf '{"from":"elsewhere"}\n' >"$T/elsewhere/settings.json"
ln -s "$T/elsewhere/settings.json" "$D/settings.json"
[[ -L "$D/settings.json" ]] || abort "リンクを張れなかった"
"$CAM" sync ceo >/dev/null 2>&1 || abort "cam sync が失敗した"
t=$(readlink "$D/settings.json")
echo "同期の後の ceo/settings.json -> ${t#$T/}"
[[ "$t" == "$HOME/.claude/settings.json" ]] && { echo "ok: ~/.claude/settings.json へのリンクになった"; exit 0; }
echo "反例: ceo/settings.json は ~/.claude の外を指すリンクのまま（S14 の「~/.claude へのリンクになる」に合わない）"
exit 1
