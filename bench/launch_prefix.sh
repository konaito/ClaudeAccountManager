#!/bin/bash
# 起動用コマンドの前段（cam trust と cam sync <名前>）の時間を、2つの版の cam で交互に測る（issue #26）。
# 前段は版ごとに、その版の起動用コマンドと同じ呼び方にする。起動用コマンドが cam sync <名前> --trust を呼ぶ版（issue #84）は
# 1回、そうでない版は cam trust と cam sync <名前> の2回。
# 一時 HOME の作り方は bench/fake_home.sh にある。本物には書かない。
# 使い方: bench/launch_prefix.sh [回数=15] [比べる版=origin/main] [名前=ceo]
#   出力: 1行に「old|new 壁時計のミリ秒 cpu=CPU のミリ秒」。最後に版ごとの中央値と範囲、jq を起動した回数、失敗の数。失敗が1つでもあれば終了コード 1。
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

. "$REPO/bench/stats.sh"
# 版の起動用コマンドの前段が1回の呼び出しか（cam の中の起動用コマンドの文面で見分ける）
one_call() { grep -q 'sync \\"$name\\" --trust || true' "$1"; }
ONE_OLD=0 ONE_NEW=0
one_call "$OLD" && ONE_OLD=1
one_call "$NEW" && ONE_NEW=1
echo "前段の呼び方: old $([[ $ONE_OLD == 1 ]] && echo 'sync --trust の1回' || echo 'trust と sync の2回')、new $([[ $ONE_NEW == 1 ]] && echo 'sync --trust の1回' || echo 'trust と sync の2回')"
run() {  # 失敗したときは時間の後ろに ERR を付ける
    local s e err="" one=$ONE_OLD
    [[ "$1" == "$NEW" ]] && one=$ONE_NEW
    : >"$tmp/err.trust"
    s=$(now)
    if [[ $one == 1 ]]; then
        HOME="$H" "$1" sync "$NAME" --trust >/dev/null 2>"$tmp/err.sync" || err=" ERR(sync)"
    else
        HOME="$H" "$1" trust >/dev/null 2>"$tmp/err.trust" || err=" ERR(trust)"
        HOME="$H" "$1" sync "$NAME" >/dev/null 2>"$tmp/err.sync" || err="$err ERR(sync)"
    fi
    e=$(now)
    [[ -n "$err" ]] && cat "$tmp/err.trust" "$tmp/err.sync" >&2
    cpu_mark
    echo "$((e - s)) cpu=$(cpu_ms)$err"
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
    echo "$v 壁時計: $(awk -v v="$v" '$1 == v {print $2}' "$tmp/out" | med_range)"
    echo "$v CPU: $(awk -v v="$v" '$1 == v {sub("cpu=", "", $3); print $3}' "$tmp/out" | med_range)"
done
# 負荷で変わらない数として、1回ぶんで jq を起動した回数を数える（時間は測らない）
JQ=$(command -v jq)
mkdir -p "$tmp/countbin"
printf '#!/bin/sh\necho x >>"%s/jq.count"\nexec "%s" "$@"\n' "$tmp" "$JQ" >"$tmp/countbin/jq"
chmod +x "$tmp/countbin/jq"
for v in old new; do
    [[ $v == old ]] && c="$OLD" || c="$NEW"
    : >"$tmp/jq.count"
    PATH="$tmp/countbin:$PATH" run "$c" >/dev/null
    echo "$v: jq を $(wc -l <"$tmp/jq.count" | tr -d ' ')回起動"
done
errors=$(grep -c ERR "$tmp/out")
echo "失敗: ${errors}回"
[[ $errors == 0 ]]
