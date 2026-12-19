#!/bin/bash
# CamBar のメニューの中身を、決まった状況の `cam usage --json` で PNG に描く（見た目の確かめ用）。
# JSON は cam 自身に作らせる。HOME を一時ディレクトリに替え、使用率は CAM_TEST_USAGE、今の時刻は CAM_TEST_NOW で
# 差し替えるので、本物の設定・Keychain・API・控えには触らない。メニューバーにも何も出さない。
# 使い方: menubar/preview.sh [書き出し先のディレクトリ]   （既定は menubar/.build/preview）
# 書き出すもの: <状況>.json と <状況>.png。メニューバーのタイトルは標準出力に出す。
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
cam="$here/../cam"
out="${1:-$here/.build/preview}"
mkdir -p "$out"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

(cd "$here" && swift build -q)
bin="$(cd "$here" && swift build --show-bin-path)/CamBar"

at() { date -j -f "%Y-%m-%d %H:%M:%S" "$1:00" +%s; }

# scenario <名前> <今の時刻> [jq の式] : 標準入力の行（usage_row の形）で JSON を作って描く。
# jq の式を渡すと、cam が出した JSON にその式を当ててから描く。
# OTHERS に cam others --json の出力のファイルを入れておくと、Claude の表の下にそのほかも描く
scenario() {
    local name="$1" now
    now=$(at "$2")
    cat >"$tmp/rows"
    HOME="$tmp/home" CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW="$now" "$cam" usage --json \
        | jq --argjson now "$now" '.fetched_at = $now | .accounts |= map(.email = "\(.name)@example.com")' \
        | jq "${3:-.}" \
        >"$out/$name.json"
    echo "$name: $("$bin" --render "$out/$name.json" "$out/$name.png" "$now" ${OTHERS:+"$OTHERS"})"
}

# 2026-11-28 1:30 の状況（issue #21）。agent は5時間枠が上限、ほかは前日 3:22・3:36 の控えでトークンが期限切れ。
# 控えは5時間より古いので cam auto では使わず、choice は unknown になる。
# 控えの5時間枠はリセット時刻を過ぎているので、usage_row と同じく 0% とリセット時刻 0 にしてある。
scenario unknown "2026-11-28 01:30" <<EOF
agent ok 100.0 62.0 $(at "2026-11-28 03:00") $(at "2026-12-02 10:00") $(at "2026-11-28 01:30")
ceo cached 0 55.0 0 $(at "2026-12-01 09:00") $(at "2026-11-27 03:36") expired
coo cached 0 20.0 0 $(at "2026-12-03 18:00") $(at "2026-11-27 03:22") expired
cto cached 0 31.0 0 $(at "2026-12-02 21:00") $(at "2026-11-27 03:36") expired
shared cached 0 44.0 0 $(at "2026-12-04 08:00") $(at "2026-11-27 03:22") expired
EOF

# 全部が上限の状況。当日の控え（ceo）には日付を付けない。choice は none になる
scenario none "2026-11-28 14:00" <<EOF
agent ok 100.0 62.0 $(at "2026-11-28 15:00") $(at "2026-12-02 10:00") $(at "2026-11-28 14:00")
ceo cached 100.0 55.0 $(at "2026-11-28 16:30") $(at "2026-12-01 09:00") $(at "2026-11-28 12:10") expired
coo ok 40.0 100.0 $(at "2026-11-28 18:00") $(at "2026-11-30 09:00") $(at "2026-11-28 14:00")
EOF

# 選べる状況。控えも無い期限切れ（coo）は、これまでどおり「不明」と理由を行の中に出す
scenario normal "2026-11-28 14:00" <<EOF2
agent ok 20.0 30.0 $(at "2026-11-28 15:00") $(at "2026-12-02 10:00") $(at "2026-11-28 14:00")
coo notoken - - 0 0 0 expired
EOF2

# 2026-12-02 20:35 の状況（issue #32）。agent・cto・shared は 6:52 の控えでトークンが期限切れ。控えは5時間より古いので、
# 5時間枠は「不明」になる。画面がついていれば、CamBar は cam usage --json --refresh でこの3つを更新する。
# dev は、控えも無い期限切れの例として足してある。
# expired は更新を始める前（画面が消えている間もこの表示）。refreshing は更新中の表示で、--refresh が1件目に出す JSON と
# 同じく、refresh_targets を refreshing に写して作る。
# ここでは --refresh を呼ばない。CAM_TEST_USAGE は使用率しか差し替えないので、更新まで進むと本物の Keychain と claude に触る
# （cam も CAM_TEST_USAGE と --refresh の組み合わせを断る）。
rows_1202() {
    cat <<EOF
agent cached 0 62.0 0 $(at "2026-12-05 10:00") $(at "2026-12-02 06:52") expired
ceo ok 35.0 55.0 $(at "2026-12-02 23:00") $(at "2026-12-06 09:00") $(at "2026-12-02 20:35")
coo ok 12.0 20.0 $(at "2026-12-03 00:30") $(at "2026-12-07 18:00") $(at "2026-12-02 20:35")
cto cached 0 31.0 0 $(at "2026-12-06 21:00") $(at "2026-12-02 06:52") expired
dev notoken - - 0 0 0 expired
shared cached 0 44.0 0 $(at "2026-12-04 08:00") $(at "2026-12-02 06:52") expired
EOF
}
rows_1202 | scenario expired "2026-12-02 20:35"
rows_1202 | scenario refreshing "2026-12-02 20:35" '.refreshing = .refresh_targets'

# 2026-12-17 18:18 の状況（issue #94）。coo と shared はトークンの期限切れで、控えは5時間以内（15:03 と 13:33）。
# agent はログインの期限（refreshTokenExpiresAt）を過ぎ、Claude Code が loginEnded を書いた。dev は控えの無いログインの期限切れ
scenario login_ended "2026-12-17 18:18" <<EOF
agent cached 0 62.0 0 $(at "2026-12-19 10:00") $(at "2026-12-17 16:30") login_ended
ceo ok 35.0 55.0 $(at "2026-12-17 20:00") $(at "2026-12-19 09:00") $(at "2026-12-17 18:18")
coo cached 10.0 20.0 $(at "2026-12-17 20:00") $(at "2026-12-19 18:00") $(at "2026-12-17 15:03") expired
cto ok 12.0 31.0 $(at "2026-12-17 21:00") $(at "2026-12-19 21:00") $(at "2026-12-17 18:18")
dev notoken - - 0 0 0 login_ended
shared cached 5.0 44.0 $(at "2026-12-17 19:00") $(at "2026-12-19 08:00") $(at "2026-12-17 13:33") expired
EOF

# 5時間枠が「不明」で、理由の文が短い行（issue #35）。coo は 429（limited）、dev は API から取れなかった（error）で、
# どちらも控えが無い。理由の文を3列にまたがせると、Grid が名前と週次の列を縮め、メールが省略され、
# ほかの行の週次のリセットが折り返していた。長い理由の行（期限切れで控えも無いもの）があると Grid が広がって隠れるので、入れない
scenario short_reason "2026-12-02 20:35" <<EOF
agent ok 20.0 30.0 $(at "2026-12-02 23:00") $(at "2026-12-05 10:00") $(at "2026-12-02 20:35")
ceo ok 35.0 55.0 $(at "2026-12-02 23:00") $(at "2026-12-06 09:00") $(at "2026-12-02 20:35")
coo limited - - 0 0 0 -
dev error - - 0 0 0 -
EOF

# setup-token のコマンド（issue #95）。agent は期限が先、ceo は期限の30日前を切った、shared は見込みの期限を過ぎた。
# 目印（~/.cam/setup-token/<名前>）の発行日だけを置く。使用率の行は cam が setup-token のコマンドに出す形。
# メニューには、期限が先でも近くても過ぎていても、setup-token の文と期限の文を出さない（cam usage には出す）。
# 描いた PNG を OCR で読み、その文が無く、statusline で見た時刻、使用率、タイトルが出ていることを確かめる。違えば終了コード 1
mkdir -p "$tmp/home/.cam/setup-token"
echo "$(at "2026-12-17 00:00") $(at "2026-12-17 00:00") -" >"$tmp/home/.cam/setup-token/agent"
echo "$(at "2025-12-30 00:00") $(at "2025-12-30 00:00") -" >"$tmp/home/.cam/setup-token/ceo"
echo "$(at "2025-12-01 00:00") $(at "2025-12-01 00:00") -" >"$tmp/home/.cam/setup-token/shared"
# agent は statusline で18:40 に見た値（1を足したもの）、ceo は statusline の控えが無い、cto は前の日に見た値で5時間枠はリセット済み
echo "$(at "2026-12-17 00:00") $(at "2026-12-17 00:00") -" >"$tmp/home/.cam/setup-token/cto"
st_title=$(scenario setup_token "2026-12-17 19:00" <<EOF
agent ok 42 55 $(at "2026-12-17 19:50") $(at "2026-12-23 12:00") $(at "2026-12-17 18:40") statusline - 0
ceo error - - 0 0 0 st-nodata - 0
coo ok 20.0 58.0 $(at "2026-12-17 22:00") $(at "2026-12-21 10:00") $(at "2026-12-17 19:00")
cto ok 0 37 0 $(at "2026-12-23 19:00") $(at "2026-12-16 23:10") statusline - 0
shared notoken - - 0 0 0 st-expired
EOF
)
echo "$st_title"
rm -rf "$tmp/home/.cam/setup-token"
[[ "$st_title" == "setup_token: title: cto 0%" ]] || { echo "setup_token: タイトルが cto 0% でない" >&2; exit 1; }
swiftc -O "$here/ocr.swift" -o "$tmp/ocr"
"$tmp/ocr" "$out/setup_token.png" >"$out/setup_token.ocr.txt"
expect_ocr() {  # expect_ocr <説明> <grep -E の式> <件数>
    local n
    n=$(grep -cE "$2" "$out/setup_token.ocr.txt" || true)
    [[ "$n" == "$3" ]] || { echo "setup_token: $1 が $3 件のはずが $n 件（$out/setup_token.ocr.txt）" >&2; exit 1; }
}
expect_ocr "setup-token の語" 'setup-token' 0
expect_ocr "期限の文" '期限' 0
expect_ocr "agent の 18:40 に statusline で見た値" '^18:40 ?に ?statusline ?で見た値$' 1
expect_ocr "cto の 12/16 23:10 に statusline で見た値" '^12/16 23:10 ?に ?statusline ?で見た値$' 1
for p in 42% 55% 20% 58% 0% 37%; do expect_ocr "使用率 $p" "^$p\$" 1; done
echo "setup_token: OCR で setup-token と期限の文が無く、statusline の時刻と使用率があることを確かめた"

# そのほか（issue #105）。cam others --json の出力も cam 自身に作らせる。codex・agy・grok は一時 HOME の .local/bin に置いた
# 偽物（tests/fixtures/others/fakes.sh）で、2026-12-20 の実測の形のフィクスチャを返す。本物の CLI は呼ばない。
# others は取れた状況。others_fallback は 7:40 に --fresh で取り直し、Codex は応答が無く控え（5時間枠はリセット時刻を
# 過ぎた）、agy は控えが無いまま時間切れ、Grok は知らない JSON を返した状況
. "$here/../tests/fixtures/others/fakes.sh"
fix="$here/../tests/fixtures/others"
fx="$tmp/others-fx"
mkdir -p "$fx"
others_fakes "$tmp/home/.local/bin" "$fx" "$tmp/others-calls"
cp "$fix/codex_20261220.json" "$fx/codex"
cp "$fix/agy_20261220.json" "$fx/agy.out"
cp "$fix/grok_error.txt" "$fx/grok.err"
echo 1 >"$fx/grok.rc"
others_json() {  # others_json <書き出し先> <今の時刻> [cam others の引数...]
    local dest="$1" now n
    now=$(at "$2")
    shift 2
    for n in codex agy grok; do
        grep -qx '# cam-others-fake' "$tmp/home/.local/bin/$n" || { echo "中断: 偽の $n が無い" >&2; exit 2; }
    done
    HOME="$tmp/home" CAM_TEST_NOW="$now" "$cam" others --json "$@" >"$dest"
}
rows_others() {
    cat <<EOF
agent ok 20.0 30.0 $(at "2026-12-20 04:00") $(at "2026-12-23 10:00") $(at "2026-12-20 02:00")
ceo ok 35.0 55.0 $(at "2026-12-20 05:00") $(at "2026-12-24 09:00") $(at "2026-12-20 02:00")
EOF
}
others_json "$out/others.others.json" "2026-12-20 02:00"
rows_others | OTHERS="$out/others.others.json" scenario others "2026-12-20 02:00"
echo exit >"$fx/codex.mode"
echo 3 >"$fx/agy.sleep"
rm -f "$tmp/home/.cam/others-cache/agy.json" "$fx/grok.rc" "$fx/grok.err"
cp "$fix/grok_unknown.json" "$fx/grok.out"
CAM_OTHERS_TIMEOUT=1 others_json "$out/others_fallback.others.json" "2026-12-20 07:40" --fresh
rows_others | OTHERS="$out/others_fallback.others.json" scenario others_fallback "2026-12-20 07:40"
