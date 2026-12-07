#!/bin/bash
# cam auto が、新しく始めるセッションに --session-id <UUID> --name <フォルダ名>-<UUID の先頭8桁> を足すことの試験。
# 名前を渡さないと Claude Code は <フォルダ名>-<16進2桁> を付けるので、同じフォルダで開いたセッションの名前が重なる。
# 名前や再開や1回きりの実行（-p）を指定したとき、サブコマンドのときは何も足さない。Specter の子の起動の形もそのまま通す。
# HOME を一時ディレクトリに替え、使用率は CAM_TEST_USAGE、~/.cam/bin のコマンドは受けた引数を <> で囲んで出すだけの偽物、
# uuidgen は決まった大文字の UUID を出す偽物にする。合否は偽の起動コマンドが受けた引数で決める。
# 本物の claude・Keychain・API・起動用コマンドには触らない。走らせる前に HOME、claude、uuidgen、~/.cam/bin が
# 偽物であることを確かめ、違えば中断する。偽の claude は呼ばれたら印を残し、最後に1回も呼ばれていないことを確かめる。
# 使い方: tests/auto_name_test.sh   （失敗があれば終了コード 1、中断は 2）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/.." && pwd)/cam}"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
export HOME="$tmp/home"
export CAM_TEST_USAGE="$tmp/usage"
FAKE="$tmp/fakebin"
MARK="# cam-test-fake"
mkdir -p "$FAKE" "$HOME/.cam/bin" "$HOME/.cam/profiles/aa"
export PATH="$FAKE:$PATH"
printf '#!/bin/bash\n# cam-test-fake-claude\necho called >>"%s"\n' "$tmp/claude-called" >"$FAKE/claude"
printf '#!/bin/sh\n# cam-test-fake-uuidgen\necho ABCDEF12-3456-4789-8ABC-DEF012345678\n' >"$FAKE/uuidgen"
# 起動用コマンド aa の偽物。受けた引数を1つずつ <> で囲んでつなげ、1行で出す
printf '#!/bin/bash\n%s\nfor a; do printf "<%%s>" "$a"; done; echo\n' "$MARK" >"$HOME/.cam/bin/aa"
chmod +x "$FAKE/claude" "$FAKE/uuidgen" "$HOME/.cam/bin/aa"
echo "aa ok 10.0 10.0 1893456000 1893801600 $(date +%s)" >"$CAM_TEST_USAGE"

U=abcdef12-3456-4789-8abc-def012345678   # 偽の uuidgen の値を小文字にしたもの

guard() {
    local f
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ "$(command -v claude)" == "$FAKE/claude" ]] || { echo "中断: claude が偽物を指していない: $(command -v claude)"; exit 2; }
    [[ "$(command -v uuidgen)" == "$FAKE/uuidgen" ]] || { echo "中断: uuidgen が偽物を指していない: $(command -v uuidgen)"; exit 2; }
    for f in "$HOME/.cam/bin"/*; do
        [[ -x "$f" ]] && grep -qx "$MARK" "$f" || { echo "中断: 偽物ではないコマンドがある: $f"; exit 2; }
    done
}
# run <フォルダ> <cam auto の引数...> : そのフォルダで cam auto を走らせ、偽の aa が受けた引数を $got に入れる
run() {
    local dir="$1"; shift
    guard
    mkdir -p "$dir"
    got=$(cd "$dir" && "$CAM" auto "$@" 2>"$tmp/err")
}
check() {  # check <説明> <期待する値>
    if [[ "$got" == "$2" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $2"; echo "     got:  $got"; fail=1; fi
}
# adds <説明> <フォルダ> <期待する名前> <cam auto の引数...> : 引数の前に --session-id と --name が足される。
# AT に数を入れると、頭からその数の引数の後ろに足される（権限の指定の後ろ。cam re が権限の指定を読めるように）
adds() {
    local desc="$1" dir="$2" name="$3" a want="" i=0; shift 3
    run "$dir" "$@"
    for a; do
        ((i == ${AT:-0})) && want+="<--session-id><$U><--name><$name>"
        want+="<$a>"; i=$((i + 1))
    done
    ((i > ${AT:-0})) || want+="<--session-id><$U><--name><$name>"
    check "$desc" "$want"
}
# keeps <説明> <cam auto の引数...> : 何も足さず、受けた引数をそのまま渡す
keeps() {
    local desc="$1" a want=""; shift
    run "$tmp/work" "$@"
    for a; do want+="<$a>"; done
    check "$desc" "$want"
}

W="$tmp/work"

# ---- 足す ----
adds "引数なし" "$W" "work-abcdef12"
AT=1 adds "alias c の形（--dangerously-skip-permissions）は権限の指定の後ろに足す" "$W" "work-abcdef12" --dangerously-skip-permissions
AT=3 adds "頭に続く権限の指定の後ろに足す" "$W" "work-abcdef12" \
    --allow-dangerously-skip-permissions --permission-mode bypassPermissions --model opus "hello"
AT=1 adds "--permission-mode=<値> の後ろに足す" "$W" "work-abcdef12" --permission-mode=plan "hello"
adds "知らない値の --permission-mode の前に足す" "$W" "work-abcdef12" --permission-mode bogus --dangerously-skip-permissions
adds "ほかのオプションの後ろの権限の指定は動かさない" "$W" "work-abcdef12" --model opus --dangerously-skip-permissions
adds "最初の文に空白がある" "$W" "work-abcdef12" "hello world"
adds "--model だけ" "$W" "work-abcdef12" --model opus
adds "最初の文に - で始まらない語（名前に似た文）" "$W" "work-abcdef12" "rename the session"
adds "フォルダ名に日本語と空白がある" "$tmp/日本語 の dir" "dir-abcdef12"
adds "フォルダ名の空白と記号は1つの - にし、端の - は落とす" "$tmp/ my proj (1) " "my-proj-1-abcdef12"
adds "フォルダ名が日本語だけなら既定の名前" "$tmp/日本語" "session-abcdef12"
adds "フォルダ名の . と _ と - は残す" "$tmp/a.b_c-d" "a.b_c-d-abcdef12"
adds "フォルダ名が長ければ60字で切る" "$tmp/$(printf 'x%.0s' {1..70})" "$(printf 'x%.0s' {1..60})-abcdef12"
adds "フォルダ名のアクセント付きの字も - にする" "$tmp/café" "caf-abcdef12"
adds "フォルダがルートなら既定の名前" "/" "session-abcdef12"
adds "--model の値がサブコマンドの語でなければ足す" "$W" "work-abcdef12" --model opus "fix the bug"

# ---- 足さない: 名前、再開、セッション ID ----
keeps "--name がある" --name foo
keeps "--name=… がある" --name=foo
keeps "-n がある" -n foo
keeps "--resume（ID なし）" --resume
keeps "--resume <ID>" --resume "$U"
keeps "--resume=<ID>" "--resume=$U"
keeps "-r（ID なし）" -r
keeps "-r <ID>" -r "$U"
keeps "--continue" --continue
keeps "-c" -c
keeps "--session-id <ID>" --session-id "$U"
keeps "--session-id=<ID>" "--session-id=$U"
keeps "--fork-session" --fork-session
keeps "alias c の形のあとに -c" --dangerously-skip-permissions -c
# ---- 足さない: 1回きりの実行 ----
keeps "-p" -p "what is this"
keeps "--print" --print "what is this"
# ---- 足さない: 対話のセッションを始めない指定 ----
keeps "-h" -h
keeps "--help" --help
keeps "-v" -v
keeps "--version" --version
keeps "--from-pr" --from-pr 12
keeps "--teleport" --teleport
keeps "--cloud" --cloud "do it"
keeps "--desktop" --desktop
keeps "--bg" --bg "do it"
keeps "--background" --background "do it"
keeps "--remote-control" --remote-control
keeps "--no-session-persistence" --no-session-persistence
# ---- 足さない: サブコマンド（claude 2.1.337 の claude --help の Commands） ----
for sub in accept-program agents attach auth auto-mode doctor gateway import install logs mcp plugin plugins \
    purge respawn rm setup-token stop kill ultrareview update upgrade; do
    keeps "サブコマンド $sub" "$sub"
done
keeps "サブコマンドに引数がある（mcp list）" mcp list
keeps "alias c の形のあとにサブコマンド（--dangerously-skip-permissions doctor）" --dangerously-skip-permissions doctor
keeps "オプションのあとにサブコマンド（--model opus doctor）" --model opus doctor

# ---- 足さない: uuidgen が使えない ----
cp "$FAKE/uuidgen" "$tmp/uuidgen.ok"
printf '#!/bin/sh\n# cam-test-fake-uuidgen\nexit 1\n' >"$FAKE/uuidgen"
keeps "uuidgen が失敗する" --dangerously-skip-permissions
printf '#!/bin/sh\n# cam-test-fake-uuidgen\necho not-a-uuid\n' >"$FAKE/uuidgen"
keeps "uuidgen が UUID の形でない値を出す" --dangerously-skip-permissions
cp "$tmp/uuidgen.ok" "$FAKE/uuidgen"

# ---- 足さない: Specter の子の起動の形（specter の agents-mcp/src/claude-host.ts） ----
SYS=$'あなたは子です。\n親: meta-1\n--name を変えない'
FIRST=$'from agent:x/12345678/specter via x\n\n## 目的\n-p も -r も文の中の語'
keeps "Specter の子の形" --name meta-1.1 --session-id "$U" --permission-mode bypassPermissions \
    --append-system-prompt "$SYS" "$FIRST"
keeps "Specter の子の形（--model あり）" --name meta-1.1 --session-id "$U" --permission-mode bypassPermissions \
    --model sonnet --append-system-prompt "$SYS" "$FIRST"

# 足したときは標準エラーに名前を1行出す
run "$W"
if grep -qx "cam: セッションの名前: work-abcdef12" "$tmp/err"; then
    echo "ok   足したときに名前を出す"
else
    echo "FAIL 足したときに名前を出す"; echo "     got:  $(cat "$tmp/err")"; fail=1
fi

[[ ! -e "$tmp/claude-called" ]] || { echo "FAIL 本物の代わりの claude が呼ばれた"; fail=1; }
exit $fail
