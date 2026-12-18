#!/bin/bash
# 新しいセッションの cam auto が claude を呼ぶまでの時間を、2つの版の cam で交互に測る（issue #101）。
# cam auto が使用率を集めてコマンドを選び、本物と同じ形の起動用コマンドを exec し、起動用コマンドが cam sync <名前> --trust と
# setup-token の読み出しを済ませて claude を呼ぶまでを、通しで測る。claude は呼ばれた時刻を書いて終わるだけの偽物にする。
# 一時 HOME は本物の写しで、全コマンドが setup-token（#95）、使用率は statusline の控えから読む形にする
# （bench/fake_home.sh、bench/setup_token_home.sh）。本物の HOME と Keychain には書かない・読まない。
# 一時 HOME は版ごとに1つずつ作る（#101 段2 で起動用コマンドの文面が変わり、1つの HOME では2つの版が作り直し合うため）。
# 本物の .claude.json は動いているセッションが書き換えるので、new の HOME の .claude.json は old の写しにそろえる。
# 空走りの後に何か書いた版があれば止める。段2の版は起動用コマンドの作り直しを裏で書くので、ログ（~/.cam/sync-bg.log）も見る。
# 使い方: bench/auto_launch.sh [回数=7] [比べる版=origin/main] [種類=auto,conc4]
#   auto   cam auto を1つ起動して、claude が呼ばれるまで
#   conc4  cam auto を4つ同時に起動して、1つ目から4つ目の claude が呼ばれるまで（Specter の子を続けて立てるとき）
#   出力: 1行に「old|new 種類 壁時計のミリ秒 best=選んだコマンド」（conc4 は1つ目と4つ目）。CPU の時間は出さない。
#   cam auto は最後に起動用コマンドを exec するので、bash の times に子の分が数えられない（#71 と同じ）。
#   最後に版と種類ごとの中央値と範囲、jq を起動した回数、失敗の数。失敗（終了コード、claude の呼ばれた回数、
#   old と new の選んだコマンドの食い違い）が1つでもあれば終了コード 1。
#   時刻は perl で取るので、始めの perl の終わりと、偽の claude の sh と perl の起動の分（合わせて約15ms）を両方に含む。
set -u
N="${1:-7}" REF="${2:-origin/main}" KINDS="${3:-auto,conc4}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$HOME"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)

git -C "$REPO" show "$REF:cam" >"$tmp/cam_old" || exit 2
chmod +x "$tmp/cam_old"
NEW="$REPO/cam" OLD="$tmp/cam_old"

. "$REPO/bench/fake_home.sh"
. "$REPO/bench/setup_token_home.sh"
H="$tmp/home_old"; make_fake_home "$OLD"; add_setup_token_shape
H="$tmp/home_new"; make_fake_home "$NEW"; add_setup_token_shape
for f in .claude.json .cam/profiles/*/.claude.json .cam/mcp-distributed.json; do
    for g in "$tmp/home_old"/$f; do [[ -f "$g" ]] && cp -p "$g" "$tmp/home_new/${g#"$tmp/home_old/"}"; done
done

LOG="$tmp/claude.log"
cat >"$tmp/fakebin/claude" <<EOF
#!/bin/sh
# cam-bench-fake
perl -MTime::HiRes=time -e 'printf "%.0f %s\n", time*1000, \$ENV{CLAUDE_CONFIG_DIR}' >>"$LOG"
EOF
chmod +x "$tmp/fakebin/claude"
export PATH="$tmp/fakebin:$PATH"
for c in claude security; do
    [[ "$(command -v $c)" == "$tmp/fakebin/$c" ]] || { echo "中断: 偽の $c が PATH の先頭にない" >&2; exit 2; }
done
for v in old new; do
    grep -q "$tmp/home_$v/.cam/bin/cam\" sync" "$tmp/home_$v/.cam/bin/agent" 2>/dev/null \
        || { echo "中断: $v の起動用コマンドが一時 HOME の cam を呼んでいない" >&2; exit 2; }
done
# 作業フォルダは測る間ずっと同じにする（信頼の書き込みと、作業フォルダの .claude/settings*.json が効くため）
mkdir -p "$tmp/work"
cd "$tmp/work" || exit 2

. "$REPO/bench/stats.sh"
home_of() { if [[ "$1" == "$OLD" ]]; then echo "$tmp/home_old"; else echo "$tmp/home_new"; fi; }
# run <cam> <種類>。失敗したときは後ろに ERR を付ける
run() {
    local s e err="" n best first last i H
    H=$(home_of "$1")
    : >"$LOG"
    case "$2" in
        auto)
            s=$(now)
            HOME="$H" "$H/.cam/bin/cam" auto >/dev/null 2>"$tmp/err" || err=" ERR(終了コード)"
            ;;
        conc4)
            local -a pids=()
            s=$(now)
            for i in 1 2 3 4; do HOME="$H" "$H/.cam/bin/cam" auto >/dev/null 2>"$tmp/err.$i" & pids+=($!); done
            for i in "${pids[@]}"; do wait "$i" || err=" ERR(終了コード)"; done
            ;;
    esac
    n=$(wc -l <"$LOG" | tr -d ' ')
    [[ "$2" == auto && $n != 1 || "$2" == conc4 && $n != 4 ]] && err="$err ERR(claude ${n}回)"
    best=$(awk '{ sub(".*/", "", $2); print $2 }' "$LOG" | sort -u | paste -sd, -)
    first=$(sort -n "$LOG" | head -n 1 | cut -d' ' -f1)
    last=$(sort -n "$LOG" | tail -n 1 | cut -d' ' -f1)
    [[ -n "$err" ]] && cat "$tmp"/err* >&2
    if [[ "$2" == auto ]]; then
        echo "$((${first:-$s} - s)) best=$best$err"
    else
        echo "$((${first:-$s} - s)) $((${last:-$s} - s)) best=$best$err"
    fi
}
IFS=, read -r -a kinds <<<"$KINDS"
# 空走り。1回目で信頼と同期を書き終える。2回目からは、どちらの版も起動用コマンドを作り直さず、何も書かないはず
for v in "$OLD" "$NEW" "$OLD" "$NEW"; do run "$v" auto >/dev/null; done
for v in old new; do
    [[ $v == old ]] && c="$OLD" || c="$NEW"
    log="$(home_of "$c")/.cam/sync-bg.log"
    before=$(cat "$log" 2>/dev/null)
    run "$c" auto >/dev/null
    sleep 1
    if grep -q -e 作り直しました -e 取り込みました -e 書きました "$tmp/err" || [[ "$(cat "$log" 2>/dev/null)" != "$before" ]]; then
        echo "中断: 空走りの後も $v が書いた:" >&2; cat "$tmp/err" >&2; diff <(echo "$before") "$log" >&2; exit 2
    fi
done
for ((i = 0; i < N; i++)); do
    for k in "${kinds[@]}"; do
        if ((i % 2)); then order="new old"; else order="old new"; fi
        b1=""
        for v in $order; do
            [[ $v == old ]] && c="$OLD" || c="$NEW"
            line=$(run "$c" "$k")
            b=$(sed -n 's/.*best=\([^ ]*\).*/\1/p' <<<"$line")
            if [[ -n "$b1" && "$b" != "$b1" ]]; then line="$line ERR(選んだコマンドが old と new で違う: $b1 と $b)"; fi
            b1=$b
            echo "$v $k $line"
        done
    done
done | tee "$tmp/out"
for k in "${kinds[@]}"; do
    for v in old new; do
        if [[ $k == auto ]]; then
            echo "$v $k 壁時計: $(awk -v v="$v" -v k="$k" '$1 == v && $2 == k {print $3}' "$tmp/out" | med_range)"
        else
            echo "$v $k 1つ目: $(awk -v v="$v" -v k="$k" '$1 == v && $2 == k {print $3}' "$tmp/out" | med_range)"
            echo "$v $k 4つ目: $(awk -v v="$v" -v k="$k" '$1 == v && $2 == k {print $4}' "$tmp/out" | med_range)"
        fi
    done
done
# 負荷で変わらない数として、1回ぶんで jq を起動した回数を数える（時間は測らない）
JQ=$(command -v jq)
mkdir -p "$tmp/countbin"
printf '#!/bin/sh\necho x >>"%s/jq.count"\nexec "%s" "$@"\n' "$tmp" "$JQ" >"$tmp/countbin/jq"
chmod +x "$tmp/countbin/jq"
for v in old new; do
    [[ $v == old ]] && c="$OLD" || c="$NEW"
    : >"$tmp/jq.count"
    PATH="$tmp/countbin:$PATH" run "$c" auto >/dev/null
    echo "$v auto: jq を $(wc -l <"$tmp/jq.count" | tr -d ' ')回起動"
done
uptime
errors=$(grep -c ERR "$tmp/out")
echo "失敗: ${errors}回"
[[ $errors == 0 ]]
