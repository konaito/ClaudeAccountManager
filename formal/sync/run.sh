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
# sweep: 出てよい落ち方は無い。#64〜#66 の前は、S5（初めての起動の直後の控えの書き直し）、S6（null の扱い）、
# gh の EXIT1:5・EXIT2:5・S7・S8・S8m（オブジェクトでない githubRepoPaths で止まる）を許していた
for g in mcp trust top lm gh ext model; do
    f="$ART/results-$g.jsonl"
    [[ -f "$f" ]] || { bad "$g: 結果が無い"; continue; }
    want=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py "$g" | wc -l | tr -d ' ')
    have=$(wc -l <"$f" | tr -d ' ')
    [[ "$have" == "$want" ]] || bad "$g: 結果 $have 行、ケース $want 件"
    unexpected=$(jq -r ".fails[]" "$f" | sort | uniq -c)
    [[ -z "$unexpected" ]] || bad "$g: 想定外の落ち方: $unexpected"
    printf '   %-6s %5s 件  S5 %4s 件  S6 %4s 件  取り込み %4s 件  初めての起動 %4s 件  書いた %4s 件\n' "$g" "$have" \
        "$(jq -c 'select(.fails | index("S5:.cam/shared-config.json"))' "$f" | wc -l | tr -d ' ')" \
        "$(jq -c 'select(.fails | index("S6"))' "$f" | wc -l | tr -d ' ')" \
        "$(jq -c 'select(.adopted == true)' "$f" | wc -l | tr -d ' ')" \
        "$(jq -c 'select(.fresh == true)' "$f" | wc -l | tr -d ' ')" \
        "$(jq -c 'select((.w | length) > 0)' "$f" | wc -l | tr -d ' ')"
done
# model: S16 を書き換えた件数（既知の場合を除く）
if [[ -f "$ART/results-model.jsonl" ]]; then
    echo "   model: model を書いた $(jq -c 'select(.wrote_model)' "$ART/results-model.jsonl" | wc -l | tr -d ' ') 件、うち控えと同じ（既知の制限）$(jq -c 'select(.wrote_model and .known)' "$ART/results-model.jsonl" | wc -l | tr -d ' ') 件"
fi

# links: 出てよい落ち方は、プロファイルに元からある外を指すリンクが残る（S14-kept-link）だけ。#69 で意図どおりと決めた。
# #67・#68 の前は、PER_ACCOUNT の相対リンクが残る（S14-pa-link）と、~/.claude に .cam-replaced があると止まるのも許していた
f="$ART/results-links.jsonl"
if [[ -f "$f" ]]; then
    unexpected=$(jq -r '.fails[] | select(startswith("S14-kept-link:") | not)' "$f" | sort | uniq -c)
    [[ -z "$unexpected" ]] || bad "links: 想定外の落ち方: $unexpected"
    kept=$(jq -c 'select(any(.fails[]; startswith("S14-kept-link:")) and .profile != "link-elsewhere")' "$f" | wc -l | tr -d ' ')
    [[ "$kept" == 0 ]] || bad "links: 元が外を指すリンクでないのに S14-kept-link（$kept 件）"
    echo "   links  $(wc -l <"$f" | tr -d ' ') 件  S14-kept-link（意図どおり）$(jq -c 'select(any(.fails[]; startswith("S14-kept-link:")))' "$f" | wc -l | tr -d ' ') 件"
else
    bad "links: 結果が無い"
fi

# trust17: 落ちてはいけない
f="$ART/results-trust17.jsonl"
if [[ -f "$f" ]]; then
    n=$(jq -c 'select((.fails | length) > 0)' "$f" | wc -l | tr -d ' ')
    [[ "$n" == 0 ]] || bad "trust17: $n 回落ちた"
    # 書かなかった回を2つに分ける。cwd がホーム自身の回と、cwd はホームでないが書く先（いちばん近い .git）がホームの回（S17 の反例）
    ch='(.home == "R" and .cwd == 0) or (.home == "a" and .cwd == 1) or (.home == "b" and .cwd == 2)'
    echo "   trust17 $(wc -l <"$f" | tr -d ' ') 回  書いた $(jq -c 'select(.wrote > 0)' "$f" | wc -l | tr -d ' ') 回  cwd がホーム $(jq -c "select($ch)" "$f" | wc -l | tr -d ' ') 回  書く先がホーム（S17 の反例）$(jq -c "select(.home_exception and (($ch) | not))" "$f" | wc -l | tr -d ' ') 回"
else
    bad "trust17: 結果が無い"
fi

echo
echo "== S15"
"$SYNC_DIR/s15.sh" | grep -v '^  '
[[ ${PIPESTATUS[0]} == 0 ]] || bad "s15.sh が落ちた"

echo
echo "== 直った反例の再現と、意図どおりと決めた確かめ（0 を期待）"
# S2 は #72、S5・S6・S7・S14 の2本は #64〜#68 で直った。S14-foreign-link-kept は #69 で意図どおりと決めた動きの確かめ
for r in S2-lockless-mcp-loss S5-fresh-ledger-rewrite S6-explicit-null-need S6-gh-null-need S7-nonobject-githubRepoPaths \
         S7-nonobject-projects S14-relative-per-account-link S14-cam-replaced-in-master S14-foreign-link-kept; do
    s="$ROOT/formal/repro/$r.sh"
    [[ -x "$s" ]] || { bad "$r.sh が無い"; continue; }
    "$s" >"$ART/repro-$r.out" 2>&1; e=$?
    echo "   $r: 終了コード ${e}（$(tail -1 "$ART/repro-$r.out")）"
    [[ $e == 0 ]] || bad "$r: 終了コード ${e}（0 を期待）"
done

echo
echo "== 反例の再現（不具合ありの 1 を期待）"
for r in S16-pin-indistinguishable S17-home-git-root; do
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
