#!/bin/bash
# 起動用コマンドの前段（cam trust と cam sync <名前>）の時間を、2つの版の cam で交互に測る（issue #26）。
# 一時 HOME の作り方は bench/fake_home.sh にある。本物には書かない。
# 使い方: bench/launch_prefix.sh [回数=15] [比べる版=origin/main] [名前=ceo]
#   出力: 1行に「old|new ミリ秒」。最後に版ごとの中央値と範囲と失敗の数。失敗が1つでもあれば終了コード 1。
#   時刻は perl で取るので、1回あたり約10msの起動分を両方に含む。
set -u
N="${1:-15}" REF="${2:-origin/main}" NAME="${3:-ceo}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$HOME"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
H="$tmp/home"
[[ -d "$SRC/.cam/profiles/$NAME" ]] || { echo "中断: プロファイルがありません: $NAME" >&2; exit 2; }

git -C "$REPO" show "$REF:cam" >"$tmp/cam_old" || exit 2
chmod +x "$tmp/cam_old"
NEW="$REPO/cam" OLD="$tmp/cam_old"

# 本物と同じ形の一時 HOME を作る
. "$REPO/bench/fake_home.sh"
make_fake_home "$NEW"

now() { perl -MTime::HiRes=time -e 'printf "%.0f\n", time*1000'; }
run() {  # 失敗したときは時間の後ろに ERR を付ける
    local s e err=""
    s=$(now)
    HOME="$H" "$1" trust >/dev/null 2>"$tmp/err.trust" || err=" ERR(trust)"
    HOME="$H" "$1" sync "$NAME" >/dev/null 2>"$tmp/err.sync" || err="$err ERR(sync)"
    e=$(now)
    [[ -n "$err" ]] && cat "$tmp/err.trust" "$tmp/err.sync" >&2
    echo "$((e - s))$err"
}
# 1回ずつ空走りして、trust と sync が書くものを書き終えた状態にする
run "$OLD" >/dev/null; run "$NEW" >/dev/null
for ((i = 0; i < N; i++)); do
    if ((i % 2)); then
        echo "new $(run "$NEW")"; echo "old $(run "$OLD")"
    else
        echo "old $(run "$OLD")"; echo "new $(run "$NEW")"
    fi
done | tee "$tmp/out"
for v in old new; do
    awk -v v="$v" '$1 == v {print $2}' "$tmp/out" | sort -n | awk -v v="$v" '
        {a[NR] = $1}
        END {m = NR % 2 ? a[(NR + 1) / 2] : (a[NR / 2] + a[NR / 2 + 1]) / 2
             printf "%s: %d回 中央値 %s ms（%s〜%s ms）\n", v, NR, m, a[1], a[NR]}'
done
errors=$(grep -c ERR "$tmp/out")
echo "失敗: ${errors}回"
[[ $errors == 0 ]]
