#!/bin/bash
# 起動用コマンドを続けて起動したとき（Specter の spawn_child が子を続けて立てる形）の、それぞれが claude を exec するまでの時間を、
# 2つの版の cam で交互に測る（issue #101 段2）。起動ごとに、まだ信頼していない新しいフォルダで起動する（Specter の子は新しい
# worktree で起動するので、毎回全部の .claude.json に信頼を書く）。
#   spaced: 1秒おきに SPACED 回（既定 5）起動する。前の起動の終わりは待たない
#   conc:   4つを同時に起動する
# 段2の起動用コマンドは裏の cam がロックを持ったまま残りを書くので、次の起動はそのロックを待ちうる。2回目以降の待ちが
# 前の版より長くならないかを見る。
# 一時 HOME は版ごとに1つずつ、bench/fake_home.sh と bench/setup_token_home.sh で作る。本物には書かない。
# 使い方: [SPACED=5] [COUNT_LOCKLESS=1] bench/launch_burst.sh [回数=5] [比べる版=origin/main] [名前=agent] [種類=spaced,conc]
#   COUNT_LOCKLESS=1 では、ロックを約5秒待っても取れずにロック無しで進んだ cam の数を回ごとに数える（行の後ろの lockless=）。
#   PATH の先頭に置いた mkdir の包みが、cam ごとの ~/.cam/.sync.lock の mkdir の結果を残し、一度も通らなかった cam を数える。
#   包みの起動の分だけ時間が延びるので、時間を比べる回とは分けて走らせる。
#   出力: 1行に「種類 old|new 1つ目 2つ目 ...」（起動を始めてから claude が呼ばれるまでのミリ秒）。spaced は起動を始めた順、
#   conc は同時に始めた4つがロックを取る順が回ごとに変わるので、短い順に並べる。
#   最後に種類・版・何番目ごとの中央値と範囲。回ごとに、裏の cam が終わった後の全部の .claude.json と共通の値の控えを、
#   2つの版で比べる（続けて起動すると projects の鍵の並びが起動の順で変わるので、jq -S で並べ替えて比べる）。
#   次のどれかがあれば終了コード 1。失敗した回、claude の呼ばれた回数が違う回、裏の cam が60秒で終わらない回、
#   2つの版で中身が違う回、2つ目以降のどれかで new の中央値が old の中央値を超えたとき
set -u
N="${1:-5}" REF="${2:-origin/main}" NAME="${3:-agent}" KINDS="${4:-spaced,conc}"
SPACED="${SPACED:-5}" COUNT_LOCKLESS="${COUNT_LOCKLESS:-0}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$HOME"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
git -C "$REPO" show "$REF:cam" >"$tmp/cam_old" || exit 2
chmod +x "$tmp/cam_old"
NEW="${CAM_NEW:-$REPO/cam}" OLD="$tmp/cam_old"
. "$REPO/bench/fake_home.sh"
. "$REPO/bench/setup_token_home.sh"
H="$tmp/home_old"; make_fake_home "$OLD"; add_setup_token_shape
H="$tmp/home_new"; make_fake_home "$NEW"; add_setup_token_shape
json_files() { (cd "$1" && ls .claude.json .cam/profiles/*/.claude.json .cam/shared-config.json 2>/dev/null); }
for f in $(json_files "$tmp/home_old") .cam/mcp-distributed.json; do
    [[ -f "$tmp/home_old/$f" ]] && cp -p "$tmp/home_old/$f" "$tmp/home_new/$f"
done
cat >"$tmp/fakebin/claude" <<EOF
#!/bin/sh
# cam-bench-fake
echo "\${LAUNCH_ID:-?} \$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000')" >>"$tmp/claude.log"
EOF
chmod +x "$tmp/fakebin/claude"
export PATH="$tmp/fakebin:$PATH"
for c in claude security; do
    [[ "$(command -v $c)" == "$tmp/fakebin/$c" ]] || { echo "中断: 偽の $c が PATH の先頭にない" >&2; exit 2; }
done
for v in old new; do
    grep -q "$tmp/home_$v/.cam/bin/cam\" sync" "$tmp/home_$v/.cam/bin/$NAME" 2>/dev/null \
        || { echo "中断: $v の起動用コマンド $NAME が一時 HOME の cam を呼んでいない" >&2; exit 2; }
done
LPATH="$PATH"
if [[ $COUNT_LOCKLESS == 1 ]]; then
    mkdir -p "$tmp/lockbin"
    cat >"$tmp/lockbin/mkdir" <<EOF
#!/bin/sh
/bin/mkdir "\$@"; rc=\$?
case "\$*" in *"/.cam/.sync.lock") echo "\$PPID \$rc" >>"$tmp/lockmk.log" ;; esac
exit \$rc
EOF
    chmod +x "$tmp/lockbin/mkdir"
    LPATH="$tmp/lockbin:$PATH"
fi
. "$REPO/bench/stats.sh"
median() { sort -n | awk '{a[NR] = $1} END {print (NR % 2) ? a[(NR + 1) / 2] : (a[NR / 2] + a[NR / 2 + 1]) / 2}'; }
wait_bg() {  # wait_bg <HOME>。裏の cam（コマンドの行に一時 HOME の cam のパスを含むプロセス）が終わるまで。60秒で 1
    local i
    for ((i = 0; i < 1200; i++)); do
        pgrep -f "$1/.cam/bin/cam sync" >/dev/null || return 0
        sleep 0.05
    done
    return 1
}
same_files() {  # 2つの版が書いたファイルの中身が同じか。一時 HOME のパスをそろえ、鍵を並べ替えて比べる
    local f bad=0
    [[ "$(json_files "$tmp/home_old")" == "$(json_files "$tmp/home_new")" ]] || { echo "ERR ファイルの並びが違う"; bad=1; }
    for f in $(json_files "$tmp/home_old"); do
        cmp -s <(sed "s#$tmp/home_old#H#g" "$tmp/home_old/$f" | jq -S .) <(sed "s#$tmp/home_new#H#g" "$tmp/home_new/$f" | jq -S .) \
            || { echo "ERR 中身が違う: $f"; bad=1; }
    done
    return $bad
}
# launch_one <HOME> <フォルダ> <番号>。起動を始めた時刻を start.<番号> に書く
launch_one() {
    mkdir -p "$2"
    now >"$tmp/start.$3"
    (cd "$2" && HOME="$1" LAUNCH_ID="$3" PATH="$LPATH" "$1/.cam/bin/$NAME" >/dev/null 2>"$tmp/err.$3") || echo "ERR(終了コード)" >>"$tmp/err.$3"
}
# burst <種類> old|new <回>
burst() {
    local kind="$1" h="$tmp/home_$2" k="$3" n i line="" err="" c
    : >"$tmp/claude.log" >"$tmp/lockmk.log"; rm -f "$tmp"/start.* "$tmp"/err.*
    if [[ $kind == spaced ]]; then n=$SPACED; else n=4; fi
    local -a pids=()
    for ((i = 1; i <= n; i++)); do
        launch_one "$h" "$tmp/work/$kind-$k-$i" "$i" & pids+=($!)
        [[ $kind == spaced && $i -lt $n ]] && sleep 1
    done
    for i in "${pids[@]}"; do wait "$i"; done
    wait_bg "$h" || err="$err ERR(裏の cam が60秒で終わらない)"
    for ((i = 1; i <= n; i++)); do
        c=$(awk -v i="$i" '$1 == i {print $2}' "$tmp/claude.log")
        if [[ -z "$c" ]]; then line="$line -"; err="$err ERR(${i}つ目の claude が呼ばれない)"; else line="$line $((c - $(cat "$tmp/start.$i")))"; fi
        if [[ -s "$tmp/err.$i" ]]; then err="$err ERR(${i}つ目の標準エラー: $(head -c 200 "$tmp/err.$i" | tr '\n' ' '))"; fi
    done
    [[ $(wc -l <"$tmp/claude.log" | tr -d ' ') == "$n" ]] || err="$err ERR(claude が $(wc -l <"$tmp/claude.log" | tr -d ' ')回呼ばれた)"
    [[ $kind == conc && -z "$err" ]] && line=" $(tr ' ' '\n' <<<"${line# }" | sort -n | paste -sd' ' -)"
    if [[ $COUNT_LOCKLESS == 1 ]]; then
        line="$line lockless=$(awk '{if ($2 == 0) ok[$1] = 1; seen[$1] = 1} END {n = 0; for (p in seen) if (!(p in ok)) n++; print n}' "$tmp/lockmk.log")"
    fi
    echo "$kind $2$line$err"
}
# 空走り。起動用コマンドを今の形に作り直し、共通の値の控えなどを書き終える
for v in old new; do
    mkdir -p "$tmp/work/warm"
    (cd "$tmp/work/warm" && HOME="$tmp/home_$v" LAUNCH_ID=w "$tmp/home_$v/.cam/bin/$NAME" >/dev/null 2>&1)
    (cd "$tmp/work/warm" && HOME="$tmp/home_$v" LAUNCH_ID=w "$tmp/home_$v/.cam/bin/$NAME" >/dev/null 2>&1)
    wait_bg "$tmp/home_$v" || { echo "中断: 空走りの裏の cam が終わらない" >&2; exit 2; }
done
same_files >/dev/null || { echo "ERR 測る前から2つの一時 HOME の中身が違う"; same_files; exit 2; }
for ((r = 1; r <= N; r++)); do
    for kind in ${KINDS//,/ }; do
        if ((r % 2)); then order="old new"; else order="new old"; fi
        for v in $order; do burst "$kind" "$v" "$r"; done
        same_files | sed "s/^/$kind /"
        echo "$kind 負荷平均 $(uptime | sed 's/.*load averages*: //')"
    done
done | tee "$tmp/out"
for kind in ${KINDS//,/ }; do
    if [[ $kind == spaced ]]; then n=$SPACED; else n=4; fi
    if [[ $COUNT_LOCKLESS == 1 ]]; then
        for v in old new; do
            echo "$kind $v ロック無しで進んだ cam: $(awk -v k="$kind" -v v="$v" '$1 == k && $2 == v {for (i = 3; i <= NF; i++) if ($i ~ /^lockless=/) {sub("lockless=", "", $i); t += $i}} END {print t + 0}' "$tmp/out")回"
        done
    fi
    for ((i = 1; i <= n; i++)); do
        for v in old new; do
            echo "$kind $v ${i}つ目: $(awk -v k="$kind" -v v="$v" -v c=$((i + 2)) '$1 == k && $2 == v && $c ~ /^[0-9]+$/ {print $c}' "$tmp/out" | med_range)"
        done
        [[ $i == 1 ]] && continue
        mo=$(awk -v k="$kind" -v c=$((i + 2)) '$1 == k && $2 == "old" && $c ~ /^[0-9]+$/ {print $c}' "$tmp/out" | median)
        mn=$(awk -v k="$kind" -v c=$((i + 2)) '$1 == k && $2 == "new" && $c ~ /^[0-9]+$/ {print $c}' "$tmp/out" | median)
        if awk -v o="$mo" -v n="$mn" 'BEGIN {exit !(n > o)}'; then
            echo "$kind SLOWER ${i}つ目の new の中央値 ${mn}ms が old の中央値 ${mo}ms を超えた"
        fi
    done
done | tee "$tmp/sum"
uptime
bad=$(cat "$tmp/out" "$tmp/sum" | grep -c 'ERR\|SLOWER')
echo "失敗と遅い回: ${bad}回"
[[ $bad == 0 ]]
