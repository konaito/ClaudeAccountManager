#!/bin/bash
# 起動用コマンド（~/.cam/bin/<名前>）が claude を exec するまでの時間と jq の起動回数を、2つの版の cam で交互に測る（issue #101）。
# 起動用コマンドが数秒止まるのは、前段の同期（cam sync <名前> --trust）が全部の .claude.json（本物の写しで約4MB）を書き直す回だった。
# 引き金は2つある。
#   trust: 新しいフォルダで起動したとき（Specter の子は新しい worktree で起動する）。起動したフォルダの信頼を全部に書く
#   share: ほかのセッションの Claude Code が共通の値（githubRepoPaths など）を変えたとき。次の同期がそれを全部に写す
# 書き込みの無い回が遅くならないことも見る（none）。
#   trust: 回ごとに、まだ信頼していない新しいフォルダで走らせる
#   share: 回の前に、1つのプロファイルの githubRepoPaths に新しいリポジトリを足し、信頼済みのフォルダで走らせる
#   none:  何も変えずに、信頼済みのフォルダで走らせる
# 段2（#101）から、起動用コマンドは起動するプロファイルの .claude.json を書いた時点で claude を exec し、残りは cam が裏で書く。
# そのため時間は起動用コマンドを呼んでから偽の claude が呼ばれるまでで測り、裏の cam が終わるのを待ってから、書いた数、
# jq の回数（裏の分を含む）、中身を見る。裏の cam は、コマンドの行に一時 HOME の cam のパスを含むプロセスとして pgrep で待つ。
# 一時 HOME は版ごとに1つずつ、bench/fake_home.sh と bench/setup_token_home.sh で作る。本物には書かない。
# 使い方: [KINDS=trust,share,none] [CAM_NEW=<比べる新しい cam>] [RATIO=0.5] bench/sync_change.sh [回数=7] [比べる版=origin/main] [名前=agent]
#   出力: 1行に「型 old|new claude までのミリ秒 裏まで=裏の cam が終わるまでのミリ秒 jq=jq の起動回数 書いた=書いた .claude.json の数」。
#   最後に型と版ごとの中央値と範囲。
#   次のどれかがあれば終了コード 1。失敗した回、裏の cam が30秒で終わらない回、2つの版で書いたファイルの中身（全部の .claude.json と
#   共通の値の控え）が違う回、new が1ファイルを書くのに jq を2回以上起動した回（jq の回数が「書いた数 + 3」を超えた回）、
#   書き込みのある型で new の claude までの中央値が old の中央値の RATIO 倍を超えたとき
set -u
N="${1:-7}" REF="${2:-origin/main}" NAME="${3:-agent}"
KINDS="${KINDS:-trust,share,none}" RATIO="${RATIO:-0.5}"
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
# 本物の .claude.json は動いているセッションが書き換えるので、2つの一時 HOME を写す間に変わりうる。old の写しにそろえる
for f in $(json_files "$tmp/home_old") .cam/mcp-distributed.json; do
    [[ -f "$tmp/home_old/$f" ]] && cp -p "$tmp/home_old/$f" "$tmp/home_new/$f"
done
# 偽の claude。呼ばれた時刻と、それまでに jq を起動した回数を書いて終わる
cat >"$tmp/fakebin/claude" <<EOF
#!/bin/sh
# cam-bench-fake
echo "\$(perl -MTime::HiRes=time -e 'printf "%.0f", time*1000') \$(wc -l <"$tmp/jq.count" | tr -d ' ')" >>"$tmp/claude.log"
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
JQ=$(command -v jq)
mkdir -p "$tmp/countbin"
printf '#!/bin/sh\necho x >>"%s/jq.count"\nexec "%s" "$@"\n' "$tmp" "$JQ" >"$tmp/countbin/jq"
chmod +x "$tmp/countbin/jq"
. "$REPO/bench/stats.sh"
other=$(cd "$tmp/home_old/.cam/profiles" && for d in */; do d=${d%/}; [[ "$d" != "$NAME" && -f "$d/.claude.json" ]] && { echo "$d"; break; }; done)
[[ -n "$other" ]] || { echo "ERR $NAME のほかに .claude.json のあるプロファイルが無い"; exit 2; }
# 裏の cam（コマンドの行に一時 HOME の cam のパスを含むプロセス）が終わるまで待つ。30秒で終わらなければ 1
wait_bg() {
    local i
    for ((i = 0; i < 600; i++)); do
        pgrep -f "$1/.cam/bin/cam sync" >/dev/null || return 0
        sleep 0.05
    done
    return 1
}
median() { sort -n | awk '{a[NR] = $1} END {print (NR % 2) ? a[(NR + 1) / 2] : (a[NR / 2] + a[NR / 2 + 1]) / 2}'; }
run() {  # run <型> old|new <番号>。trust の番号ごとのフォルダは、2つの版で同じパスにする
    local kind="$1" h c s e t err="" w jqn jqe dir="$tmp/work/0"
    if [[ $2 == old ]]; then h="$tmp/home_old" c="$OLD"; else h="$tmp/home_new" c="$NEW"; fi
    case $kind in
        trust) dir="$tmp/work/$3" ;;
        share)
            "$JQ" --arg r "bench/repo-$3" --arg p "$tmp/work/0/repo-$3" '.githubRepoPaths = ((.githubRepoPaths // {}) + {($r): [$p]})' \
                "$h/.cam/profiles/$other/.claude.json" >"$tmp/edit" && mv "$tmp/edit" "$h/.cam/profiles/$other/.claude.json" ;;
    esac
    mkdir -p "$dir"
    : >"$tmp/jq.count"; : >"$tmp/claude.log"
    touch "$tmp/mark"; sleep 1
    s=$(now)
    (cd "$dir" && HOME="$h" PATH="$tmp/countbin:$PATH" "$h/.cam/bin/$NAME" >/dev/null 2>"$tmp/err") || err=" ERR"
    wait_bg "$h" || err="$err ERR(裏の cam が30秒で終わらない)"
    t=$(now)
    read -r e jqe <"$tmp/claude.log" || { e=$s; err="$err ERR(claude が呼ばれない)"; }
    [[ $(wc -l <"$tmp/claude.log") -le 1 ]] || err="$err ERR(claude が2回以上呼ばれた)"
    w=$(find "$h/.claude.json" "$h/.cam/profiles" -name '.claude.json' -newer "$tmp/mark" | wc -l | tr -d ' ')
    jqn=$(wc -l <"$tmp/jq.count" | tr -d ' ')
    [[ -s "$tmp/err" ]] && { err="$err ERR(標準エラー)"; cat "$tmp/err" >&2; }
    [[ $2 == new && $jqn -gt $((w + 3)) ]] && err="$err SLOW(jq ${jqn}回 > 書いた ${w} + 3)"
    echo "$((e - s)) 裏まで=$((t - s)) jq=${jqn}（claude まで ${jqe}） 書いた=$w$err"
}
same_files() {  # 2つの版が書いたファイルの中身が同じか（一時 HOME のパスだけが違うので、それをそろえて比べる）
    local f bad=0
    [[ "$(json_files "$tmp/home_old")" == "$(json_files "$tmp/home_new")" ]] || { echo "ERR ファイルの並びが違う"; bad=1; }
    for f in $(json_files "$tmp/home_old"); do
        cmp -s <(sed "s#$tmp/home_old#H#g" "$tmp/home_old/$f") <(sed "s#$tmp/home_new#H#g" "$tmp/home_new/$f") \
            || { echo "ERR 中身が違う: $f"; bad=1; }
    done
    return $bad
}
same_files >/dev/null || { echo "ERR 測る前から2つの一時 HOME の中身が違う"; same_files; exit 2; }
# 空走り（1回目は共通の値の控えなどを書く）
run none old 0 >/dev/null; run none new 0 >/dev/null
k=0
for kind in ${KINDS//,/ }; do
    for ((i = 1; i <= N; i++)); do
        k=$((k + 1))
        if ((k % 2)); then order="old new"; else order="new old"; fi
        for v in $order; do echo "$kind $v $(run "$kind" "$v" "$k")"; done
        same_files | sed "s/^/$kind /"
    done
done | tee "$tmp/out"
for kind in ${KINDS//,/ }; do
    for v in old new; do
        echo "$kind $v 裏まで: $(awk -v k="$kind" -v v="$v" '$1 == k && $2 == v && $3 ~ /^[0-9]+$/ {sub("裏まで=", "", $4); print $4}' "$tmp/out" | med_range)"
        echo "$kind $v claude まで: $(awk -v k="$kind" -v v="$v" '$1 == k && $2 == v && $3 ~ /^[0-9]+$/ {print $3}' "$tmp/out" | med_range)"
    done
    [[ $kind == none ]] && continue
    mo=$(awk -v k="$kind" '$1 == k && $2 == "old" && $3 ~ /^[0-9]+$/ {print $3}' "$tmp/out" | median)
    mn=$(awk -v k="$kind" '$1 == k && $2 == "new" && $3 ~ /^[0-9]+$/ {print $3}' "$tmp/out" | median)
    awk -v o="$mo" -v n="$mn" -v r="$RATIO" 'BEGIN {exit !(n > o * r)}' \
        && echo "$kind SLOW new の claude までの中央値 ${mn}ms が old の中央値 ${mo}ms の ${RATIO} 倍を超えた" | tee -a "$tmp/out"
done
uptime
bad=$(grep -c 'ERR\|SLOW' "$tmp/out")
echo "失敗と遅い回: ${bad}回"
[[ $bad == 0 ]]
