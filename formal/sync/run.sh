#!/bin/bash
# formal/sync の全検査を流し直し、RESULT.md の判定どおりかを終了コードで返す。
#   0 = RESULT.md のとおり（既知の反例だけが出て、ほかの性質は全ケースで通った。反例の再現は「不具合あり」の 1 を返し、#72 で直った S2 の再現は 0 を返した）
#   1 = RESULT.md と違う（新しい落ち方が出た、既知の反例が消えた、ケース数が合わない）
#   2 = 中断（偽 HOME を作れない、cam の中身が lib.sh の CAM_SHA_EXPECTED と違う）
# 使い方: formal/sync/run.sh [--quick]   --quick は sweep を流さず、$ART にある前回の結果を数え直す
# 並列数は CAM49_JOBS（既定 8）。cam sync を約 9700 回（4250 ケース×2回、3回目 447 回、links 528 回、再現と変異試験）、
# cam trust を 7776 回走らせる。通しの時間は測っていない（個別に流したときは sweep 全体で約 15 分、trust.sh で約 15 分、10 並列）。
set -u
. "$(dirname "$0")/lib.sh"
check_cam_sha
rc=0
bad() { echo "!! $*"; rc=1; }
log="$ART/run.log"
mkdir -p "$ART"
exec > >(tee "$log") 2>&1

if [[ "${1:-}" != --quick ]]; then
    "$SYNC_DIR/sweep.sh" || true
    "$SYNC_DIR/links.sh" || true
    "$SYNC_DIR/trust.sh" || true
fi

echo
echo "== 判定（既知の反例と照らす）"
# sweep: 出てよい落ち方。S5 は初めての起動の直後の控えの書き直し、S6 は明示的な null
for g in mcp trust top lm gh ext model; do
    f="$ART/results-$g.jsonl"
    [[ -f "$f" ]] || { bad "$g: 結果が無い"; continue; }
    want=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py "$g" | wc -l | tr -d ' ')
    have=$(wc -l <"$f" | tr -d ' ')
    [[ "$have" == "$want" ]] || bad "$g: 結果 $have 行、ケース $want 件"
    case "$g" in
        # EXIT2:5 は、1回目が S7 の jq の失敗で止まって残したロックを、2回目が pid の無いプロセスのロックとしてすぐ消し（#55）、
        # 同じ失敗でもう一度止まるもの。前の版は1分待つ間ロック無しで進み、共通の項目を飛ばしていたので 0 で終わっていた
        gh) allow='. != "S6" and (startswith("EXIT1:5") | not) and (startswith("EXIT2:5") | not) and . != "S7" and . != "S8" and . != "S8m"' ;;
        top) allow='. != "S5:.cam/shared-config.json" and . != "S6"' ;;
        *) allow='. != "S5:.cam/shared-config.json"' ;;
    esac
    unexpected=$(jq -r ".fails[] | select($allow)" "$f" | sort | uniq -c)
    [[ -z "$unexpected" ]] || bad "$g: 想定外の落ち方: $unexpected"
    # S5 は初めての起動（fresh）のケースだけで落ちる
    s5x=$(jq -c 'select((.fails | index("S5:.cam/shared-config.json")) != null and .fresh == false)' "$f" | wc -l | tr -d ' ')
    [[ "$s5x" == 0 ]] || bad "$g: 初めての起動でないのに S5 が落ちた（$s5x 件）"
    printf '   %-6s %5s 件  S5 %4s 件  S6 %4s 件  取り込み %4s 件  初めての起動 %4s 件  書いた %4s 件\n' "$g" "$have" \
        "$(jq -c 'select(.fails | index("S5:.cam/shared-config.json"))' "$f" | wc -l | tr -d ' ')" \
        "$(jq -c 'select(.fails | index("S6"))' "$f" | wc -l | tr -d ' ')" \
        "$(jq -c 'select(.adopted == true)' "$f" | wc -l | tr -d ' ')" \
        "$(jq -c 'select(.fresh == true)' "$f" | wc -l | tr -d ' ')" \
        "$(jq -c 'select((.w | length) > 0)' "$f" | wc -l | tr -d ' ')"
done
# 落ち方ごとに、出てよい入力に限られているかを検算する（ケースの中身は gen.py で作り直して突き合わせる）
#   top の S6: 共通の項目に明示的な null がある
#   gh の S6: githubRepoPaths に値が null の鍵がある
#   gh の EXIT1:5・S7・S8・S8m: githubRepoPaths がオブジェクトでないファイルがある
chk() {  # chk <生成> <落ち方の jq 条件> <入力の jq 条件> <説明>
    local g="$1" f="$ART/results-$1.jsonl" n
    [[ -f "$f" ]] || return 0
    n=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py "$g" | jq -s --slurpfile r "$f" "
        (map({key: .id, value: ($3)}) | from_entries) as \$c
        | [\$r[] | select(($2) and (\$c[.id] | not))] | length")
    [[ "$n" == 0 ]] || bad "$g: $4 以外で落ちた（$n 件）"
}
nul='[.files[] | select(. != null) | has("theme") and .theme == null] | any'
rnull='[.files[] | select(. != null) | .githubRepoPaths | objects | has("r") and .r == null] | any'
nonobj='[.files[] | select(. != null) | has("githubRepoPaths") and (.githubRepoPaths | type) != "object"] | any'
chk top '.fails | index("S6") != null' "$nul" "明示的な null"
chk gh '.fails | index("S6") != null' "$rnull" "githubRepoPaths の null の値"
chk gh '.fails | any(startswith("EXIT") or . == "S7" or . == "S8" or . == "S8m")' "$nonobj" "オブジェクトでない githubRepoPaths"
# model: S16 を書き換えた件数（既知の場合を除く）
if [[ -f "$ART/results-model.jsonl" ]]; then
    echo "   model: model を書いた $(jq -c 'select(.wrote_model)' "$ART/results-model.jsonl" | wc -l | tr -d ' ') 件、うち控えと同じ（既知の制限）$(jq -c 'select(.wrote_model and .known)' "$ART/results-model.jsonl" | wc -l | tr -d ' ') 件"
fi

# links: 出てよい落ち方。別の場所を指すリンクが残る、PER_ACCOUNT の相対リンクが残る、~/.claude に .cam-replaced があると止まる
f="$ART/results-links.jsonl"
if [[ -f "$f" ]]; then
    unexpected=$(jq -r 'select(.name != ".cam-replaced" or .master == "absent" or (.profile | IN("file", "dir") | not)) | .fails[] | select(startswith("S14-kept-link:") or startswith("S14-pa-link:") | not)' "$f" | sort | uniq -c)
    [[ -z "$unexpected" ]] || bad "links: 想定外の落ち方: $unexpected"
    s13=$(jq -c 'select(.fails | index("S13"))' "$f" | wc -l | tr -d ' ')
    [[ "$s13" == 0 ]] || bad "links: S13（実体が消えた）が $s13 件"
    pa=$(jq -c 'select(any(.fails[]; startswith("S14-pa-link:")) and .profile != "link-master-relative")' "$f" | wc -l | tr -d ' ')
    [[ "$pa" == 0 ]] || bad "links: 相対リンク以外で PER_ACCOUNT のリンクが残った（$pa 件）"
    kept=$(jq -c 'select(any(.fails[]; startswith("S14-kept-link:")) and .profile != "link-elsewhere")' "$f" | wc -l | tr -d ' ')
    [[ "$kept" == 0 ]] || bad "links: 元がリンクでないのに S14-kept-link（$kept 件）"
    echo "   links  $(wc -l <"$f" | tr -d ' ') 件  S14-kept-link $(jq -c 'select(any(.fails[]; startswith("S14-kept-link:")))' "$f" | wc -l | tr -d ' ') 件  S14-pa-link $(jq -c 'select(any(.fails[]; startswith("S14-pa-link:")))' "$f" | wc -l | tr -d ' ') 件  .cam-replaced で止まる $(jq -c 'select(.name == ".cam-replaced" and any(.fails[]; startswith("EXIT")))' "$f" | wc -l | tr -d ' ') 件"
else
    bad "links: 結果が無い"
fi

# trust17: 落ちてはいけない
f="$ART/results-trust17.jsonl"
if [[ -f "$f" ]]; then
    n=$(jq -c 'select((.fails | length) > 0)' "$f" | wc -l | tr -d ' ')
    [[ "$n" == 0 ]] || bad "trust17: $n 回落ちた"
    # cwd がホーム自身の回（何も書かない）と、いちばん近い .git がホームなので cwd を書いた回（#70、前は S17 の反例）を数える
    ch='(.home == "R" and .cwd == 0) or (.home == "a" and .cwd == 1) or (.home == "b" and .cwd == 2)'
    echo "   trust17 $(wc -l <"$f" | tr -d ' ') 回  書いた $(jq -c 'select(.wrote > 0)' "$f" | wc -l | tr -d ' ') 回  cwd がホーム $(jq -c "select($ch)" "$f" | wc -l | tr -d ' ') 回  一番上がホームなので cwd を書いた（#70）$(jq -c 'select(.home_root)' "$f" | wc -l | tr -d ' ') 回"
else
    bad "trust17: 結果が無い"
fi

echo
echo "== S15"
"$SYNC_DIR/s15.sh" | grep -v '^  '
[[ ${PIPESTATUS[0]} == 0 ]] || bad "s15.sh が落ちた"

echo
echo "== 直った反例の再現（#72・#70 で直った。0 を期待）"
for r in S2-lockless-mcp-loss S17-home-git-root; do   # S17 は #70 で直した
    s="$ROOT/formal/repro/$r.sh"
    [[ -x "$s" ]] || { bad "$r.sh が無い"; continue; }
    "$s" >"$ART/repro-$r.out" 2>&1; e=$?
    echo "   $r: 終了コード ${e}（$(tail -1 "$ART/repro-$r.out")）"
    [[ $e == 0 ]] || bad "$r: 終了コード ${e}（0 を期待）"
done

echo
echo "== 反例の再現（不具合ありの 1 を期待）"
for r in S5-fresh-ledger-rewrite S6-explicit-null-need S7-nonobject-githubRepoPaths S16-pin-indistinguishable \
         S14-foreign-link-kept S14-relative-per-account-link S14-cam-replaced-in-master; do
    s="$ROOT/formal/repro/$r.sh"
    [[ -x "$s" ]] || { bad "$r.sh が無い"; continue; }
    "$s" >"$ART/repro-$r.out" 2>&1; e=$?
    echo "   $r: 終了コード ${e}（$(tail -1 "$ART/repro-$r.out")）"
    [[ $e == 1 ]] || bad "$r: 終了コード ${e}（1 を期待）"
done

echo
echo "== 変異試験（cam の写しを1か所ずつ壊し、判定が落とすことを見る）"
"$SYNC_DIR/mutants.sh" || bad "mutants.sh: 落ちなかった変異がある"

echo
[[ $rc == 0 ]] && echo "結果: RESULT.md のとおり（終了コード 0）" || echo "結果: RESULT.md と違う（終了コード 1）"
exit $rc
