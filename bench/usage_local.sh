#!/bin/bash
# cam usage、cam usage --json（CamBar が5分ごとに呼ぶ）、cam auto（起動用コマンドを exec する直前まで）の
# 手元の処理の時間を、2つの版の cam で交互に測る（issue #47）。
# 使用率の API と Keychain は差し替える（CAM_TEST_API、CAM_TEST_KEYCHAIN）ので、ネットワークの待ちは含まない。
# 一時 HOME の作り方は bench/fake_home.sh にある。本物には書かない。起動用コマンドは、呼ばれたら終わるだけの偽物に替える。
# 使い方: bench/usage_local.sh [回数=15] [比べる版=origin/main]
#   出力: 1行に「old|new 種類 壁時計のミリ秒 cpu=CPU のミリ秒」。最後に版と種類ごとの中央値と範囲、jq を起動した回数、失敗の数。
#   失敗が1つでもあれば終了コード 1。時刻は perl で取るので、1回あたり約10msの起動分を両方に含む。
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

# 起動用コマンドを、呼ばれたら終わるだけの偽物に替える。走らせる前に全部が偽物か確かめる
MARK="# cam-bench-fake"
for f in "$H/.cam/bin"/*; do
    [[ "${f##*/}" == cam ]] && continue
    printf '#!/bin/sh\n%s\nexit 0\n' "$MARK" >"$f"
done
for f in "$H/.cam/bin"/*; do
    [[ "${f##*/}" == cam ]] && continue
    grep -qx "$MARK" "$f" || { echo "中断: 起動用コマンドが偽物になっていない: $f" >&2; exit 2; }
done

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
export CAM_TEST_KEYCHAIN="$tmp/kc" CAM_TEST_API="$tmp/api" CAM_TEST_PS=/dev/null
# 続けて呼ぶと、60秒以内の控えを API の代わりに返す（issue #51）。ここでは毎回 Keychain と API を読む経路を測るので切る。
# 前の版はこの変数を読まないので、比べる条件は変わらない。2回目の時間は bench/usage_second.sh で測る
export CAM_USAGE_FRESH_SECONDS=0

# 本物の claude を呼ばないよう、PATH の先頭に偽物を置く（使用率は取れるので、cam refresh には進まないはず）
mkdir -p "$tmp/fakebin"
printf '#!/bin/sh\necho "cam-bench: claude が呼ばれた" >&2\nexit 1\n' >"$tmp/fakebin/claude"
chmod +x "$tmp/fakebin/claude"
export PATH="$tmp/fakebin:$PATH"
[[ "$(command -v claude)" == "$tmp/fakebin/claude" ]] || { echo "中断: 偽の claude が PATH の先頭にない" >&2; exit 2; }

JQ=$(command -v jq)
. "$REPO/bench/stats.sh"
run() {  # run <cam> <種類>。失敗したときは時間の後ろに ERR を付ける
    local s e err="" out
    s=$(now)
    case "$2" in
        usage) out=$(HOME="$H" "$1" usage 2>"$tmp/err") || err=" ERR"
               [[ "$out" == *"cam auto: "* ]] || err=" ERR(出力)" ;;
        json) out=$(HOME="$H" "$1" usage --json 2>"$tmp/err") || err=" ERR"
              [[ "$("$JQ" -r '.accounts | length' <<<"$out" 2>/dev/null)" -gt 0 ]] || err=" ERR(出力)" ;;
        auto) HOME="$H" "$1" auto >/dev/null 2>"$tmp/err" || err=" ERR" ;;
    esac
    e=$(now)
    [[ -n "$err" ]] && cat "$tmp/err" >&2
    cpu_mark
    echo "$((e - s)) cpu=$(cpu_ms)$err"
}
for k in usage json auto; do run "$OLD" $k >/dev/null; run "$NEW" $k >/dev/null; done
for ((i = 0; i < N; i++)); do
    for k in usage json auto; do
        if ((i % 2)); then
            echo "new $k $(run "$NEW" $k)"; echo "old $k $(run "$OLD" $k)"
        else
            echo "old $k $(run "$OLD" $k)"; echo "new $k $(run "$NEW" $k)"
        fi
    done
done | tee "$tmp/out"
for k in usage json auto; do
    for v in old new; do
        echo "$v $k 壁時計: $(awk -v v="$v" -v k="$k" '$1 == v && $2 == k {print $3}' "$tmp/out" | med_range)"
        echo "$v $k CPU: $(awk -v v="$v" -v k="$k" '$1 == v && $2 == k {sub("cpu=", "", $4); print $4}' "$tmp/out" | med_range)"
    done
done

# 負荷で変わらない数として、1回ぶんで jq を起動した回数を数える（時間は測らない）
mkdir -p "$tmp/countbin"
printf '#!/bin/sh\necho x >>"%s/jq.count"\nexec "%s" "$@"\n' "$tmp" "$JQ" >"$tmp/countbin/jq"
chmod +x "$tmp/countbin/jq"
for k in usage json auto; do
    for v in old new; do
        [[ $v == old ]] && c="$OLD" || c="$NEW"
        : >"$tmp/jq.count"
        PATH="$tmp/countbin:$PATH" run "$c" $k >/dev/null
        echo "$v $k: jq を $(wc -l <"$tmp/jq.count" | tr -d ' ')回起動"
    done
done
errors=$(grep -c ERR "$tmp/out")
echo "失敗: ${errors}回"
[[ $errors == 0 ]]
