#!/bin/bash
# 前の版の cam と、この作業ツリーの cam を、同じ偽の HOME・同じ時刻で走らせ、出力を丸ごと突き合わせる（issue #47）。
# 見るのは、標準出力、標準エラー、終了コード、走った後の偽の HOME のファイル（名前と中身の sha1）、偽の claude が呼ばれた記録。
# シーンと走らせるコマンドの一覧は下の SCENES と CMDS。シーンの中身は fixture.sh の scene にある。
# 使い方: compare_old_new.sh [比べる版=origin/main] [証拠を置くディレクトリ] [シーン,シーン...]
#   シーンを省くと全部のシーンを比べる。
#   証拠のディレクトリには、組み合わせごとの old/new の出力と diff、まとめ（summary.txt）を置く。
#   差が1つでもあれば終了コード 1、中断は 2。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../../.." && pwd)"
REF="${1:-origin/main}"
MAIN="$(cd "$(git -C "$REPO" rev-parse --git-common-dir)/.." && pwd)"
OUT="${2:-$MAIN/artifacts/verify-cam/compare-$(date +%Y%m%d-%H%M%S)}"
FX=$(mktemp -d); trap 'rm -rf "$FX"' EXIT
FX=$(cd "$FX" && pwd -P)
. "$HERE/fixture.sh"
fx_init
mkdir -p "$OUT"
git -C "$REPO" show "$REF:cam" >"$FX/cam_old" || { echo "中断: $REF の cam が読めない" >&2; exit 2; }
chmod +x "$FX/cam_old"
NEW="$REPO/cam"
cd "$FX/work" || exit 2

SCENES=(mixed badjson settings settings_cwd managed limit fallback
    prefix_first prefix_adopt prefix_ledger_space prefix_ledger_empty prefix_ledger_odd prefix_conflict prefix_fresh
    prefix_badjson prefix_lock prefix_trusted prefix_model prefix_upgrade)
if [[ -n "${3:-}" ]]; then IFS=, read -r -a SCENES <<<"$3"; fi
# 1行に「環境変数の割り当て（無ければ -）|cam の引数」
CMDS=(
    "-|list"
    "-|usage"
    "-|usage --json"
    "-|usage --json --refresh"
    "-|auto"
    "-|auto --model default"
    "-|auto --model opus"
    "-|auto --resume"
    "ANTHROPIC_MODEL=fable|usage --json"
    "ANTHROPIC_MODEL=opus|auto"
    "ANTHROPIC_MODEL=fable|usage"
    "ANTHROPIC_DEFAULT_OPUS_MODEL=fable-x|usage --json"
    "ANTHROPIC_DEFAULT_MODEL=fable|auto --model default"
)
# prefix_* のシーンで走らせるもの（起動用コマンドの前段、issue #82）。「 ; 」で区切ると、同じ HOME で順に走らせる。
# 3つ目は起動用コマンドと同じ並びを2回くり返し、2回目（何も変わっていない同期）も比べる
PREFIX_CMDS=(
    "-|trust"
    "-|sync aa"
    "-|trust ; sync aa ; trust ; sync aa ; sync bb"
)

# run <cam> <シーン> <コマンドの行> <出力先の接頭辞>
run() {
    local cam="$1" sc="$2" envs=${3%%|*} args=${3#*|} p="$4" f one rc
    local -a a e=()
    [[ "$envs" == - ]] || read -r -a e <<<"$envs"
    scene "$sc"
    guard
    : >"$p.out"; : >"$p.err"; : >"$p.rc"
    while [[ -n "$args" ]]; do
        one=${args%% ; *}
        [[ "$one" == "$args" ]] && args="" || args=${args#* ; }
        read -r -a a <<<"$one"
        env ${e[@]+"${e[@]}"} "$cam" "${a[@]}" >>"$p.out" 2>>"$p.err" </dev/null
        rc=$?
        echo "$rc" >>"$p.rc"
    done
    # 走った後の HOME。リンクは行き先、ファイルは中身の sha1
    (cd "$HOME" && find . \( -type f -o -type l \) | LC_ALL=C sort | while read -r f; do
        if [[ -L "$f" ]]; then echo "$f -> $(readlink "$f")"; else echo "$f $(shasum <"$f" | cut -c1-12)"; fi
    done) >"$p.home"
    cat "$FX/claude_calls" >"$p.calls" 2>/dev/null || : >"$p.calls"
}

diffs=0 total=0
: >"$OUT/summary.txt"
for sc in "${SCENES[@]}"; do
    cmds=("${CMDS[@]}")
    [[ "$sc" == prefix_* ]] && cmds=("${PREFIX_CMDS[@]}")
    for c in "${cmds[@]}"; do
        total=$((total + 1))
        id="$sc.$(tr ' =|;' '__+_' <<<"$c" | tr -d -- '-' )"
        run "$FX/cam_old" "$sc" "$c" "$OUT/$id.old"
        run "$NEW" "$sc" "$c" "$OUT/$id.new"
        bad=""
        for k in out err rc home calls; do
            if ! diff -u "$OUT/$id.old.$k" "$OUT/$id.new.$k" >"$OUT/$id.diff.$k"; then bad+=" $k"; else rm -f "$OUT/$id.diff.$k"; fi
        done
        if [[ -n "$bad" ]]; then
            diffs=$((diffs + 1)); echo "DIFF $sc [$c]:$bad" | tee -a "$OUT/summary.txt"
        else
            echo "same $sc [$c] rc=$(tr '\n' ' ' <"$OUT/$id.new.rc" | sed 's/ $//') out=$(wc -l <"$OUT/$id.new.out" | tr -d ' ')行 err=$(wc -l <"$OUT/$id.new.err" | tr -d ' ')行" >>"$OUT/summary.txt"
        fi
    done
done
echo "比べた版: ${REF}（$(git -C "$REPO" rev-parse --short "$REF")）と作業ツリー（$(git -C "$REPO" rev-parse --short HEAD)$(git -C "$REPO" diff --quiet -- cam || echo '＋未コミットの変更')）" | tee -a "$OUT/summary.txt"
echo "組み合わせ ${total} 件のうち、差があったもの ${diffs} 件。証拠: $OUT" | tee -a "$OUT/summary.txt"
[[ $diffs == 0 ]]
