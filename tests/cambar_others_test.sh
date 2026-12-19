#!/bin/bash
# CamBar が cam others --json を呼ぶところ（issue #105）の試験。
# CamBar --others は、メニューバーに何も出さず、アプリと同じ1回ぶんの Cam.others を走らせる確かめ用の入口。
# HOME を一時ディレクトリに替え、CAM_BIN でこのリポジトリの cam か偽の cam を指す。codex・agy・grok は
# $HOME/.local/bin の偽物（tests/fixtures/others/fakes.sh）。CamBar が cam に渡す PATH でも cam が使う場所でも
# 偽物が見つかることを確かめてから走らせ、違えば中断する。本物の CLI・~/.cam・動いている CamBar には触らない。
# 使い方: tests/cambar_others_test.sh   （失敗があれば終了コード 1、中断は 2。先に swift build する）
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CAM="$ROOT/cam"
FIX="$ROOT/tests/fixtures/others"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
# shellcheck source=fixtures/others/fakes.sh
. "$FIX/fakes.sh"

(cd "$ROOT/menubar" && swift build -q) || { echo "中断: swift build が失敗した"; exit 2; }
BIN="$(cd "$ROOT/menubar" && swift build --show-bin-path)/CamBar"
[[ -x "$BIN" ]] || { echo "中断: CamBar が無い: $BIN"; exit 2; }

export HOME="$tmp/home"
FX="$tmp/fx"
CALLS="$tmp/calls"
check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}

guard() {
    local p n seen
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    case "$CAM_BIN" in "$CAM"|"$tmp"/*) ;; *) echo "中断: CAM_BIN がこのリポジトリの cam でも一時ファイルでもない: $CAM_BIN"; exit 2 ;; esac
    p=$("$BIN" --print-path) || { echo "中断: CamBar --print-path が失敗した"; exit 2; }
    for n in codex agy grok; do
        seen=$(env PATH="$p" /bin/bash -c "command -v $n")
        [[ "$seen" == "$HOME/.local/bin/$n" ]] || { echo "中断: CamBar の PATH で $n が偽物を指していない: $seen"; exit 2; }
        grep -qx '# cam-others-fake' "$seen" || { echo "中断: $n に偽物の目印が無い"; exit 2; }
    done
}

scene() {
    rm -rf "$HOME" "$FX" "$CALLS"
    mkdir -p "$HOME/.cam" "$FX"
    : >"$CALLS"
    others_fakes "$HOME/.local/bin" "$FX" "$CALLS"
    cp "$FIX/codex_20261220.json" "$FX/codex"
    cp "$FIX/agy_20261220.json" "$FX/agy.out"
    cp "$FIX/grok_error.txt" "$FX/grok.err"
    echo 1 >"$FX/grok.rc"
}

# run [CamBar --others の引数...] : 標準出力を $tmp/out、標準エラーを $tmp/err、終了コードを $tmp/rc に残す
run() {
    guard
    "$BIN" --others "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    echo $? >"$tmp/rc"
}

# 1. このリポジトリの cam: 3製品を受け取る
scene
export CAM_BIN="$CAM"
run
check "今の cam: 3製品を受け取り、終了コード 0" "$(cat "$tmp/rc") $(tr '\n' '|' <"$tmp/out")" \
    "0 codex status=ok windows=5時間:0,週次:91 reason=-|agy status=ok windows=週次:4,5時間:3 reason=-|grok status=unknown windows= reason=grok usage はシェルからはまだ使用枠を出せない（grok の中の /usage で見る）|"

# 2. 「今すぐ更新」と同じ --fresh は cam others に --fresh を渡す。付けなければ渡さない
cat >"$tmp/cam-args" <<EOF
#!/bin/bash
echo "\$*" >>"$tmp/args"
printf '{"fetched_at":1,"products":[]}\n'
EOF
chmod +x "$tmp/cam-args"
: >"$tmp/args"
CAM_BIN="$tmp/cam-args" run
CAM_BIN="$tmp/cam-args" run --fresh
check "引数: ふだんは others --json、--fresh では --fresh も渡す" "$(tr '\n' '|' <"$tmp/args")" "others --json|others --json --fresh|"

# 3. cam others の無い前の版の cam（main の 721a8a3）: 使い方を出して 0 で終わるので、読めなかったと出す
if git -C "$ROOT" cat-file -e 721a8a3:cam 2>/dev/null; then
    git -C "$ROOT" show 721a8a3:cam >"$tmp/cam-old"
    chmod +x "$tmp/cam-old"
    CAM_BIN="$tmp/cam-old" run
    check "前の版の cam: 終了コード 1 と理由" "$(cat "$tmp/rc") $(cat "$tmp/err")" "1 cam others の出力を読めなかった（cam が前の版かもしれない）"
else
    echo "skip 前の版の cam（721a8a3 がこのリポジトリに無い）"
fi

# 4. cam others が終わらない: --timeout の秒で止め、時間切れと出す
cat >"$tmp/cam-hang" <<'EOF'
#!/bin/bash
exec sleep 30
EOF
chmod +x "$tmp/cam-hang"
start=$(date +%s)
CAM_BIN="$tmp/cam-hang" run --timeout 2
took=$(( $(date +%s) - start ))
check "終わらない cam: 終了コード 1 と時間切れの理由" "$(cat "$tmp/rc") $(cat "$tmp/err")" "1 そのほかの取得が 2 秒で終わらなかった"
check "終わらない cam: 30秒待たずに終わる（6秒未満）" "$(( took < 6 ))" "1"

# 5. cam others が失敗した: 標準エラーの文を理由にする
cat >"$tmp/cam-fail" <<'EOF'
#!/bin/bash
echo "cam: 何かが失敗した" >&2
exit 1
EOF
chmod +x "$tmp/cam-fail"
CAM_BIN="$tmp/cam-fail" run
check "失敗した cam: 終了コード 1 と cam の文" "$(cat "$tmp/rc") $(cat "$tmp/err")" "1 cam: 何かが失敗した"

# 6. CAM_BIN が無ければ断る（本物の cam を呼ばないため）
env -u CAM_BIN "$BIN" --others >"$tmp/out" 2>"$tmp/err" </dev/null
check "CAM_BIN なし: 断って終了コード 2、何も出さない" "$? $(wc -c <"$tmp/out" | tr -d ' ')" "2 0"

# 7. 「今すぐ更新」の Claude 側: --fresh のときだけ、cam usage に CAM_USAGE_FRESH_SECONDS=0 を渡して60秒の控えを使わせない。
#    画面が消えている（--refresh を付けない）読み取りで見る。偽の cam は引数と環境変数を残し、使用率の JSON を1件出す
cat >"$tmp/cam-usage" <<EOF
#!/bin/bash
echo "\$*|\${CAM_USAGE_FRESH_SECONDS-unset}" >>"$tmp/usage-args"
printf '{"best":null,"choice":"unknown","fetched_at":1,"accounts":[]}\n'
EOF
chmod +x "$tmp/cam-usage"
: >"$tmp/usage-args"
env -u CAM_USAGE_FRESH_SECONDS CAM_BIN="$tmp/cam-usage" CAM_TEST_KEYCHAIN="$tmp/keychain" "$BIN" --poll --display off >/dev/null 2>&1 </dev/null
env -u CAM_USAGE_FRESH_SECONDS CAM_BIN="$tmp/cam-usage" CAM_TEST_KEYCHAIN="$tmp/keychain" "$BIN" --poll --display off --fresh >/dev/null 2>&1 </dev/null
check "今すぐ更新: ふだんは控えの秒数を渡さず、--fresh では 0 を渡す" "$(tr '\n' '|' <"$tmp/usage-args")" "usage --json|unset|usage --json|0|"

exit $fail
