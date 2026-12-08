#!/bin/bash
# S14 の確認（#69）: プロファイルに元からある、~/.claude の外を指すリンクは、PER_ACCOUNT に当たらない名前でも
# ~/.claude へのリンクに張り替えない。sync_profile の `if [[ -L "$dir/$f" ]]; then continue` がリンクなら何でも飛ばすため。
# #69 で、本人が dotfiles などへ張ったリンクを残すのを意図どおりと決めた（README「共通にするもの」）。張り替えると、
# 本人がそのアカウントだけ別の設定を使う手段が無くなり、張ったリンクが起動のたびに黙って戻される。残せば、リンクを消すだけで
# 次の同期から共通に戻せる。この再現は、リンクが残り、指す先の中身が変わらないことを確かめる。
# 偽の HOME で走らせる。終了コード: 0 = 外を指すリンクが残った（意図どおり）、1 = 張り替えた・中身が変わった、2 = 準備の失敗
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
echo "指す先の中身: $(cat "$T/elsewhere/settings.json")、~/.claude/settings.json: $(cat "$HOME/.claude/settings.json")"
if [[ "$t" == "$T/elsewhere/settings.json" && "$(cat "$T/elsewhere/settings.json")" == '{"from":"elsewhere"}' \
      && "$(cat "$HOME/.claude/settings.json")" == '{"from":"master"}' ]]; then
    echo "ok: 外を指すリンクを残した（#69 で意図どおりと決めた）"
    exit 0
fi
echo "反例: 外を指すリンクを張り替えたか、中身が変わった（#69 で決めた「残す」に合わない）"
exit 1
