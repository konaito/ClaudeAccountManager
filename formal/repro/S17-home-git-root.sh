#!/bin/bash
# S17 の反例だったもの（issue #70）: ホームフォルダに .git がある（dotfiles を ~/.git で管理する使い方）とき、
# ホームの下の git でないフォルダ（例: ~/proj）で起動すると、trust_cwd の書く先はいちばん近い .git のあるホームになる。
# 00d59a1〜7106bbb の trust_cwd は「書く先がホームなら書かない」ので、どのファイルにも何も書かず、起動したフォルダから
# .git までの範囲（~/proj、~）はどこも信頼済みにならなかった（終了コード 1）。#70 で、書く先がホームになるときは
# 起動したフォルダ（~/proj）を書くと決めた。Claude Code 2.1.340 は ~/proj を信頼済みにすると確認画面を出さない（PR に実測）。
# 偽の HOME で走らせる。終了コード: 1 = 範囲が信頼済みにならなかった、0 = なった、2 = 準備の失敗
set -u
. "$(dirname "$0")/../sync/lib.sh"
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"; mkdir -p "$P/ceo" "$HOME/.git" "$HOME/proj"
printf '%s\n' '{"projects":{}}' >"$HOME/.claude.json"
printf '%s\n' '{"projects":{}}' >"$P/ceo/.claude.json"
(cd "$HOME/proj" && "$CAM" trust) >"$T/out" 2>&1; e=$?
echo "cam trust（~/proj で）: 終了コード ${e}"
h=$(cd "$HOME" && pwd -P)
for f in "$HOME/.claude.json" "$P/ceo/.claude.json"; do
    echo "${f#$HOME/}: projects の鍵 $(jq -c --arg h "$h" '.projects | keys | map(sub("^" + $h; "~"))' "$f")"
done
ok=1
for f in "$HOME/.claude.json" "$P/ceo/.claude.json"; do
    [[ "$(jq --arg a "$h/proj" --arg b "$h" '.projects[$a].hasTrustDialogAccepted == true or .projects[$b].hasTrustDialogAccepted == true' "$f")" == true ]] || ok=0
done
if [[ $ok == 1 ]]; then echo "ok: 範囲（~/proj か ~）が信頼済みになった"; exit 0; fi
echo "反例: ~/.git があると、~/proj で起動しても範囲（~/proj、~）のどこも信頼済みにならない"
exit 1
