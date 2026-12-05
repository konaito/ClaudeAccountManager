#!/bin/bash
# S14 の反例: PER_ACCOUNT に当たる名前（例: foo.lock）で ~/.claude を「相対パスで」指すリンクは、unlink_per_account が消さない。
# unlink_per_account は readlink の文字列が "$MASTER/" で始まるかだけを見る（139行）ので、../../../.claude/foo.lock は外を指すとみなす。
# cam 自身は絶対パスでしか張らないので、このリンクは cam 以外（手作業、別の道具）が張ったときだけできる。
# 比べるため、絶対パスで指すリンク（bar.lock）は消えることも見せる。
# 偽の HOME で走らせる。終了コード: 1 = 相対リンクが残った、0 = 消えた、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
D="$HOME/.cam/profiles/ceo"; mkdir -p "$D"
printf 'master\n' >"$HOME/.claude/foo.lock"; printf 'master\n' >"$HOME/.claude/bar.lock"
ln -s ../../../.claude/foo.lock "$D/foo.lock"
ln -s "$HOME/.claude/bar.lock" "$D/bar.lock"
[[ "$(cat "$D/foo.lock")" == master ]] || abort "相対リンクが ~/.claude/foo.lock を指していない"
"$CAM" sync ceo >/dev/null 2>&1 || abort "cam sync が失敗した"
[[ -L "$D/bar.lock" ]] && echo "絶対パスのリンク bar.lock: 残った" || echo "絶対パスのリンク bar.lock: 消えた"
if [[ -L "$D/foo.lock" ]]; then
    echo "反例: 相対パスで ~/.claude/foo.lock を指すリンクが残った（-> $(readlink "$D/foo.lock")）"
    exit 1
fi
echo "ok: 相対パスのリンクも消えた"
exit 0
