#!/bin/bash
# S14 の反例（前提の外の入力）: ~/.claude に .cam-replaced というフォルダがあり、プロファイルにも実体の .cam-replaced があると、
# adopt がプロファイルの .cam-replaced を ~/.claude へ移す途中で、残すための .cam-replaced/<時刻>/ を移し元の中に作る。
# そのため最後の rmdir "$src"（170行）が失敗し、set -e で cam sync が終了コード 1 で止まる。あとの名前（plain など）にリンクを張らない。
# 実体のファイルは失われない（S13 は成り立つ）。~/.claude に .cam-replaced ができるのは、cam 以外が作ったときだけ。
# 偽の HOME で走らせる。終了コード: 1 = 止まってリンクを張らなかった、0 = 全部張った、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
D="$HOME/.cam/profiles/ceo"; mkdir -p "$D/.cam-replaced" "$HOME/.claude/.cam-replaced"
printf 'p\n' >"$D/.cam-replaced/c1"; printf 'm\n' >"$HOME/.claude/.cam-replaced/c1"
printf 'plain\n' >"$HOME/.claude/plain"
"$CAM" sync ceo >"$T/out" 2>&1; e=$?
echo "cam sync ceo: 終了コード ${e}"
sed 's/^/  /' "$T/out" | head -5
found=$(find "$HOME/.claude" "$D" -type f -name c1 -exec cat {} + | sort | tr '\n' ' ')
echo "c1 の中身（実体が残っているか）: ${found}"
if [[ $e == 0 && -L "$D/plain" ]]; then echo "ok: 止まらずに plain へのリンクを張った"; exit 0; fi
echo "反例: cam sync が終了コード ${e} で止まり、ceo/plain は $([[ -L "$D/plain" ]] && echo リンク || echo リンクでない)"
exit 1
