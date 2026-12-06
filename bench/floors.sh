#!/bin/bash
# cam auto・cam usage の時間のうち、cam を速くしても縮まない部分（下限）を測る（issue #47）。
# usage_local.sh と同じ一時 HOME（本物の .claude.json と settings の写し）と、同じ Keychain と API の差し替えで、
# 次を交互に N 回ずつ測る。どれも作業ツリーの cam だけを測る。
#   bash        bash を起動して終わるだけ
#   jq          jq を起動して終わるだけ
#   read_json   使用率を見る全コマンドの .claude.json を jq で1回読む（cam が少なくとも1回は読むもの）
#   collect     collect_usage だけ（Keychain の代わりのファイルと API の代わりのファイルを全コマンド並べて読む）
#   usage_rows  cam usage に collect_usage の結果を渡して走らせる（CAM_TEST_USAGE。collect_usage を除いた残り）
#   usage       cam usage 全体
# 本物の API と Keychain は呼ばないので、collect の値は本物より小さい（本物は security と curl を全コマンドぶん並べて呼ぶ）。
# 使い方: bench/floors.sh [回数=15]
set -u
N="${1:-15}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$HOME"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
H="$tmp/home"
NEW="$REPO/cam"
. "$REPO/bench/fake_home.sh"
make_fake_home "$NEW"

MARK="# cam-bench-fake"
for f in "$H/.cam/bin"/*; do
    [[ "${f##*/}" == cam ]] && continue
    printf '#!/bin/sh\n%s\nexit 0\n' "$MARK" >"$f"
done
for f in "$H/.cam/bin"/*; do
    [[ "${f##*/}" == cam ]] && continue
    grep -qx "$MARK" "$f" || { echo "中断: 起動用コマンドが偽物になっていない: $f" >&2; exit 2; }
done
mkdir -p "$tmp/kc" "$tmp/api"
exp=$((($(date +%s) + 3600) * 1000))
r5=$(date -u -v+2H +%Y-%m-%dT%H:%M:%S.000000+00:00)
r7=$(date -u -v+3d +%Y-%m-%dT%H:%M:%S.000000+00:00)
names=()
for f in "$H/.cam/bin"/*; do
    n=${f##*/}
    [[ "$n" == cam ]] && continue
    names+=("$n")
    printf '{"claudeAiOauth":{"accessToken":"bench","expiresAt":%s}}\n' "$exp" >"$tmp/kc/$n"
    printf '%s\n200' "{\"five_hour\":{\"utilization\":10,\"resets_at\":\"$r5\"},\"seven_day\":{\"utilization\":20,\"resets_at\":\"$r7\"},\"limits\":[]}" >"$tmp/api/$n"
done
export CAM_TEST_KEYCHAIN="$tmp/kc" CAM_TEST_API="$tmp/api" CAM_TEST_PS=/dev/null
# 続けて呼ぶと、60秒以内の控えを API の代わりに返す（issue #51）。ここでは毎回 Keychain と API を読む経路を測るので切る。
# 前の版はこの変数を読まないので、比べる条件は変わらない。2回目の時間は bench/usage_second.sh で測る
export CAM_USAGE_FRESH_SECONDS=0
mkdir -p "$tmp/fakebin"
printf '#!/bin/sh\necho "cam-bench: claude が呼ばれた" >&2\nexit 1\n' >"$tmp/fakebin/claude"
chmod +x "$tmp/fakebin/claude"
export PATH="$tmp/fakebin:$PATH"
[[ "$(command -v claude)" == "$tmp/fakebin/claude" ]] || { echo "中断: 偽の claude が PATH の先頭にない" >&2; exit 2; }

# 使用率を見る全コマンドの .claude.json（--default のコマンドは ~/.claude.json）
jsons=()
for n in "${names[@]}"; do
    if [[ -d "$H/.cam/profiles/$n" ]]; then f="$H/.cam/profiles/$n/.claude.json"; else f="$H/.claude.json"; fi
    [[ -f "$f" ]] && jsons+=("$f")
done
echo "コマンド ${#names[@]} 個、.claude.json $(cat "${jsons[@]}" | wc -c | awk '{printf "%.1f", $1 / 1048576}')MB（${#jsons[@]} ファイル）"

# collect_usage だけを走らせる。cam の関数を読み込み、コマンドを振り分ける case の手前で止めた写しを作る
main_line=$(grep -n '^case "\${1:-}" in' "$NEW" | tail -n 1 | cut -d: -f1)
[[ -n "$main_line" ]] || { echo "中断: cam の最後の case \"\${1:-}\" in が見つからない" >&2; exit 2; }
head -n $((main_line - 1)) "$NEW" >"$tmp/cam_lib"
printf '#!/bin/bash\n. %q\ncollect_usage\n' "$tmp/cam_lib" >"$tmp/collect"
chmod +x "$tmp/collect"
HOME="$H" "$tmp/collect" >"$tmp/rows" || { echo "中断: collect_usage が失敗した" >&2; exit 2; }
[[ $(wc -l <"$tmp/rows") -eq ${#names[@]} ]] || { echo "中断: collect_usage の行の数が違う" >&2; cat "$tmp/rows" >&2; exit 2; }

. "$REPO/bench/stats.sh"
run() {
    local s e err=""
    s=$(now)
    case "$1" in
        bash) /bin/bash -c : || err=" ERR" ;;
        jq) jq -n 1 >/dev/null || err=" ERR" ;;
        read_json) jq -n -r '[inputs | .oauthAccount.emailAddress] | length' "${jsons[@]}" >/dev/null || err=" ERR" ;;
        collect) [[ $(HOME="$H" "$tmp/collect" | wc -l) -eq ${#names[@]} ]] || err=" ERR" ;;
        usage_rows) HOME="$H" CAM_TEST_USAGE="$tmp/rows" "$NEW" usage | grep -q '^cam auto: ' || err=" ERR" ;;
        usage) HOME="$H" "$NEW" usage | grep -q '^cam auto: ' || err=" ERR" ;;
    esac
    e=$(now)
    cpu_mark
    echo "$((e - s)) cpu=$(cpu_ms)$err"
}
KINDS=(bash jq read_json collect usage_rows usage)
for k in "${KINDS[@]}"; do run $k >/dev/null; done
for ((i = 0; i < N; i++)); do
    for k in "${KINDS[@]}"; do echo "$k $(run $k)"; done
done | tee "$tmp/out"
for k in "${KINDS[@]}"; do
    echo "$k 壁時計: $(awk -v k="$k" '$1 == k {print $2}' "$tmp/out" | med_range)"
    echo "$k CPU: $(awk -v k="$k" '$1 == k {sub("cpu=", "", $3); print $3}' "$tmp/out" | med_range)"
done
# 負荷で変わらない数として、1回ぶんで jq を起動した回数を数える（時間は測らない）
JQ=$(command -v jq)
mkdir -p "$tmp/countbin"
printf '#!/bin/sh\necho x >>"%s/jq.count"\nexec "%s" "$@"\n' "$tmp" "$JQ" >"$tmp/countbin/jq"
chmod +x "$tmp/countbin/jq"
for k in read_json collect usage_rows usage; do
    : >"$tmp/jq.count"
    PATH="$tmp/countbin:$PATH" run $k >/dev/null
    echo "$k: jq を $(wc -l <"$tmp/jq.count" | tr -d ' ')回起動"
done
errors=$(grep -c ERR "$tmp/out")
echo "失敗: ${errors}回"
[[ $errors == 0 ]]
