#!/bin/bash
# 判定が落とすべきところで落とすかを確かめる変異試験。cam の写しを1か所ずつ壊し、決めたケースで case.sh・links.sh・trust.sh を流して、
# 期待した性質が落ちることを見る。壊した写しは一時フォルダに置き、worktree の cam は書き換えない。
# 終了コード: 0 = どの変異も期待どおり落ちた、1 = 落ちなかった変異がある
set -u
. "$(dirname "$0")/lib.sh"
check_cam_sha
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
rc=0
mut() {  # mut <名前> <perl の置換> <期待する落ち方（正規表現）> <走らせるコマンド...>
    local name="$1" sub="$2" want="$3"; shift 3
    local m="$W/cam-$name"
    perl -0pe "$sub" "$ROOT/cam" >"$m"; chmod +x "$m"
    if cmp -s "$m" "$ROOT/cam"; then echo "!! $name: 置換が当たらない"; rc=1; return; fi
    local out
    out=$(CAM49_CAM="$m" CAM49_ART="$W/art" "$@" 2>/dev/null)
    if grep -Eq "$want" <<<"$out"; then echo "ok   $name: $want で落ちた"; else echo "!! $name: $want で落ちなかった"; echo "$out" | head -3; rc=1; fi
}
gen() { (cd "$ROOT" && uv run --quiet python formal/sync/gen.py "$1" | sed -n "$2p"); }
# mcp の生成で取り込みと台帳が効くケース（大元 {a:v1}、p1 {a:v1,b:v1}、p2 {a:v1}、台帳 [b]（S3）と台帳なし（S2））
c_s3=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py mcp | jq -c 'select(.files.master.mcpServers == {"a":{"type":"http","url":"https://v1"}} and (.files.p1.mcpServers | keys) == ["a","b"] and (.files.p2.mcpServers | keys) == ["a"] and .mcp_ledger == ["b"])' 2>/dev/null | head -1)
c_s2=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py mcp | jq -c 'select(.files.master.mcpServers == {"a":{"type":"http","url":"https://v1"}} and (.files.p1.mcpServers | keys) == ["a","b"] and (.files.p2.mcpServers | keys) == ["a"] and .mcp_ledger == null)' 2>/dev/null | head -1)
c_tr=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py trust | jq -c 'select(.files.p2.projects["/w/x"].hasTrustDialogAccepted == true and .files.p1 != null and (.files.p1.projects["/w/x"] == null))' 2>/dev/null | head -1)
c_top=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py top | jq -c 'select(.ledger_name == "all-t1" and .files.p2.theme == "t2" and .files.master.theme == "t1" and .files.p1.theme == "t1")' 2>/dev/null | head -1)
c_mo=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py model | jq -c 'select(.settings == "m-user" and .pin == "m-old" and .catalog == "m-new" and .settings_form == "link")' 2>/dev/null | head -1)
[[ -n "$c_mo" && -n "$c_s3" && -n "$c_s2" && -n "$c_tr" && -n "$c_top" ]] || abort "変異試験のケースを選べない"
mut ledger-ignored 's/\(\.key as \$k \| \$l \| index\(\$k\) \| not\)/true/' '"S3' "$SYNC_DIR/case.sh" "$c_s3"
mut no-adopt 's/if \$adopt == 1 then/if false then/' '"S2"|"S1' "$SYNC_DIR/case.sh" "$c_s2"
mut no-trust-copy 's/\| reduce \$t\[\] as \$p \(\.; projects_obj\(\$p\) \| \.projects\[\$p\]\.hasTrustDialogAccepted = true\)//' '"S4-union"' "$SYNC_DIR/case.sh" "$c_tr"
mut mode-644 's/(tmp=\$\(mktemp "\$f\.cam\.XXXXXX"\) \|\| return 2\n\s*if ! .*? \|\| ! )chmod 600/${1}chmod 644/' '"S15:' "$SYNC_DIR/case.sh" "$c_s2"
mut drop-unmanaged 's/\| if \$c == null then \. else apply_share\(\$c\) end/| del(.numStartups) | if \$c == null then . else apply_share(\$c) end/' '"S9"' "$SYNC_DIR/case.sh" "$c_s2"
mut share-keeps-old 's/\[first\(\$ko\[\] \| sel \| select\(\. != \$base\)\)\]/[]/' '"S7"|"S8' "$SYNC_DIR/case.sh" "$c_top"
# 中身が同じでも書く変異は、2回目は need が空で sync_claude_json が呼ばれないので S5 には出ず、S6（D が全ファイル）で落ちる。
# #101 からは sync_claude_json_file（jq が何も出さなければ書かない）と、前の書き方に戻る道の両方を壊す
mut always-write 's/\[\[ "\$new" == "\$cur" && \$had == 1 \]\] && return 0/true/; s/then empty else \$n\[\] end/then \$n[] else \$n[] end/' '"S5:|"S6"' "$SYNC_DIR/case.sh" "$c_s2"
mut ledger-always-written 's/\$sh\.ledger == \(\$ledger \| rtrimstr\("\\n"\)\)/false/' '"S5:\.cam/shared-config\.json"' "$SYNC_DIR/case.sh" "$c_s2"
mut model-overwrites-user 's/elif \$p != "" then \{unpin: true\}/elif \$p != "" then {set: "m-new", from: \$s.model}/' '"S16"' "$SYNC_DIR/case.sh" "$c_mo"
mut pa-linked 's/per_account "\$f" && continue/false \&\& continue/' 'S14-pa-link' "$SYNC_DIR/links.sh" one foo.lock file absent
mut adopt-discards 's/mv "\$c" "\$keep\/\$f\/"/rm -rf "\$c"/' '"S13"' "$SYNC_DIR/links.sh" one plain dir dir
# 一番上がホームのとき cwd に替えずにホームを書く変異（#70 の前に戻すのではなく、ホームを書く側に壊す）
mut trust-home 's/\[\[ "\$TRUST_KEY" == "\$home" \]\] && TRUST_KEY="\$cwd"/:/' 'S17-home' "$SYNC_DIR/trust.sh" one physical a 0100
# #70 の前の動き（一番上がホームなら何も書かない）に戻す変異。S17-range で落ちる
mut trust-home-skip 's/\[\[ "\$TRUST_KEY" == "\$home" \]\] && TRUST_KEY="\$cwd"/[[ "\$TRUST_KEY" == "\$home" ]] \&\& return 1/' 'S17-range' "$SYNC_DIR/trust.sh" one physical a 0100
mut trust-no-git-stop 's/if \[\[ -d "\$d\/\.git" \|\| -f "\$d\/\.git" \]\]; then root="\$d"; break; fi/:/' 'S17-' "$SYNC_DIR/trust.sh" one physical out 0010
exit $rc
