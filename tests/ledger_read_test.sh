#!/bin/bash
# sync_plan が台帳（mcp-distributed.json）を読んだ結果が、前の版の jq -c と同じになる試験（issue #82）。
# ledger_v で jq を省いた形と、jq で読んだ形を、同じ中身のファイルで比べる。
# 比べるのは、ledger に入る文字列と、「jq が値をちょうど1つ出したか」（2つ以上なら sync_plan は失敗して1つずつの同期に回る）。
# 使い方: tests/ledger_read_test.sh   （失敗があれば終了コード 1）
set -u
CAM="$(cd "$(dirname "$0")/.." && pwd)/cam"
fail=0 n=0 fast=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
export HOME="$tmp/home"
mkdir -p "$HOME/.cam"
# cam の関数だけを読み込む（最後の case の手前まで）
main_line=$(grep -n '^case "\${1:-}" in' "$CAM" | tail -n 1 | cut -d: -f1)
head -n $((main_line - 1)) "$CAM" >"$tmp/lib"
# shellcheck disable=SC1091
. "$tmp/lib"
set +e
L="$MCP_LEDGER"

old_read() {  # 前の版の sync_plan と同じ読み方
    local ledger
    ledger=$(jq -c 'if type == "array" then . else [] end' "$L" 2>/dev/null) || ledger='[]'
    printf '%s' "$ledger"
}
new_read() {  # 今の版の sync_plan と同じ読み方
    local ledger
    ledger_v || ledger=$(jq -c 'if type == "array" then . else [] end' "$L" 2>/dev/null) || ledger='[]'
    printf '%s' "$ledger"
}
case_of() {  # case_of <説明>。$L の今の中身で比べる
    local o nw
    n=$((n + 1))
    o=$(old_read; echo x); nw=$(new_read; echo x)
    if ledger_v 2>/dev/null; then fast=$((fast + 1)); fi
    if [[ "$o" == "$nw" ]]; then
        :
    else
        echo "FAIL $1"; echo "     old: $(printf '%q' "$o")"; echo "     new: $(printf '%q' "$nw")"; fail=1
    fi
}

rm -f "$L"; case_of "台帳が無い"
for c in '' $'\n' '  ' '[]' $'[]\n' $'[]\n\n' '["a"]' $'["a","b"]\n' '["agent-board","mcp.x","a_b","u@h:1/p+q"]' \
    '[ "a" ]' '["a" ]' $'[\n"a"]' '["a"] ' '["a"]x' '["a"] ["b"]' '[] []' '{"a":1}' '"a"' '1' 'null' \
    '["a\"b"]' '["a\\b"]' '["aA"]' '["é"]' '["é"]' $'["a\tb"]' '["a",]' '[,"a"]' '["a""b"]' '["a"' \
    '["a",1]' '[1]' '[["a"]]' '["a b"]' '["a,b"]' '["a]"]' '[""]' '["",""]' '["a"]]' '[["a"]' '\["a"]'; do
    printf '%s' "$c" >"$L"; case_of "中身 $(printf '%q' "$c")"
done
printf '["a\0b"]' >"$L"; case_of "NUL を含む"
printf '["a"]\0' >"$L"; case_of "末尾に NUL"
printf '["a"]\r\n' >"$L"; case_of "CRLF"
printf '["\x7f"]' >"$L"; case_of "DEL"
printf '["\xff"]' >"$L"; case_of "UTF-8 でないバイト"
printf '\xef\xbb\xbf["a"]' >"$L"; case_of "BOM"
printf '["a"]' >"$L"; chmod 000 "$L"; case_of "読めない"; chmod 600 "$L"
mkdir -p "$tmp/d"; rm -f "$L"; ln -s "$tmp/d" "$L"; case_of "フォルダへのリンク"; rm -f "$L"
mkdir "$L"; case_of "フォルダ"; rmdir "$L"

# 乱数で作った中身（cam の書く形に近いものと、壊したもの）。同じ並びになるよう種を固定する
RANDOM=82
chars='abcAZ09._:@/+- ,"\[]{}é'
for ((i = 0; i < 400; i++)); do
    s='['
    k=$((RANDOM % 4))
    for ((j = 0; j < k; j++)); do
        ((j > 0)) && s+=','
        w=""
        for ((m = 0; m < RANDOM % 6; m++)); do
            if ((RANDOM % 5 == 0)); then w+="${chars:RANDOM % ${#chars}:1}"; else w+="${chars:RANDOM % 15:1}"; fi
        done
        s+="\"$w\""
    done
    s+=']'
    ((RANDOM % 7 == 0)) && s+=$'\n'
    ((RANDOM % 11 == 0)) && s=" $s"
    printf '%s' "$s" >"$L"; case_of "乱数 $(printf '%q' "$s")"
done

echo "${n}通り（うち jq を省いたもの ${fast}通り）"
if [[ $fail == 0 ]]; then echo "ok   台帳の読み方が前の版の jq と同じ"; else echo "FAIL 台帳の読み方が前の版の jq と違う"; fi
[[ $fast -ge 100 ]] && echo "ok   cam の書く形の台帳では jq を省く" || { echo "FAIL cam の書く形の台帳では jq を省く（${fast}通り）"; fail=1; }
exit $fail
