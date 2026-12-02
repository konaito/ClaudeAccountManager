#!/bin/bash
# cam sync が、トークンの使い先以外を全プロファイルと ~/.claude.json で共通にする試験（issue #45）。
# 対象: .claude.json の /config の項目（許可リスト）、projects[].mcpServers（ローカル MCP）、
# githubRepoPaths、projects[].hasClaudeMdExternalIncludesApproved、settings.json の model（/model の既定）。
# HOME を一時ディレクトリに替えて動かす。Keychain は使わないはずなので、security を「呼ばれたら記録する偽物」に替え、
# 呼ばれていないことも確かめる。本物の ~/.cam・~/.claude・Keychain には触らない。
# 使い方: tests/share_all_test.sh   （失敗があれば終了コード 1、中断は 2）
set -u
CAM="$(cd "$(dirname "$0")/.." && pwd)/cam"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
real_home="$HOME"
export HOME="$tmp/home"
mkdir -p "$HOME"
tmproot=$(cd "${TMPDIR:-/tmp}" && pwd -P)
if [[ "$HOME" == "$real_home" || "$HOME" != "$tmproot"/* ]]; then
    echo "中断: HOME が一時ディレクトリではありません: $HOME" >&2; exit 2
fi
P="$HOME/.cam/profiles"
B="$HOME/.cam/bin"
FAKE="$tmp/fakebin"
mkdir -p "$FAKE"
cat >"$FAKE/security" <<EOF
#!/bin/bash
# cam-test-fake-security
echo "\$*" >>"$tmp/security-calls"
exit 44
EOF
chmod +x "$FAKE/security"
jqdir=$(dirname "$(command -v jq)")
export PATH="$FAKE:$B:$jqdir:/usr/bin:/bin:/usr/sbin:/sbin"
case ":$PATH:" in *":$real_home/.cam/bin:"*) echo "中断: PATH に本物の ~/.cam/bin が残っています" >&2; exit 2 ;; esac
[[ "$(command -v security)" == "$FAKE/security" ]] || { echo "中断: security が偽物を指していない: $(command -v security)" >&2; exit 2; }
grep -qx '# cam-test-fake-security' "$(command -v security)" || { echo "中断: 偽の security の目印が無い" >&2; exit 2; }

check() {  # check <説明> <jq の式> <ファイル> <期待値>
    local got
    got=$(jq -c "$2" "$3" 2>/dev/null)
    if [[ "$got" == "$4" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $4"; echo "     got:  $got"; fail=1; fi
}
ok() { echo "ok   $1"; }
ng() { echo "FAIL $1"; fail=1; }
sync() { "$CAM" sync "$1" >"$tmp/out" 2>&1; }
edit() {  # edit <ファイル> <jq の式>。Claude Code と同じく一時ファイルに書いてから置き換える
    jq "$2" "$1" >"$tmp/x" && mv "$tmp/x" "$1"
    # 変更時刻で勝ち負けを決めるので、続けて書いたファイルの時刻が同じにならないようにする
    sleep 0.02
}
all_files() { printf '%s\n' "$HOME/.claude.json" "$P/ceo/.claude.json" "$P/cto/.claude.json" "$P/coo/.claude.json"; }
check_all() {  # check_all <説明> <jq の式> <期待値>
    local f
    while IFS= read -r f; do check "$1（${f#$HOME/}）" "$2" "$f" "$3"; done < <(all_files)
}
stamps() {
    local f
    for f in "$HOME/.claude.json" "$P"/*/.claude.json "$HOME/.cam"/*.json "$HOME/.cam/model-pin" "$SETTINGS_REAL"; do
        [[ -e "$f" ]] && stat -f '%N %i %Fm' "$f"
    done
}

# ~/.claude/settings.json は dotfiles などへのリンクのことがある。cam はリンクを実体に置き換えずに、指す先を書く
mkdir -p "$HOME/.claude/cache/model-catalog" "$HOME/dotfiles"
SETTINGS_REAL="$HOME/dotfiles/claude-settings.json"
printf '%s\n' '{"effortLevel":"high","model":"claude-sonnet-5-5"}' >"$SETTINGS_REAL"
ln -s "$SETTINGS_REAL" "$HOME/.claude/settings.json"
# 公開カタログの控え。Claude Code の既定モデル（global_default）がここにある
catalog() {
    printf '{"source":"hosted","version":2,"document":{"surfaces":{"cc":{"model_selector_state":[{"id":"cc","model":"%s","selection_source":"global_default"}]}}}}\n' "$1" \
        >"$HOME/.claude/cache/model-catalog/published-abc.json"
}
catalog claude-opus-5-5
printf '%s\n' '{"sources":{}}' >"$HOME/.claude/cache/model-catalog/published-floor.json"

printf '%s\n' '{"mcpServers":{},"autoUpdates":false,"preferredNotifChannel":"terminal_bell","numStartups":5,"userID":"u-main","oauthAccount":{"emailAddress":"main@example.com"},"tipsHistory":{"a":1},
  "githubRepoPaths":{"o/r":["/w/r"]},
  "projects":{"/w/lm":{"mcpServers":{"pw":{"command":"npx","args":["pw"]}},"hasClaudeMdExternalIncludesApproved":true}}}' >"$HOME/.claude.json"
"$CAM" add ceo --no-login >/dev/null 2>&1
"$CAM" add cto --no-login >/dev/null 2>&1
"$CAM" add coo --no-login >/dev/null 2>&1
[[ -x "$B/ceo" && -x "$B/cto" && -x "$B/coo" ]] || { echo "中断: 起動用コマンドを作れませんでした" >&2; exit 2; }
printf '%s\n' '{"numStartups":1,"userID":"u-ceo","machineID":"m-ceo","oauthAccount":{"emailAddress":"ceo@example.com"},"theme":"light"}' >"$P/ceo/.claude.json"
printf '%s\n' '{"numStartups":2,"userID":"u-cto","oauthAccount":{"emailAddress":"cto@example.com"},"githubRepoPaths":{"o/r":["/w/r2"],"o/s":["/w/s"]}}' >"$P/cto/.claude.json"
printf '%s\n' '{"numStartups":3,"userID":"u-coo","oauthAccount":{"emailAddress":"coo@example.com"}}' >"$P/coo/.claude.json"
# cam add の同期で書いた控えを消し、この版の cam を入れて初めての同期（控えが無い）にする
rm -f "$HOME/.cam/shared-config.json" "$HOME/.cam/model-pin"
sync ceo

# 1. 初めての同期で、どこかにある値が全部に入る
check_all "/config の項目（autoUpdates）が全部に入る" '.autoUpdates' 'false'
check_all "/config の項目（preferredNotifChannel）が全部に入る" '.preferredNotifChannel' '"terminal_bell"'
check_all "プロファイルにだけある /config の項目（theme）も全部に入る" '.theme' '"light"'
check_all "ローカル MCP が全部に入る" '.projects["/w/lm"].mcpServers | keys' '["pw"]'
check_all "CLAUDE.md の外部 include の承認が全部に入る" '.projects["/w/lm"].hasClaudeMdExternalIncludesApproved' 'true'
check_all "githubRepoPaths が和集合で全部に入る" '.githubRepoPaths | map_values(sort)' '{"o/r":["/w/r","/w/r2"],"o/s":["/w/s"]}'

# 2. アカウントごとの値と利用の記録は写さない
check "oauthAccount は写さない" '.oauthAccount.emailAddress' "$P/ceo/.claude.json" '"ceo@example.com"'
check "userID は写さない" '.userID' "$P/cto/.claude.json" '"u-cto"'
check "machineID は写さない" '.machineID // "none"' "$P/cto/.claude.json" '"none"'
check "numStartups は写さない" '.numStartups' "$P/coo/.claude.json" '3'
check "tipsHistory は写さない" '.tipsHistory // "none"' "$P/coo/.claude.json" '"none"'
check "大元の oauthAccount は変えない" '.oauthAccount.emailAddress' "$HOME/.claude.json" '"main@example.com"'

# 3. 変わっていなければ何も書かない
sync ceo
before=$(stamps)
sync cto
sync coo
if [[ "$(stamps)" == "$before" ]]; then ok "変わっていない sync は何も書かない"; else ng "変わっていない sync は何も書かない"; diff <(echo "$before") <(stamps) | sed 's/^/     /'; fi
[[ -s "$tmp/out" ]] && ng "変わっていない sync は何も言わない（$(cat "$tmp/out")）" || ok "変わっていない sync は何も言わない"

# 4. どのプロファイルで変えても全部に効く。後から変えたほうが勝つ
edit "$P/cto/.claude.json" '.preferredNotifChannel = "iterm2"'
sync ceo
check_all "プロファイルで変えた /config の項目が全部に入る" '.preferredNotifChannel' '"iterm2"'
edit "$HOME/.claude.json" '.preferredNotifChannel = "auto_off"'
sync coo
check_all "大元で変えた /config の項目が全部に入る" '.preferredNotifChannel' '"auto_off"'
edit "$P/ceo/.claude.json" '.autoUpdates = true'
sync coo
check_all "false から true への変更も入る" '.autoUpdates' 'true'
edit "$P/ceo/.claude.json" '.preferredNotifChannel = "iterm2"'
edit "$P/coo/.claude.json" '.preferredNotifChannel = "terminal_bell" | .verbose = true'
sync cto
check_all "2つで変えたときは後から変えたほうが勝つ" '.preferredNotifChannel' '"terminal_bell"'
check_all "別の項目の変更も入る" '.verbose' 'true'
edit "$P/coo/.claude.json" '.diffTool = "terminal"'
edit "$P/ceo/.claude.json" '.diffTool = "vscode"'
sync cto
check_all "ファイルの並びによらず、後から変えたほうが勝つ" '.diffTool' '"vscode"'

# 5. 既定に戻した（Claude Code は既定と同じ値をファイルから消す）ときも、全部で消える
edit "$P/ceo/.claude.json" 'del(.theme)'
sync cto
check_all "既定に戻した /config の項目は全部から消える" '.theme // "none"' '"none"'

# 6. ローカル MCP の追加と削除が全部に効く
edit "$P/coo/.claude.json" '.projects["/w/new"].mcpServers = {"ctx":{"type":"http","url":"https://ctx"}}'
sync ceo
check_all "プロファイルで足したローカル MCP が全部に入る" '.projects["/w/new"].mcpServers | keys' '["ctx"]'
edit "$HOME/.claude.json" 'del(.projects["/w/lm"].mcpServers)'
sync ceo
check_all "大元で消したローカル MCP は全部から消える" '.projects["/w/lm"].mcpServers // {} | length' '0'
check_all "ローカル MCP を消しても、そのフォルダのほかの値は残る" '.projects["/w/lm"].hasClaudeMdExternalIncludesApproved' 'true'

# 7. githubRepoPaths と外部 include の承認は、どこで足しても全部に入る
edit "$P/ceo/.claude.json" '.githubRepoPaths["o/t"] = ["/w/t"] | .projects["/w/ext"].hasClaudeMdExternalIncludesApproved = true'
sync cto
check_all "足した githubRepoPaths が全部に入る" '.githubRepoPaths["o/t"]' '["/w/t"]'
check_all "足した外部 include の承認が全部に入る" '.projects["/w/ext"].hasClaudeMdExternalIncludesApproved' 'true'

# 7b. Claude Code は githubRepoPaths で、起動したパスを先頭へ移し、無くなったパスを消す。その変更も全部に効き、
#     次の同期では何も書かない（書き戻し合わない）
edit "$P/cto/.claude.json" '.githubRepoPaths["o/r"] = ["/w/r2", "/w/r"]'
sync ceo
check_all "先頭へ移したパスの並びが全部に入る" '.githubRepoPaths["o/r"]' '["/w/r2","/w/r"]'
before=$(stamps)
sync coo
if [[ "$(stamps)" == "$before" ]]; then ok "並びをそろえた後の sync は何も書かない"; else ng "並びをそろえた後の sync は何も書かない"; fi
edit "$P/coo/.claude.json" '.githubRepoPaths["o/r"] = ["/w/r2"] | del(.githubRepoPaths["o/s"])'
sync cto
check_all "消したパスは全部から消える" '.githubRepoPaths["o/r"]' '["/w/r2"]'
check_all "消したリポジトリは全部から消える" '.githubRepoPaths["o/s"] // "none"' '"none"'

# 7c. 初めて起動するプロファイル（.claude.json がまだ無い）にも共通の値が入る
"$CAM" add cmo --no-login >/dev/null 2>&1
check "初めて起動するプロファイルに /config の項目が入る" '.preferredNotifChannel' "$P/cmo/.claude.json" '"terminal_bell"'
check "初めて起動するプロファイルにローカル MCP が入る" '.projects["/w/new"].mcpServers | keys' "$P/cmo/.claude.json" '["ctx"]'
rm -rf "$P/cmo" "$B/cmo"
sync ceo

# 8. 新しく加わったプロファイル（控えに無い）は、自分の値で全部を上書きしない
mkdir -p "$P/cfo"
printf '%s\n' '{"preferredNotifChannel":"notifications_disabled","oauthAccount":{"emailAddress":"cfo@example.com"}}' >"$P/cfo/.claude.json"
sleep 0.02
sync cfo
check "新しいプロファイルに共通の値が入る" '.preferredNotifChannel' "$P/cfo/.claude.json" '"terminal_bell"'
check_all "新しいプロファイルの値でほかを上書きしない" '.preferredNotifChannel' '"terminal_bell"'

# 9. /model: settings.json の model があれば、それを全部が使うので触らない
sync ceo
check "本人が選んだ model は書き換えない" '.model' "$SETTINGS_REAL" '"claude-sonnet-5-5"'
[[ -L "$HOME/.claude/settings.json" ]] && ok "settings.json のリンクは残る" || ng "settings.json のリンクは残る"

# 10. /model で既定を選ぶと model が消える。cam は既定のモデルを書いて、アカウントごとの /model の保存に戻らないようにする
edit "$SETTINGS_REAL" 'del(.model)'
sync cto
check "既定を選んだら、既定のモデルを model に書く" '.model' "$SETTINGS_REAL" '"claude-opus-5-5"'
check "settings.json のほかの項目は残る" '.effortLevel' "$SETTINGS_REAL" '"high"'
[[ -L "$HOME/.claude/settings.json" ]] && ok "書いた後も settings.json のリンクは残る" || ng "書いた後も settings.json のリンクは残る"
[[ -L "$P/cto/settings.json" ]] && ok "プロファイルの settings.json のリンクは残る" || ng "プロファイルの settings.json のリンクは残る"

# 11. cam が書いた既定のモデルは、既定が変わったら追う
catalog claude-opus-6
sync ceo
check "既定が変わったら、cam が書いた model も変える" '.model' "$SETTINGS_REAL" '"claude-opus-6"'

# 12. 本人がその後で選んだモデルは、既定が変わっても変えない
edit "$SETTINGS_REAL" '.model = "claude-fable-5-2"'
sync ceo
catalog claude-opus-7
sync ceo
check "本人が選んだ model は既定が変わっても変えない" '.model' "$SETTINGS_REAL" '"claude-fable-5-2"'

# 13. 既定のモデルが分からない（カタログの控えが無い）ときは、model を書かない
rm -f "$HOME/.claude/cache/model-catalog/published-abc.json"
edit "$SETTINGS_REAL" 'del(.model)'
sync ceo
check "既定のモデルが分からなければ書かない" '.model // "none"' "$SETTINGS_REAL" '"none"'

# 14. 読めないファイルには書かない
printf '{"broken":' >"$P/coo/.claude.json"
edit "$P/cto/.claude.json" '.preferredNotifChannel = "iterm2"'
sync ceo
if [[ "$(cat "$P/coo/.claude.json")" == '{"broken":' ]]; then ok "読めないファイルは書き換えない"; else ng "読めないファイルは書き換えない"; fi

# 15. Keychain は使わない
[[ -s "$tmp/security-calls" ]] && ng "cam sync は Keychain を読まない（$(cat "$tmp/security-calls")）" || ok "cam sync は Keychain を読まない"

exit $fail
