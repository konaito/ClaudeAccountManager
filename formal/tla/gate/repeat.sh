#!/bin/bash
# formal/repro の再現を N 回流し、終了コードの内訳と、待ちが打ち切られた回の数を出す（issue #77）。
# 使い方: formal/tla/gate/repeat.sh <回数> <証拠のディレクトリ> <スクリプト名...>
#   GATE_CAM を渡すと、その cam で流す（直す前の cam で再現することを見るとき）。
#   回ごとの出力は <証拠のディレクトリ>/<スクリプト名>/<回>.out、まとめは <証拠のディレクトリ>/summary.txt に残す。
# 待ちが打ち切られた回（出力に timeout の行がある回）は、終了コードによらず「打ち切り」に数える。
# 終了コード: 0 = 全部の回が同じ終了コードで、打ち切りが無かった、1 = そうでない
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REPRO="$(cd "$HERE/../../repro" && pwd)"
n="$1" out="$2"; shift 2
mkdir -p "$out"
# 再現が save_evidence で写す先。渡さなければ証拠のディレクトリの evidence/（最後の回の分が残る）
export GATE_ART="${GATE_ART:-$out/evidence}"
bad=0
for s in "$@"; do
    s=${s%.sh}
    mkdir -p "$out/$s"
    c0=0 c1=0 c2=0 cx=0 to=0
    for ((i = 1; i <= n; i++)); do
        bash "$REPRO/$s.sh" >"$out/$s/$i.out" 2>&1
        rc=$?
        grep -q ' timeout ' "$out/$s/$i.out" && to=$((to + 1))
        case $rc in 0) c0=$((c0 + 1)) ;; 1) c1=$((c1 + 1)) ;; 2) c2=$((c2 + 1)) ;; *) cx=$((cx + 1)) ;; esac
    done
    line="${s}（cam: ${GATE_CAM:-作業ツリー}）: ${n}回のうち 終了コード0=${c0} 1=${c1} 2=${c2} ほか=${cx}、打ち切り=${to}"
    echo "$line" | tee -a "$out/summary.txt"
    [[ $to == 0 && ( $c0 == "$n" || $c1 == "$n" ) ]] || bad=1
done
exit $bad
