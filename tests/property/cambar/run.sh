#!/bin/bash
# CamBar の property test を、渡したツリーの menubar/Sources/CamBar で走らせる（issue #48）。
# 使い方: tests/property/cambar/run.sh --tree <ツリー> [--filter <試験名>]
#   <ツリー> はリポジトリか、git archive で取り出した版。menubar/Sources/CamBar だけを読む。
#   --filter を渡すと、Support.swift と <試験名>.swift だけを写して組む。直す前の版に無い関数を使う試験が、
#   ほかの試験のビルドまで止めないようにするため。--filter が無ければ全部を写す。
#
# menubar/Package.swift には試験用の依存を足さない（menubar/install.sh の swift build -c release に響くため）。
# 代わりに、このディレクトリの Package.swift と Tests と、ツリーの CamBar のソースを、ビルド用のディレクトリに写す。
# ビルド用のディレクトリは CamBar のソースの中身ごとに分け、.build-cache の下で使い回す（ViewInspector の再ビルドを避ける）。
#
# 終わり方（before_after.py の classify() に合わせる）:
#   0  試験が通った
#   1  性質が成り立たなかった（#expect の失敗）。出力に PROPERTY_FAILED を出す
#   3  試験の入口（// entrance: に書いた関数）がツリーに無く、ビルドできなかった。出力に ENTRANCE_MISSING を出す
#   2  それ以外（使い方の誤り、ほかのビルドの失敗、試験が1件も走らなかった、性質と関係のない例外）
# 本物の cam・Keychain・claude は呼ばない。UsageView などを組み立てて読むだけで、CamBar のアプリは起動しない。
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tree="" filter=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --tree) tree="${2:-}"; shift 2 ;;
        --filter) filter="${2:-}"; shift 2 ;;
        *) echo "使い方: $0 --tree <ツリー> [--filter <試験名>]" >&2; exit 2 ;;
    esac
done
[[ -n "$tree" ]] || { echo "使い方: $0 --tree <ツリー> [--filter <試験名>]" >&2; exit 2; }
src="$(cd "$tree" 2>/dev/null && pwd)/menubar/Sources/CamBar"
[[ -d "$src" ]] || { echo "ツリーに menubar/Sources/CamBar が無い: $tree" >&2; exit 2; }

tests_dir="$here/Tests/CamBarPropertyTests"
if [[ -n "$filter" ]]; then
    [[ -f "$tests_dir/$filter.swift" ]] || { echo "試験が無い: $tests_dir/$filter.swift" >&2; exit 2; }
    test_files=("$tests_dir/Support.swift" "$tests_dir/$filter.swift")
else
    test_files=("$tests_dir"/*.swift)
fi

# CamBar のソースと、この試験のパッケージの定義で、ビルド用のディレクトリを分ける
key=$( (cd "$src" && find . -type f -name '*.swift' | LC_ALL=C sort | xargs shasum -a 256; shasum -a 256 <"$here/Package.swift") | shasum -a 256 | cut -c1-16)
work="$here/.build-cache/$key"
mkdir -p "$here/.build-cache"

# 同じ版を2つ同時に組まないよう、mkdir の排他で待つ（10分で諦める）
lock="$work.lock"
for _ in $(seq 1 600); do
    mkdir "$lock" 2>/dev/null && break
    sleep 1
done
[[ -d "$lock" ]] || { echo "ビルド用のディレクトリの排他が取れない: $lock" >&2; exit 2; }
trap 'rmdir "$lock" 2>/dev/null' EXIT

mkdir -p "$work/pkg/Sources" "$work/pkg/Tests/CamBarPropertyTests"
cp "$here/Package.swift" "$work/pkg/Package.swift"
[[ -f "$here/Package.resolved" ]] && cp "$here/Package.resolved" "$work/pkg/Package.resolved"
rm -rf "$work/pkg/Sources/CamBar"
cp -R "$src" "$work/pkg/Sources/CamBar"
# main.swift のトップレベルの変数は、main の処理が走るときに初めて値が入る。@testable import で試験するときは
# main が走らないので、staleSeconds が 0、refreshingText が空のまま読まれる（2026-12-05 に確かめた）。
# 写しの中でだけ、値がリテラル1つの let を別のファイルに移す（別のファイルのグローバルは最初に読んだときに値が入る）。
# 移すのは宣言の場所だけで、名前・型・値は変えない。移した行は main.swift に注釈として残し、行番号をそろえる
perl -CSD -Mutf8 -i -ne '
    if (/^let [A-Za-z_][A-Za-z0-9_]*(: [A-Za-z]+)? = (-?[0-9][0-9_.]*|"[^"\\]*")\s*$/) {
        open(my $o, ">>", "'"$work/pkg/Sources/CamBar/TopLevelConstants.swift"'") or die; print $o $_; close $o;
        print "// （試験の写し: TopLevelConstants.swift に移した） $_";
    } else { print }
' "$work/pkg/Sources/CamBar/main.swift"
if [[ -f "$work/pkg/Sources/CamBar/TopLevelConstants.swift" ]]; then
    echo "# main.swift から移した定数: $(sed 's/ =.*//; s/^let //' "$work/pkg/Sources/CamBar/TopLevelConstants.swift" | tr '\n' ' ')"
fi
rm -f "$work/pkg/Tests/CamBarPropertyTests"/*.swift
cp "${test_files[@]}" "$work/pkg/Tests/CamBarPropertyTests/"

echo "# tree=$tree"
echo "# CamBar のソース: ${src}（key=${key}）"
echo "# 試験のファイル: $(cd "$work/pkg/Tests/CamBarPropertyTests" && ls | tr '\n' ' ')"

cd "$work/pkg" || exit 2
build_log="$work/build.log"
if ! swift build --build-tests >"$build_log" 2>&1; then
    # 全文は build.log に残し、ここにはエラーの行だけを出す
    echo "# swift build が失敗した（全文: ${build_log}）"
    grep -E 'error:' "$build_log" | sed 's/\x1b\[[0-9;]*m//g' | grep -v '^Failed frontend command' | head -40
    # 入口の関数がツリーに無いせいで組めなかったか
    for sym in $(grep -ho '// entrance: .*' "$work/pkg/Tests/CamBarPropertyTests"/*.swift | sed 's#// entrance: ##' | tr ' ,' '\n\n'); do
        if grep -q "cannot find '$sym' in scope" "$build_log"; then
            echo "ENTRANCE_MISSING: このツリーの CamBar に $sym が無い"
            exit 3
        fi
    done
    echo "BUILD_FAILED: 試験を組めなかった"
    exit 2
fi

test_log="$work/test.log"
args=(--skip-build)
[[ -n "$filter" ]] && args+=(--filter "$filter")
swift test "${args[@]}" >"$test_log" 2>&1
rc=$?
cat "$test_log"

# swift-testing の要約の行（「Test run with N tests ...」）から、走った数を読む
ran=$(grep -Eo 'Test run with [0-9]+ test' "$test_log" | tail -1 | grep -Eo '[0-9]+')
if [[ -z "$ran" || "$ran" == 0 ]]; then
    echo "NO_TESTS: 試験が1件も走らなかった（filter=${filter}）"
    exit 2
fi
if [[ $rc == 0 ]]; then
    exit 0
fi
if grep -q 'Expectation failed' "$test_log"; then
    echo "PROPERTY_FAILED: 性質が成り立たない例があった（上の Failure occured with input を見る）"
    exit 1
fi
echo "TEST_ERROR: 試験が性質の失敗以外の理由で落ちた（終了コード ${rc}）"
exit 2
