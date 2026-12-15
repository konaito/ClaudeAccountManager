#!/bin/bash
# themes（テーマ）と output-styles（出力スタイル）が、~/.claude に無くても必ず共有される試験。
# cam は ~/.claude にある名前だけをプロファイルへリンクするので、~/.claude/themes が無いと、
# 1つのプロファイルの themes/ に書かれたテーマは、そのプロファイルにだけ残る。
# cam add も同期をしてフォルダを作るので、プロファイルは mkdir で置き、最初の cam sync から見る。
# HOME を一時ディレクトリに替えて動かす。security と claude は、呼ばれたら記録する偽物に替える。
# 本物の ~/.cam・~/.claude・Keychain には触らない。
# 使い方: tests/share_dirs_test.sh   （失敗があれば終了コード 1、中断は 2）
set -u
CAM="$(cd "$(dirname "$0")/.." && pwd)/cam"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
real_home="$HOME"
FAKE="$tmp/fakebin"
mkdir -p "$FAKE"
for c in security claude; do
    printf '#!/bin/bash\n# cam-test-fake-%s\necho "%s $*" >>"%s/fake-calls"\nexit 44\n' "$c" "$c" "$tmp" >"$FAKE/$c"
    chmod +x "$FAKE/$c"
done
jqdir=$(dirname "$(command -v jq)")
export PATH="$FAKE:$jqdir:/usr/bin:/bin:/usr/sbin:/sbin"
case ":$PATH:" in *":$real_home/.cam/bin:"*) echo "中断: PATH に本物の ~/.cam/bin が残っています" >&2; exit 2 ;; esac
for c in security claude; do
    [[ "$(command -v "$c")" == "$FAKE/$c" ]] || { echo "中断: $c が偽物を指していない: $(command -v "$c")" >&2; exit 2; }
done
tmproot=$(cd "${TMPDIR:-/tmp}" && pwd -P)

ok() { echo "ok   $1"; }
ng() { echo "FAIL $1"; fail=1; }
new_home() {  # new_home <名前>。空の ~/.claude と、プロファイル ceo・cto・coo だけがある HOME にする
    export HOME="$tmp/$1"
    [[ "$HOME" != "$real_home" && "$HOME" == "$tmproot"/* ]] || { echo "中断: HOME が一時ディレクトリではありません: $HOME" >&2; exit 2; }
    P="$HOME/.cam/profiles"
    mkdir -p "$HOME/.claude" "$P/ceo" "$P/cto" "$P/coo"
}
sync() {  # sync <プロファイル>
    local rc
    "$CAM" sync "$1" >"$tmp/out" 2>&1; rc=$?
    if [[ $rc == 0 ]]; then ok "cam sync $1 が 0 で終わる"; else ng "cam sync $1 が 0 で終わる（rc=${rc}: $(tail -1 "$tmp/out")）"; fi
}
linked() {  # linked <フォルダ>。全プロファイルの <フォルダ> が ~/.claude/<フォルダ> へのリンクか
    local n
    for n in ceo cto coo; do
        if [[ -L "$P/$n/$1" && "$(readlink "$P/$n/$1")" == "$HOME/.claude/$1" ]]; then
            ok "$n の $1 は ~/.claude/$1 へのリンク"
        else
            ng "$n の $1 は ~/.claude/$1 へのリンク"
        fi
    done
}
DIRS=(themes output-styles)
file_of() { if [[ "$1" == themes ]]; then echo x.json; else echo x.md; fi; }

echo "== 1. ~/.claude に無く、1つのプロファイルにだけ実体がある"
# 実体のあるプロファイルを最初に同期する並びと、最後に同期する並びの両方を見る
for order in "ceo cto coo" "cto coo ceo"; do
    new_home "adopt-${order%% *}"
    for d in "${DIRS[@]}"; do
        mkdir "$P/ceo/$d"
        echo "ceo の $d" >"$P/ceo/$d/$(file_of "$d")"
        [[ ! -e "$HOME/.claude/$d" && -d "$P/ceo/$d" && ! -L "$P/ceo/$d" ]] || { echo "中断: $d の前提を作れませんでした" >&2; exit 2; }
    done
    for n in $order; do sync "$n"; done
    for d in "${DIRS[@]}"; do
        x=$(file_of "$d")
        if [[ -f "$HOME/.claude/$d/$x" && ! -L "$HOME/.claude/$d" && ! -L "$HOME/.claude/$d/$x" ]]; then ok "$d/$x が ~/.claude/$d に移る"; else ng "$d/$x が ~/.claude/$d に移る"; fi
        linked "$d"
        for n in ceo cto coo; do
            if [[ "$(cat "$P/$n/$d/$x" 2>/dev/null)" == "ceo の $d" ]]; then ok "$n から $d/$x が読める"; else ng "$n から $d/$x が読める"; fi
        done
    done
done

echo "== 2. どこにも無いときも先に作り、後から1つのプロファイルに書いたものが全部から読める"
new_home fresh
for n in ceo cto coo; do sync "$n"; done
for d in "${DIRS[@]}"; do
    x=$(file_of "$d")
    linked "$d"
    # 外部のアプリと同じく、フォルダが無ければ作ってから書く
    mkdir -p "$P/cto/$d"
    echo "後から" >"$P/cto/$d/$x"
    if [[ "$(cat "$P/coo/$d/$x" 2>/dev/null)" == 後から ]]; then ok "cto に書いた $d/$x が coo から読める"; else ng "cto に書いた $d/$x が coo から読める"; fi
done

echo "== 3. ~/.claude の themes が、指す先の無いリンク（dotfiles を外したときなど）でも、同期は止まらない"
new_home dangling
echo '{}' >"$HOME/.claude/settings.json"
for d in "${DIRS[@]}"; do ln -s "$HOME/dotfiles/$d" "$HOME/.claude/$d"; done
sync ceo
[[ -L "$P/ceo/settings.json" ]] && ok "ほかの名前のリンクも張る" || ng "ほかの名前のリンクも張る"
for d in "${DIRS[@]}"; do
    if [[ "$(readlink "$HOME/.claude/$d")" == "$HOME/dotfiles/$d" ]]; then ok "~/.claude/$d のリンクは変えない"; else ng "~/.claude/$d のリンクは変えない"; fi
done

if [[ -s "$tmp/fake-calls" ]]; then ng "Keychain も claude も呼ばない（$(head -1 "$tmp/fake-calls")）"; else ok "Keychain も claude も呼ばない"; fi
exit $fail
