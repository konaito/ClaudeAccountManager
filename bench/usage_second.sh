#!/bin/bash
# cam auto（起動用コマンドを exec する直前まで）と cam usage --json を続けて2回呼んだときの、2回目の時間を
# 2つの版の cam で交互に測る（issue #51）。子のセッションを続けて立てるときの2人目以降にあたる。
# 1回ごとに控え（~/.cam/usage-cache）を消し、1回目（測らない）で控えを書いてから2回目を測る。
# 使用率の API と Keychain は差し替える（CAM_TEST_API、CAM_TEST_KEYCHAIN）ので、本物の Keychain の読み出しと
# ネットワークの待ちは含まない。本物ではこの2つも省けるので、縮む時間はここで測った値より大きいはず（測っていない）。
# 一時 HOME の作り方は bench/fake_home.sh にある。本物には書かない。起動用コマンドは、呼ばれたら終わるだけの偽物に替える。
# 使い方: bench/usage_second.sh [回数=15] [比べる版=origin/main]
#   出力: 1行に「old|new 種類 壁時計のミリ秒 cpu=CPU のミリ秒 api=2回目に API を呼んだ回数 best=選んだコマンド」。
#   最後に版と種類ごとの中央値と範囲、API の回数、失敗の数。失敗（終了コード、出力、best の食い違い）が1つでもあれば終了コード 1。
set -u
N="${1:-15}" REF="${2:-origin/main}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$HOME"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
H="$tmp/home"

git -C "$REPO" show "$REF:cam" >"$tmp/cam_old" || exit 2
chmod +x "$tmp/cam_old"
NEW="$REPO/cam" OLD="$tmp/cam_old"

. "$REPO/bench/fake_home.sh"
make_fake_home "$NEW"

MARK="# cam-bench-fake"
for f in "$H/.cam/bin"/*; do
    [[ "${f##*/}" == cam ]] && continue
    printf '#!/bin/sh\n%s\necho "launched %s"\n' "$MARK" "${f##*/}" >"$f"
done
for f in "$H/.cam/bin"/*; do
    [[ "${f##*/}" == cam ]] && continue
    grep -qx "$MARK" "$f" || { echo "中断: 起動用コマンドが偽物になっていない: $f" >&2; exit 2; }
done
names=$(ls "$H/.cam/bin" | grep -vx cam | wc -l | tr -d ' ')

# Keychain と API の差し替え。トークンは1時間後まで有効、使用率は 5h 10%・7d 20%
mkdir -p "$tmp/kc" "$tmp/api"
exp=$((($(date +%s) + 3600) * 1000))
r5=$(date -u -v+2H +%Y-%m-%dT%H:%M:%S.000000+00:00)
r7=$(date -u -v+3d +%Y-%m-%dT%H:%M:%S.000000+00:00)
for f in "$H/.cam/bin"/*; do
    n=${f##*/}
    [[ "$n" == cam ]] && continue
    printf '{"claudeAiOauth":{"accessToken":"bench","expiresAt":%s}}\n' "$exp" >"$tmp/kc/$n"
    printf '%s\n200' "{\"five_hour\":{\"utilization\":10,\"resets_at\":\"$r5\"},\"seven_day\":{\"utilization\":20,\"resets_at\":\"$r7\"},\"limits\":[]}" >"$tmp/api/$n"
done
export CAM_TEST_KEYCHAIN="$tmp/kc" CAM_TEST_API="$tmp/api" CAM_TEST_PS=/dev/null CAM_TEST_API_LOG="$tmp/apilog"
unset CAM_USAGE_FRESH_SECONDS

mkdir -p "$tmp/fakebin"
printf '#!/bin/sh\necho "cam-bench: claude が呼ばれた" >&2\nexit 1\n' >"$tmp/fakebin/claude"
chmod +x "$tmp/fakebin/claude"
export PATH="$tmp/fakebin:$PATH"
[[ "$(command -v claude)" == "$tmp/fakebin/claude" ]] || { echo "中断: 偽の claude が PATH の先頭にない" >&2; exit 2; }

JQ=$(command -v jq)
. "$REPO/bench/stats.sh"
once() {  # once <cam> <種類>。測らずに1回走らせる（控えを書く）
    case "$2" in
        json) HOME="$H" "$1" usage --json >/dev/null 2>&1 ;;
        auto) HOME="$H" "$1" auto >/dev/null 2>&1 ;;
    esac
}
run() {  # run <cam> <種類>。控えを消して1回目を走らせ、2回目を測る。失敗したときは後ろに ERR を付ける
    local s e err="" out best=- c0
    rm -rf "$H/.cam/usage-cache"
    once "$1" "$2"
    : >"$tmp/apilog"
    # CPU は2回目の前後の差にする（times は1回目の分も足した合計を出すため）
    cpu_mark; c0=$(cpu_ms)
    s=$(now)
    case "$2" in
        json) out=$(HOME="$H" "$1" usage --json 2>"$tmp/err") || err=" ERR"
              best=$("$JQ" -r '.best' <<<"$out" 2>/dev/null)
              [[ "$("$JQ" -r '.accounts | length' <<<"$out" 2>/dev/null)" == "$names" ]] || err=" ERR(出力)" ;;
        auto) out=$(HOME="$H" "$1" auto 2>"$tmp/err") || err=" ERR"
              best=${out#launched }
              [[ "$out" == "launched "* ]] || err=" ERR(出力)" ;;
    esac
    e=$(now)
    [[ -n "$err" ]] && cat "$tmp/err" >&2
    cpu_mark
    echo "$((e - s)) cpu=$(( $(cpu_ms) - c0 )) api=$(wc -l <"$tmp/apilog" | tr -d ' ') best=${best:--}$err"
}
for k in json auto; do run "$OLD" $k >/dev/null; run "$NEW" $k >/dev/null; done
for ((i = 0; i < N; i++)); do
    for k in json auto; do
        if ((i % 2)); then
            echo "new $k $(run "$NEW" $k)"; echo "old $k $(run "$OLD" $k)"
        else
            echo "old $k $(run "$OLD" $k)"; echo "new $k $(run "$NEW" $k)"
        fi
    done
done | tee "$tmp/out"
for k in json auto; do
    for v in old new; do
        echo "$v $k 壁時計: $(awk -v v="$v" -v k="$k" '$1 == v && $2 == k {print $3}' "$tmp/out" | med_range)"
        echo "$v $k CPU: $(awk -v v="$v" -v k="$k" '$1 == v && $2 == k {sub("cpu=", "", $4); print $4}' "$tmp/out" | med_range)"
        echo "$v $k 2回目の API: $(awk -v v="$v" -v k="$k" '$1 == v && $2 == k {print $5}' "$tmp/out" | sort | uniq -c | tr -s ' ' | tr '\n' ' ')"
    done
done
# 負荷で変わらない数として、2回目で jq を起動した回数を数える（時間は測らない）
mkdir -p "$tmp/countbin"
printf '#!/bin/sh\necho x >>"%s/jq.count"\nexec "%s" "$@"\n' "$tmp" "$JQ" >"$tmp/countbin/jq"
chmod +x "$tmp/countbin/jq"
for k in json auto; do
    for v in old new; do
        [[ $v == old ]] && c="$OLD" || c="$NEW"
        rm -rf "$H/.cam/usage-cache"
        once "$c" $k
        : >"$tmp/jq.count"
        case $k in
            json) HOME="$H" PATH="$tmp/countbin:$PATH" "$c" usage --json >/dev/null 2>&1 ;;
            auto) HOME="$H" PATH="$tmp/countbin:$PATH" "$c" auto >/dev/null 2>&1 ;;
        esac
        echo "$v $k: 2回目に jq を $(wc -l <"$tmp/jq.count" | tr -d ' ')回起動"
    done
done
# 選んだコマンドが前の版と違えば失敗に数える
bad=$(awk '{b[$1 " " $2] = b[$1 " " $2] " " $6} END {print (b["old json"] == b["new json"] && b["old auto"] == b["new auto"]) ? 0 : 1}' "$tmp/out")
[[ $bad == 0 ]] || echo "失敗: 選んだコマンドが前の版と違う回がある"
errors=$(grep -c ERR "$tmp/out")
echo "失敗: ${errors}回（コマンドは ${names}個）"
[[ $errors == 0 && $bad == 0 ]]
