#!/bin/bash
# S15: cam が書く .claude.json は、同じフォルダの一時ファイルから mv で置き換え（rename なので読み手は書きかけを見ない）、権限は 600。
# 1. 静的: cam の中の書き込み操作（mv、cp、tee、ln、rm、mkdir、chmod、リダイレクト）を関数ごとに全部挙げ、
#    .claude.json に届きうるものが次の3つだけであることと、どれも replace_if_unchanged で書き、replace_if_unchanged が
#    「同じフォルダに mktemp → chmod 600 → mv」の順であることを確かめる（#56 で3つの書き込みを replace_if_unchanged にまとめた）。
#    sync_claude_json（replace_if_unchanged "$pj"。#101 からは sync_claude_json_file を通しても書く）、trust_cwd（trust_write を通して replace_if_unchanged "$f"）、adopt_write_master（replace_if_unchanged "$MASTER_JSON"）。
#    ほかの関数が .claude.json に届かない理由は RESULT.md の S15 の行と、下の表の「理由」に書いた。
# 2. 動的: 権限 644 の .claude.json を置いて cam sync と cam trust を走らせ、書かれたファイルが 600 で、一時ファイルが残らないことを見る。
#    case.sh（S15:<ファイル>）と trust.sh（S15-mode）も、全ケースで書かれたファイルの権限を見ている。
# 終了コード: 0 = 通った、1 = 落ちた、2 = 中断
set -u
. "$(dirname "$0")/lib.sh"
check_cam_sha
fail=0
ok() { echo "ok   $1"; }
ng() { echo "FAIL $1"; fail=1; }

listing=$(awk '/^[a-z_]+\(\) *\{/ {fn=$1} /^}/ {fn="(top)"}
    { line=$0; sub(/^[ \t]+/, "", line); if (line ~ /^#/) next
      if (line ~ /(^|[^a-z_])(mv|cp|tee|ln|rm|rmdir|mkdir|chmod|touch|install|mktemp)[ ]/ || line ~ /[^0-9&>]>>?[ ]*"?[\$\/]/) print NR": "fn": "line }' "$CAM")
mkdir -p "$ART"
printf '%s\n' "$listing" >"$ART/s15-writes.txt"
echo "書き込み操作 $(wc -l <<<"$listing" | tr -d ' ') 行（$ART/s15-writes.txt）"

# 関数ごとの分類。.claude.json に届かない理由を書く
while IFS='|' read -r fn why; do
    [[ -n "$fn" ]] || continue
    printf '  %-28s %s\n' "$fn" "$why"
done <<'EOF'
sync_claude_json()|.claude.json を replace_if_unchanged で書く（下で確かめる）
sync_claude_json_file()|sync_claude_json から呼ぶ。一時フォルダ（mktemp -d）の中の .claude.json の写しと jq の出力と、その rm -rf だけ。.claude.json は replace_if_unchanged で書く（下で確かめる。#101 で足した関数）
trust_cwd()|.claude.json を trust_write から replace_if_unchanged で書く（下で確かめる）
adopt_write_master()|~/.claude.json を replace_if_unchanged で書く（下で確かめる）
replace_if_unchanged()|上の4つが渡したファイルを書く（下で順序を確かめる）
sync_lock_clear_stale()|~/.cam/.sync.lock と ~/.cam/.sync.break の mkdir・rmdir と、ロックの中の pid の rm だけ
sync_lock_release()|~/.cam/.sync.lock を ~/.cam/.sync.lock.rel.<pid> へ mv し、その rm -rf だけ（#77）
adopt()|プロファイルの <名前> を移す。<名前> は sync_profile が PER_ACCOUNT（.claude.json を含む）を飛ばした ~/.claude の名前だけ
link_master()|リンクを張る・自分を指すリンクを消すだけ。sync_profile から PER_ACCOUNT 以外の名前で呼ばれる
unlink_per_account()|~/.claude を指すリンクを消すだけ（実体は消さない）。.claude.json のリンクも消すが、書きはしない
unlink_self_loops()|~/.claude/<名前>/<名前> の自分を指すリンクを消すだけ
sync_profile()|~/.claude に RUNTIME_DIRS のフォルダを作るだけ
sync_all_claude_json()|~/.cam/.sync.lock の mkdir と、その中の pid だけ
write_share_ledger()|~/.cam/shared-config.json
write_ledger()|~/.cam/mcp-distributed.json
write_ledger_from_master()|~/.cam/mcp-distributed.json（~/.claude.json は読むだけ）
apply_model_plan()|settings.json と ~/.cam/model-pin
cmd_add()|起動用コマンドとプロファイルのフォルダ
cmd_remove()|起動用コマンドとプロファイルのフォルダを消す（書かない）
write_launcher()|~/.cam/bin/<名前>
collect_usage()|一時フォルダ
usage_of()|CAM_TEST_API_LOG（試験用）
usage_row()|~/.cam/usage-cache
token_valid()|一時ファイル
refresh_one()|~/.cam の refresh の記録と、空の一時フォルダ
re_record()|~/.cam の cam re の記録
re_install_hook()|settings.json（hook）
cmd_re()|書き込みなし（>/dev/null）
session_args()|書き込みなし（uuidgen の 2>/dev/null と、claude のサブコマンドの名前で case の語の rm だけ。#86 で足した関数）
re_hook_installed()|書き込みなし（settings.json を jq で読み、出力は /dev/null）
login_ended_of()|書き込みなし（Keychain の項目を jq -e で読み、出力は /dev/null。#94 で足した関数）
cmd_token()|~/.cam/setup-token（mkdir、chmod 700）と ~/.cam/setup-token/<名前>（同じフォルダに mktemp → mv）、Keychain の cam-setup-token/<名前>（security -i の add-generic-password -U）。.claude.json と Claude Code-credentials* には書かない（#95）
setup_token_forget()|~/.cam/setup-token/<名前> の rm と、Keychain の cam-setup-token/<名前> の delete-generic-password。.claude.json と Claude Code-credentials* には書かない（#95）
setup_token_owner()|一時フォルダ2つ（mktemp -d。claude -p /usage がその1つを CLAUDE_CONFIG_DIR にして書く。最後に rm -rf で消す）と、claude の出力の >/dev/null。.claude.json と Claude Code-credentials* には書かない（#95）
statusline_rows()|呼び出し元が作った一時フォルダ（SL_TMP）の中の obs と mtime だけ（#95）
setup_token_row()|一時フォルダの mktemp -d と、その rm -rf だけ（#95）
sync_bg_start()|~/.cam/sync-bg.state に notified=1 の1行を足す（>>）だけ。.claude.json には書かない（#101 段2）
sync_bg_ready()|~/.cam/sync-bg.log の切り詰め（tail -c で同じフォルダの一時ファイルに書いて mv）と、標準出力・標準エラーをログへ付け替える exec >> だけ（#101 段2）
sync_bg_state()|~/.cam/sync-bg.state（同じフォルダの一時ファイル sync-bg.state.<pid> に printf して mv）と、失敗したときのその rm だけ（#101 段2）
(top)|書き込みなし（文字列の定数）
EOF
known=$(sed -n '/^sync_claude_json()|/,/^(top)|/p' "$0" | cut -d'|' -f1 | sort -u)
seen=$(awk -F': ' '{print $2}' <<<"$listing" | sort -u)
extra=$(comm -13 <(printf '%s\n' "$known") <(printf '%s\n' "$seen"))
[[ -z "$extra" ]] && ok "書き込み操作のある関数は、全部上の表で分類した" || ng "表に無い関数が書いている: $extra"

# .claude.json に書く3つは replace_if_unchanged を呼ぶ。replace_if_unchanged は同じフォルダの mktemp → chmod 600 → mv の順
order() {  # order <関数> <mktemp の行の正規表現> <mv の行の正規表現>
    local fn="$1" body nm nc nv
    body=$(awk -v f="$fn() {" '$0 == f {p=1} p {print NR": "$0} p && /^}/ {exit}' "$CAM")
    nm=$(grep -E "$2" <<<"$body" | head -1 | cut -d: -f1)
    nc=$(grep -E 'chmod 600 "\$tmp"' <<<"$body" | head -1 | cut -d: -f1)
    nv=$(grep -E "$3" <<<"$body" | head -1 | cut -d: -f1)
    if [[ -n "$nm" && -n "$nc" && -n "$nv" && $nm -lt $nc && $nc -lt $nv ]]; then
        ok "$fn: mktemp（$nm 行）→ chmod 600（$nc 行）→ mv（$nv 行）"
    else
        ng "$fn: 順序を確かめられない（mktemp=$nm chmod=$nc mv=${nv}）"
    fi
}
order replace_if_unchanged 'mktemp "\$f\.cam\.' 'mv "\$tmp" "\$f"'
calls() {  # calls <関数> <replace_if_unchanged に渡すファイルの変数>
    local body
    body=$(awk -v f="$1() {" '$0 == f {p=1} p {print} p && /^}/ {exit}' "$CAM")
    if grep -qF "replace_if_unchanged \"$2\"" <<<"$body"; then ok "$1: replace_if_unchanged \"$2\" で書く"; else ng "$1: replace_if_unchanged \"$2\" を呼んでいない"; fi
}
calls sync_claude_json '$pj'
calls sync_claude_json_file '$pj'
calls trust_write '$f'
body=$(awk -v f="trust_cwd() {" '$0 == f {p=1} p {print} p && /^}/ {exit}' "$CAM")
grep -qF 'trust_write "$f" "$key"' <<<"$body" && ok "trust_cwd: trust_write \"\$f\" で書く" || ng "trust_cwd: trust_write を呼んでいない"
calls adopt_write_master '$MASTER_JSON'
# 書き込み先と一時ファイルが同じフォルダ: sync_claude_json の pj は "$dir/.claude.json"、adopt_write_master の MASTER_JSON は "$HOME/.claude.json"
grep -q 'local dir="\$1" pj="\$1/.claude.json"' "$CAM" && ok "sync_claude_json の pj は \$dir/.claude.json（一時ファイルと同じフォルダ）" || ng "sync_claude_json の pj の定義が変わった"
grep -q '^MASTER_JSON="\$HOME/.claude.json"$' "$CAM" && ok "MASTER_JSON は \$HOME/.claude.json（一時ファイルと同じフォルダ）" || ng "MASTER_JSON の定義が変わった"

# 動的
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"; mkdir -p "$P/p1" "$P/p2" "$T/work"
printf '%s\n' '{"mcpServers":{"a":{"type":"http","url":"https://a"}},"theme":"dark"}' >"$HOME/.claude.json"
printf '%s\n' '{"mcpServers":{}}' >"$P/p1/.claude.json"
printf '%s\n' '{"mcpServers":{},"projects":{"/w/x":{"hasTrustDialogAccepted":true}}}' >"$P/p2/.claude.json"
chmod 644 "$HOME/.claude.json" "$P"/*/.claude.json
"$CAM" sync p1 >/dev/null 2>&1 || ng "cam sync が失敗した"
(cd "$T/work" && "$CAM" trust >/dev/null 2>&1) || ng "cam trust が失敗した"
for f in "$HOME/.claude.json" "$P/p1/.claude.json" "$P/p2/.claude.json"; do
    m=$(stat -f %Lp "$f")
    [[ "$m" == 600 ]] && ok "${f#$HOME/} は 600" || ng "${f#$HOME/} の権限が $m"
done
left=$(find "$HOME" -name '*.cam.*' | head -3)
[[ -z "$left" ]] && ok "一時ファイル（*.cam.*）が残っていない" || ng "一時ファイルが残った: $left"
exit $fail
