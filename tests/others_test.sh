#!/bin/bash
# cam others --json（issue #105）の試験。Codex・agy・Grok のプランの使用枠を読んで JSON に組み立てるところを見る。
# 本物の codex・agy・grok は呼ばない。HOME を一時ディレクトリに替え、$HOME/.local/bin に偽物を置き、PATH から
# 本物の ~/.local/bin と Homebrew を外す。走らせる前に、cam が使う場所と PATH の両方で偽物が見つかることを確かめ、
# 違えば中断する。フィクスチャは tests/fixtures/others にある（2026-12-20 の実測の出力から accountId などを偽の値にしたもの）。
# 使い方: tests/others_test.sh   （失敗があれば終了コード 1、中断は 2）
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CAM="$ROOT/cam"
FIX="$ROOT/tests/fixtures/others"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
# shellcheck source=fixtures/others/fakes.sh
. "$FIX/fakes.sh"

export HOME="$tmp/home"
export PATH="$HOME/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
FX="$tmp/fx"
CALLS="$tmp/calls"
NOW=1797700000

check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}

# guard [欠けている偽物...] : 偽物だけが見つかり、名指しした物はどこにも見つからないことを確かめる
guard() {
    local n seen
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    for n in codex agy grok; do
        seen=$(command -v "$n" || true)
        if [[ " $* " == *" $n "* ]]; then
            [[ -z "$seen" ]] || { echo "中断: $n が見つかる: $seen"; exit 2; }
        else
            [[ "$seen" == "$HOME/.local/bin/$n" ]] || { echo "中断: $n が偽物を指していない: $seen"; exit 2; }
            grep -qx '# cam-others-fake' "$seen" || { echo "中断: $n に偽物の目印が無い"; exit 2; }
        fi
    done
}

# scene <codex の応答> <agy の出力> <grok の出力> [grok の終了コード] : 偽物と控えを作り直す
scene() {
    rm -rf "$HOME" "$FX" "$CALLS"
    mkdir -p "$HOME/.cam" "$FX"
    : >"$CALLS"
    others_fakes "$HOME/.local/bin" "$FX" "$CALLS"
    cp "$FIX/$1" "$FX/codex"
    cp "$FIX/$2" "$FX/agy.out"
    if [[ "${4:-0}" == 0 ]]; then cp "$FIX/$3" "$FX/grok.out"; else cp "$FIX/$3" "$FX/grok.err"; echo "$4" >"$FX/grok.rc"; fi
}

# others [cam others の引数...] : 標準出力を $tmp/out、終了コードを $tmp/rc に残す。時刻は $AT（無ければ NOW）
others() {
    guard ${MISSING:-}
    CAM_TEST_NOW="${AT:-$NOW}" "$CAM" others "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    echo $? >"$tmp/rc"
}
q() { jq -c "$1" "$tmp/out"; }
calls_of() { grep -c "^$1 " "$CALLS" | tr -d ' '; }

# 1. 2026-12-20 の実測の形。Codex は limitId が codex だけ、agy は Gemini Models の2枠、Grok はシェルからは出せない
scene codex_20261220.json agy_20261220.json grok_error.txt 1
others --json
check "実測: 終了コード 0、製品は Codex・agy・Grok の順" "$(cat "$tmp/rc") $(q '[.products[].id]')" '0 ["codex","agy","grok"]'
check "実測: 取得の時刻" "$(q .fetched_at)" "$NOW"
check "実測: Codex は ok、プランと控えでない印" "$(q '.products[0] | [.status, .plan, .from_cache, .as_of]')" "[\"ok\",\"plus\",false,$NOW]"
check "実測: Codex の枠は5時間と週次で、使用率とリセット時刻をそのまま出す" \
    "$(q '[.products[0].groups[] | {id, windows: [.windows[] | [.name, .used_percent, .resets_at, .window_mins, .reset_passed]]}]')" \
    '[{"id":"codex","windows":[["5時間",0,1797719490,300,false],["週次",91,1798050104,10080,false]]}]'
check "実測: Codex のリセット回数の残りと ordinaryUsageAllowed" "$(q '.products[0] | [.reset_credits, .ordinary_usage_allowed]')" '[1,true]'
check "実測: Codex のバケットの項目" \
    "$(q '.products[0].groups[0] | [.plan, .credits.balance, .individual_limit, .spend_control_reached, .rate_limit_reached_type]')" \
    '["plus","0",null,false,null]'
check "実測: accountId と rateLimitUpsell はどこにも出さない" \
    "$(grep -c 'acct-fixture\|accountId\|upsell\|Upsell' "$tmp/out")" "0"
check "実測: agy は Gemini Models の2枠で、使用率は 1 − remaining_fraction" \
    "$(q '.products[1] | [.status, (.groups[] | .name, [.windows[] | [.id, .name, (.used_percent * 100 | round), .resets_at, .reset_time]])]')" \
    '["ok","Gemini Models",[["gemini-weekly","週次",436,1798048058,"2026-12-23T17:47:38Z"],["gemini-5h","5時間",341,1797718412,"2026-12-19T22:13:32Z"]]]'
check "実測: agy の枠の元の名前と説明も残す" "$(q '.products[1].groups[0].windows[0] | [.label, .window, (.description | length > 0)]')" \
    '["Weekly Limit Remaining","weekly",true]'
check "実測: Grok は不明で、理由は短い日本語、枠は空で 0% を作らない" \
    "$(q '.products[2] | [.status, .reason, .groups, .raw]')" \
    '["unknown","grok usage はシェルからはまだ使用枠を出せない（grok の中の /usage で見る）",[],null]'
check "実測: 呼び方は codex app-server（read-only・never）、agy と grok は usage --json" \
    "$(sort "$CALLS" | tr '\n' '|')" "agy usage --json|codex -s read-only -a never app-server|grok usage --json|"

# 2. Codex の枠が増えた: rateLimitsByLimitId の全部を出す。secondary の無いバケットは1枠、1440分は「1日」
scene codex_more_buckets.json agy_20261220.json grok_error.txt 1
others --json
check "枠が増えた: バケットを全部、元の順で出す" \
    "$(q '[.products[0].groups[] | [.id, .name, [.windows[] | [.id, .name, .used_percent]]]]')" \
    '[["codex",null,[["primary","5時間",0],["secondary","週次",91]]],["codex-spark","GPT-5.3-Codex-Spark",[["primary","5時間",12.5]]],["codex-review",null,[["primary","1日",40]]]]'

# 3. rateLimitsByLimitId が無い: rateLimits を1件
scene codex_rate_limits_only.json agy_20261220.json grok_error.txt 1
others --json
check "rateLimits だけ: 1件出す" "$(q '[.products[0].status, [.products[0].groups[] | .id, (.windows | length)]]')" '["ok",["codex",2]]'

# 4. Codex の値が欠けた: secondary が無ければ省き、usedPercent と resetsAt が無ければ null のまま（0 にしない）
scene codex_missing.json agy_20261220.json grok_error.txt 1
others --json
check "欠けた: 欠けた値は null、無い窓は省く、リセット回数は 0" \
    "$(q '.products[0] | [.status, [.groups[0].windows[] | [.name, .used_percent, .resets_at]], .reset_credits]')" \
    '["ok",[["5時間",null,null]],0]'
others
check "欠けた: 文字の出力は「不明」と出し、リセット残り 0 は出さない" \
    "$(grep -c '5時間  不明' "$tmp/out") $(grep -c 'リセット残り' "$tmp/out")" "1 0"

# 5. Codex がエラーを返した（未ログインなど）: 枠なしではなく不明と理由
scene codex_error.json agy_20261220.json grok_error.txt 1
others --json
check "Codex のエラー: 不明と理由" "$(q '.products[0] | [.status, .reason, .groups]')" '["unknown","codex: not logged in",[]]'

# 6. agy の groups が空: 枠が無いとは決めず、不明と理由
scene codex_20261220.json agy_empty.json grok_error.txt 1
others --json
check "agy の groups が空: 不明と理由" "$(q '.products[1] | [.status, .reason, .groups]')" '["unknown","agy の出力の groups が空",[]]'

# 7. agy の groups と枠が増えた・欠けた: 全部出す。remaining_fraction が無ければ null、小数秒のリセット時刻も読む、
#    知らない window は元の名前、読めない時刻は null
scene codex_20261220.json agy_more_groups.json grok_error.txt 1
others --json
check "agy の枠が増えた・欠けた" \
    "$(q '[.products[1].groups[] | [.name, [.windows[] | [.name, .used_percent, .resets_at]]]]')" \
    '[["Gemini Models",[["週次",4.360240697860718,1798048058],["5時間",null,1797718412]]],["Claude Models",[["週次",50,1798070400],["Odd Window",0,null]]]]'

# 8. Grok が知らない JSON を返した: 枠に分けず、生のまま raw に入れる
scene codex_20261220.json agy_20261220.json grok_unknown.json 0
others --json
check "Grok の知らない JSON: ok で、raw は出力そのまま、枠は空" \
    "$(q '.products[2] | [.status, .groups, .raw]')" "[\"ok\",[],$(jq -Rs 'sub("\\s+$"; "")' "$FIX/grok_unknown.json")]"
others
check "Grok の知らない JSON: 文字の出力は「未解釈の JSON」" "$(grep -c '未解釈の JSON: {"plan":"SuperGrok"' "$tmp/out")" "1"

# 9. 時間切れ: その製品だけ不明にし、ほかは出す。止めた偽物は残さない
scene codex_20261220.json agy_20261220.json grok_error.txt 1
echo 5 >"$FX/agy.sleep"
start=$(date +%s)
CAM_OTHERS_TIMEOUT=1 others --json
took=$(( $(date +%s) - start ))
check "時間切れ: agy だけ不明で、Codex と Grok はそのまま" \
    "$(q '[.products[] | [.id, .status, .reason]]')" \
    '[["codex","ok",null],["agy","unknown","1秒で終わらなかった"],["grok","unknown","grok usage はシェルからはまだ使用枠を出せない（grok の中の /usage で見る）"]]'
check "時間切れ: 5秒待つ偽物を待たずに終わる（4秒未満）" "$(( took < 4 ))" "1"
sleep 1
check "時間切れ: 止めた偽物の agy は残っていない" "$(pgrep -f "$HOME/.local/bin/agy" | wc -l | tr -d ' ')" "0"

# 10. codex app-server が id 2 に答えずに終わった / 答えずに止まった
scene codex_20261220.json agy_20261220.json grok_error.txt 1
echo exit >"$FX/codex.mode"
others --json
check "答えずに終わった: 不明と理由" "$(q '.products[0] | [.status, .reason]')" '["unknown","codex app-server が応答を返さずに終わった"]'
echo hang >"$FX/codex.mode"
CAM_OTHERS_TIMEOUT=1 others --json
check "答えずに止まった: 時間切れの理由" "$(q '.products[0] | [.status, .reason]')" '["unknown","1秒で終わらなかった"]'
sleep 1
check "答えずに止まった: 偽物の codex は残っていない" "$(pgrep -f "$HOME/.local/bin/codex" | wc -l | tr -d ' ')" "0"

# 11. CLI が無い
scene codex_20261220.json agy_20261220.json grok_error.txt 1
rm -f "$HOME/.local/bin/grok"
MISSING=grok others --json
check "CLI が無い: 不明と理由、ほかは出す" "$(q '[.products[] | [.status, .reason]]')" '[["ok",null],["ok",null],["unknown","grok が見つからない"]]'

# 12. 控え（60秒）: 60秒以内は CLI を呼ばずに控えを出す。--fresh は控えを使わず呼ぶ。
#     取れなければ控えと理由を両方出す
scene codex_20261220.json agy_20261220.json grok_error.txt 1
others --json
check "控え: 取れた製品だけ控えを書く" "$(ls "$HOME/.cam/others-cache" | tr '\n' ' ')" "agy.json codex.json "
check "控え: 控えにも accountId と rateLimitUpsell は無い" "$(cat "$HOME/.cam/others-cache"/* | grep -c 'acct-fixture\|accountId\|psell')" "0"
echo exit >"$FX/codex.mode"
: >"$CALLS"
AT=$((NOW + 30)) others --json
check "控え: 30秒後は Codex と agy を呼ばず、控えを ok で出す" \
    "$(calls_of codex) $(calls_of agy) $(calls_of grok) $(q '[.products[0:2][] | [.status, .from_cache, .as_of]]')" \
    "0 0 1 [[\"ok\",true,$NOW],[\"ok\",true,$NOW]]"
: >"$CALLS"
AT=$((NOW + 30)) others --json --fresh
check "控え: --fresh は呼ぶ。Codex は取れず、控えの値と理由を cached で出す" \
    "$(calls_of codex) $(q '.products[0] | [.status, .reason, .from_cache, .as_of, [.groups[0].windows[] | [.used_percent, .reset_passed]]]')" \
    "1 [\"cached\",\"codex app-server が応答を返さずに終わった\",true,$NOW,[[0,false],[91,false]]]"
: >"$CALLS"
AT=$((NOW + 91)) others --json
check "控え: 控えを取ってから61秒後は控えを使わずに呼ぶ（agy の控えは NOW+30 に取り直してある）" "$(calls_of codex) $(calls_of agy)" "1 1"

# 13. 控えのリセット時刻を過ぎた枠だけ、使用率を 0 にして印を付ける（5時間枠は 1797719490 にリセット）
AT=1797719590 others --json
check "リセット後の控え: 過ぎた5時間枠だけ 0 と印、週次は控えの値" \
    "$(q '.products[0] | [.status, [.groups[0].windows[] | [.name, .used_percent, .reset_passed]]]')" \
    '["cached",[["5時間",0,true],["週次",91,false]]]'
AT=1797719590 others
check "リセット後の控え: 文字の出力の Codex の5時間枠に「リセット時刻を過ぎた控え」" "$(sed -n 3p "$tmp/out")" "    5時間  0%  リセット時刻を過ぎた控え"

# 14. 文字の出力（JST）。リセット回数は 0 より多いときだけ出す
scene codex_20261220.json agy_20261220.json grok_error.txt 1
others
check "文字: Codex の見出しと枠、リセット残り" \
    "$(sed -n '2,5p' "$tmp/out" | tr '\n' '|')" \
    "Codex（plus）|    5時間  0%  12/20 7:31 リセット|    週次  91%  12/24 3:21 リセット|  リセット残り 1|"

# 15. cam usage と cam auto はそのほかの CLI を呼ばない
scene codex_20261220.json agy_20261220.json grok_error.txt 1
mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles/aa"
printf '#!/bin/sh\n# cam-test-fake\necho "launched aa $*"\n' >"$HOME/.cam/bin/aa"
chmod +x "$HOME/.cam/bin/aa"
echo "aa ok 10.0 20.0 $((NOW + 3600)) $((NOW + 86400)) $NOW" >"$tmp/rows"
guard
CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW=$NOW "$CAM" usage --json >/dev/null 2>&1
CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW=$NOW "$CAM" auto >/dev/null 2>&1 </dev/null
check "cam usage と cam auto: codex・agy・grok を呼ばない" "$(wc -l <"$CALLS" | tr -d ' ')" "0"

# 16. 知らない引数は断る
others --bogus
check "知らない引数: 終了コード 1" "$(cat "$tmp/rc")" "1"

exit $fail
