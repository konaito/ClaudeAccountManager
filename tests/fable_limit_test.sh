#!/bin/bash
# Fable の週枠の回帰テスト（issue #41）。HOME を一時ディレクトリに替え、Keychain は CAM_TEST_KEYCHAIN、
# API は CAM_TEST_API（コマンドごとのファイル）で差し替えるので、本物の設定・Keychain・API には触らない。
# API の本文は、2026-12-02 に ceo で1回呼んだ応答の形をまねた最小のもの。
# Fable の週枠は limits[] の kind が weekly_scoped で scope.model.display_name が Fable の行に入っている。
# 使い方: tests/fable_limit_test.sh   （失敗があれば終了コード 1）
set -u
CAM="$(cd "$(dirname "$0")/.." && pwd)/cam"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
export CAM_TEST_KEYCHAIN="$tmp/keychain"
export CAM_TEST_API="$tmp/api"
# この試験は API の応答を書き換えて続けて呼ぶので、60秒以内の控えを API の代わりに返す仕組み（issue #51）を切る。
# 控えの挙動は tests/usage_fresh_cache_test.sh で確かめる
export CAM_USAGE_FRESH_SECONDS=0
NOW=$(date +%s)
FUTURE_MS=$(( (NOW + 3600) * 1000 ))
R5=$(date -u -r $((NOW + 3600)) '+%Y-%m-%dT%H:%M:%S.000000+00:00')
R7=$(date -u -r $((NOW + 3 * 86400)) '+%Y-%m-%dT%H:%M:%S.000000+00:00')

# setup <名前...>。コマンドを並べ、期限内のトークンを置く。控えは消す
setup() {
    local n
    rm -rf "$HOME" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API"
    mkdir -p "$HOME/.cam/bin" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API"
    for n in "$@"; do
        touch "$HOME/.cam/bin/$n"
        printf '{"claudeAiOauth":{"accessToken":"x","expiresAt":%s}}\n' "$FUTURE_MS" >"$CAM_TEST_KEYCHAIN/$n"
    done
}
api() {  # api <名前> <本文> <状態コード>
    printf '%s\n%s' "$2" "$3" >"$CAM_TEST_API/$1"
}
# body <5h> <7d> [<Fable>]。Fable を省くと limits に Fable の行を入れない
body() {
    local fable=""
    [[ -n "${3:-}" ]] && fable=",{\"kind\":\"weekly_scoped\",\"group\":\"weekly\",\"percent\":${3%.*},\"percent_precise\":$3,\"resets_at\":\"$R7\",\"scope\":{\"model\":{\"id\":null,\"display_name\":\"Fable\"},\"surface\":null}}"
    printf '{"five_hour":{"utilization":%s,"resets_at":"%s"},"seven_day":{"utilization":%s,"resets_at":"%s"},"seven_day_opus":null,"limits":[{"kind":"session","group":"session","percent":%s,"resets_at":"%s","scope":null},{"kind":"weekly_all","group":"weekly","percent":%s,"resets_at":"%s","scope":null}%s]}' \
        "$1" "$R5" "$2" "$R7" "${1%.*}" "$R5" "${2%.*}" "$R7" "$fable"
}
check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}
json() { "$CAM" usage --json | jq -r "$1"; }

# 1. Fable の週枠だけが 100% の ceo を選ばない（2026-12-02 23:32 の実例に近い形）。
#    ceo は5時間枠も全モデルの週枠も cto より空いているので、Fable の週枠を見なければ ceo を選ぶ
setup ceo cto
api ceo "$(body 10.0 10.0 100.0)" 200
api cto "$(body 50.0 50.0 20.0)" 200
check "Fable の週枠が 100% のコマンドを選ばない（--json）" "$(json '"\(.choice) \(.best)"')" "normal cto"
check "Fable の週枠を --json に出す" \
    "$(json '.accounts[] | select(.name == "ceo") | "\(.seven_day_fable == 100) \(.seven_day_fable_resets_at != null)"')" "true true"
check "Fable の週枠を cam usage に出す" "$("$CAM" usage | grep -c '^  ceo .*Fable 100.0%')" "1"
check "Fable の週枠が 100% のコマンドを選ばない（cam usage）" "$("$CAM" usage | grep '^cam auto:')" "cam auto: cto"

# 2. 控えに Fable の週枠も書き、API が 429 のときは控えの Fable の値で選ぶ
check "控えに Fable の週枠を書く" "$(awk '{print NF, $6}' "$HOME/.cam/usage-cache/ceo")" "7 100.0"
api ceo '{"error":"rate_limited"}' 429
check "429 でも控えの Fable の週枠で選ばない" \
    "$(json '"\(.choice) \(.best) \(.accounts[0].status) \(.accounts[0].seven_day_fable == 100)"')" "normal cto cached true"

# 3. 古い形（5列）の控えも読める。Fable の週枠は分からないので、それだけでは候補から外さない
echo "10.0 10.0 $((NOW + 3600)) $((NOW + 3 * 86400)) $((NOW - 600))" >"$HOME/.cam/usage-cache/ceo"
check "5列の控えを読む" \
    "$(json '.accounts[0] | "\(.status) \(.five_hour == 10) \(.seven_day == 10) \(.seven_day_fable)"')" "cached true true null"
check "5列の控えのコマンドも候補にする" "$(json '"\(.choice) \(.best)"')" "normal ceo"

# 4. 控えの Fable の週枠のリセット時刻を過ぎていれば 0% にする
echo "10.0 10.0 $((NOW + 3600)) $((NOW + 3 * 86400)) $((NOW - 600)) 100.0 $((NOW - 60))" >"$HOME/.cam/usage-cache/ceo"
check "リセットを過ぎた控えの Fable の週枠は 0%" \
    "$(json '"\(.accounts[0].seven_day_fable == 0) \(.accounts[0].seven_day_fable_resets_at) \(.best)"')" "true null ceo"

# 5. Fable の行が無い本文（Fable の週枠の無いプラン）は、これまでどおり5時間枠と全モデルの週枠で選ぶ
setup ceo
api ceo "$(body 10.0 10.0)" 200
check "Fable の行が無ければ null で、候補にする" \
    "$(json '"\(.accounts[0].status) \(.accounts[0].seven_day_fable) \(.best)"')" "ok null ceo"
check "Fable の行が無ければ控えの Fable の欄は -" "$(awk '{print NF, $6, $7}' "$HOME/.cam/usage-cache/ceo")" "7 - 0"

# 6. limits の形が違っても、5時間枠と全モデルの週枠は読む（limits は公開されていない形なので変わりうる）
api ceo '{"five_hour":{"utilization":12.0,"resets_at":"2026-11-28T10:00:00.000000+00:00"},"seven_day":{"utilization":40.0,"resets_at":"2026-12-01T00:00:00+00:00"},"limits":"x"}' 200
check "limits の形が違っても ok" \
    "$(json '.accounts[0] | "\(.status) \(.five_hour == 12) \(.seven_day == 40) \(.seven_day_fable)"')" "ok true true null"
api ceo '{"five_hour":{"utilization":12.0,"resets_at":"2026-11-28T10:00:00.000000+00:00"},"seven_day":{"utilization":40.0,"resets_at":"2026-12-01T00:00:00+00:00"},"limits":[null,{"kind":"weekly_scoped","scope":null},{"kind":"weekly_scoped","percent":30,"scope":{"model":null}}]}' 200
check "limits に Fable 以外の行や null があっても ok" \
    "$(json '.accounts[0] | "\(.status) \(.seven_day_fable)"')" "ok null"

exit $fail
