#!/bin/bash
# U1〜U4: 使用率の行（usage_row）、API を呼ぶ条件（usage_of）、collect_usage の並び、auto_refresh の取り直しを、
# 本物の cam の関数で網羅して走らせる有界検査。cam の関数は末尾の case より前を子シェルで読んで呼ぶ（cam は書き換えない）。
#   U1・U2: トークン（ファイル無し・accessToken が空・expiresAt 無し・過去・先・数でない）
#           × API の応答（200 で Fable あり・200 で Fable なし・five_hour が null・429・401・500・壊れた本文）
#           × 控え（無い・5列の古い形で r5 r7 が各 0・過去・先・7列で r5 r7 rf が各 0・過去・先）
#           = 6×7×(1+9+27) = 1554 通り。
#   U3: コマンド1〜5個（名前に - と _ を含む）× 先頭のコマンドの API だけ FIFO で1秒遅らせるか × cam と隠しファイルを置くか。
#   U4: 3コマンドそれぞれが5状態（期限内で対象外・期限切れで対象外・期限切れで対象で更新が通る・期限切れで対象だがロックで飛ぶ・
#       期限内で対象）× 偽の claude が期限を延ばすか（extend・noop）= 5^3×2 = 250 通り。
# U3 と U4 では cam usage --json（--refresh も）を本物の入口で走らせ、出た JSON を B5・B8 の検査用に $EVID/json に残す。
# 使い方: formal/runtime/usage_check.sh   （失敗があれば 1、中断は 2）
LOG=/Users/konaito/Documents/cam/artifacts/issue-49/runtime/usage_check.log
source "$(dirname "$0")/lib.sh"
: >"$LOG"
JSONDIR="$EVID/json"; rm -rf "$JSONDIR"; mkdir -p "$JSONDIR"
export CAM_TEST_API_LOG="$tmp/api-log"
COUNTS="$tmp/counts"; : >"$COUNTS"
R5A=1893456000   # 2030-01-01T00:00:00Z
R7A=1893801600   # 2030-01-05T00:00:00Z
RFA=1893628800   # 2030-01-03T00:00:00Z

api_body() {  # api_body <種類> : CAM_TEST_API のファイルの中身（本文、改行、状態コード）
    case "$1" in
        fable) printf '%s\n200' '{"five_hour":{"utilization":12.5,"resets_at":"2030-01-01T00:00:00+00:00"},"seven_day":{"utilization":33.0,"resets_at":"2030-01-05T00:00:00.123+00:00"},"limits":[{"kind":"weekly_scoped","scope":{"model":{"display_name":"Fable"}},"percent":44.0,"resets_at":"2030-01-03T00:00:00Z"}]}' ;;
        nofable) printf '%s\n200' '{"five_hour":{"utilization":99.5,"resets_at":"2030-01-01T00:00:00+00:00"},"seven_day":{"utilization":100,"resets_at":"2030-01-05T00:00:00+00:00"}}' ;;
        fivenull) printf '%s\n200' '{"five_hour":{"utilization":null},"seven_day":{"utilization":1}}' ;;
        429) printf '%s\n429' '{"error":"rate"}' ;;
        401) printf '%s\n401' '{"error":"auth"}' ;;
        500) printf '%s\n500' 'oops' ;;
        broken) printf '%s\n200' '{"five_hour": ' ;;
    esac
}

# ---------------- U1・U2 ----------------
(
    eval "$(cam_functions)"
    set +e +o pipefail
    toks=(nofile empty noexp past future nonnum)
    apis=(fable nofable fivenull 429 401 500 broken)
    caches=(none)
    for a in 0 past future; do for b in 0 past future; do caches+=("5:$a:$b"); done; done
    for a in 0 past future; do for b in 0 past future; do for c in 0 past future; do caches+=("7:$a:$b:$c"); done; done; done
    n=0
    for tok in "${toks[@]}"; do for api in "${apis[@]}"; do for cache in "${caches[@]}"; do
        n=$((n + 1))
        NOW=$(date +%s)
        rm -rf "$HOME" "$CAM_TEST_KEYCHAIN"; mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles/aa" "$CAM_TEST_KEYCHAIN"
        : >"$CAM_TEST_API_LOG"
        case "$tok" in
            nofile) ;;
            empty) key aa $((NOW + 3600)) $((NOW + 86400)) "" ;;
            noexp) key aa none $((NOW + 86400)) ;;
            past) key aa $((NOW - 60)) $((NOW + 86400)) ;;
            future) key aa $((NOW + 3600)) $((NOW + 86400)) ;;
            nonnum) jq -cn '{claudeAiOauth: {accessToken: "at", expiresAt: "soon"}}' >"$CAM_TEST_KEYCHAIN/aa" ;;
        esac
        api_body "$api" >"$tmp/api"; export CAM_TEST_API="$tmp/api"
        tv() { case "$1" in 0) echo 0 ;; past) echo $((NOW - 100)) ;; future) echo $((NOW + 7200)) ;; esac; }
        AT=$((NOW - 600))
        IFS=: read -r form c5 c7 cf <<<"$cache"
        if [[ "$form" == 5 ]]; then
            mkdir -p "$USAGE_CACHE"; echo "55.5 66.6 $(tv "$c5") $(tv "$c7") $AT" >"$USAGE_CACHE/aa"
        elif [[ "$form" == 7 ]]; then
            mkdir -p "$USAGE_CACHE"; echo "55.5 66.6 $(tv "$c5") $(tv "$c7") $AT 77.7 $(tv "$cf")" >"$USAGE_CACHE/aa"
        fi
        id="tok=$tok api=$api cache=$cache"
        t0=$(date +%s); row=$(usage_row aa); t1=$(date +%s)
        # U2 の期待: トークンがあり（accessToken が空でない）、expiresAt が数で今以下でなければ API を呼ぶ
        case "$tok" in nofile|empty|past) callapi=0 ;; *) callapi=1 ;; esac
        check "U2 API を呼ぶのはトークンが期限内か期限の分からないときだけ $id" "$(wc -l <"$CAM_TEST_API_LOG" | tr -d ' ')" "$callapi"
        check "U3 行は10列で名前から始まる $id" "$(awk '{print NF, $1}' <<<"$row")" "10 aa"
        read -r _ st five seven r5 r7 at why fable rf <<<"$row"
        okapi=0; [[ $callapi == 1 && ( "$api" == fable || "$api" == nofable ) ]] && okapi=1
        if [[ $okapi == 1 ]]; then
            check "U2 取れた行 $id" "$st $why $(( at >= t0 && at <= t1 ))" "ok - 1"
            if [[ $api == fable ]]; then
                check "U2 取れた値 $id" "$(awk -v a="$five" -v b="$seven" -v c="$fable" 'BEGIN{print (a==12.5 && b==33 && c==44)}') $r5 $r7 $rf" "1 $R5A $R7A $RFA"
            else
                check "U2 取れた値（Fable の行なし）$id" "$(awk -v a="$five" -v b="$seven" 'BEGIN{print (a==99.5 && b==100)}') $r5 $r7 $fable $rf" "1 $R5A $R7A - 0"
            fi
            check "U2 取れたら7列の控えを書く $id" "$(awk '{print NF}' "$USAGE_CACHE/aa")" "7"
            continue
        fi
        # 取れなかった。状態とわけ
        case "$tok" in nofile|empty) wst=notoken; wwhy=- ;; past) wst=notoken; wwhy=expired ;;
            *) case "$api" in 429) wst=limited ;; 401) wst=notoken ;; *) wst=error ;; esac; wwhy=- ;; esac
        if [[ "$form" == none ]]; then
            check "取れず控えも無い行 $id" "$row" "aa $wst - - 0 0 0 $wwhy - 0"
            continue
        fi
        # U1: 控えのリセット時刻を過ぎた枠は 0 とリセット時刻 0、それ以外は控えのまま
        e5=$(tv "$c5"); e7=$(tv "$c7"); ef=$([[ $form == 7 ]] && tv "$cf" || echo 0)
        w5=55.5; w7=66.6; wf=$([[ $form == 7 ]] && echo 77.7 || echo -)
        [[ "$c5" == past ]] && { w5=0; e5=0; }
        [[ "$c7" == past ]] && { w7=0; e7=0; }
        [[ $form == 7 && "$cf" == past ]] && { wf=0; ef=0; }
        check "U1 控えの行（過ぎた枠は 0 とリセット 0）$id" "$row" "aa cached $w5 $w7 $e5 $e7 $AT $wwhy $wf $ef"
    done; done; done
    echo "U1U2 通り: $n" | tee -a "$LOG"
    echo "$pass $fail" >>"$COUNTS"
)
[[ -s "$COUNTS" ]] || { echo "中断: U1・U2 の子シェルが途中で終わった"; exit 2; }

# ---------------- U3 ----------------
NAMES=(a b-1 b_2 c zz9)
(
    eval "$(cam_functions)"
    set +e +o pipefail
    n=0
    for k in 1 2 3 4 5; do for slow in 0 1; do for extra in 0 1; do for rep in 1 2 3; do
        n=$((n + 1))
        NOW=$(date +%s)
        rm -rf "$HOME" "$CAM_TEST_KEYCHAIN" "$tmp/apidir"; mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles" "$CAM_TEST_KEYCHAIN" "$tmp/apidir"
        export CAM_TEST_API="$tmp/apidir"
        : >"$CAM_TEST_API_LOG"
        for ((i = 0; i < k; i++)); do
            nm=${NAMES[i]}
            mkdir -p "$HOME/.cam/profiles/$nm"; printf '#!/bin/sh\n%s\n' "$MARK" >"$HOME/.cam/bin/$nm"; chmod +x "$HOME/.cam/bin/$nm"
            # 状態をばらす: 0 番目は ok、1 番目は期限切れ、2 番目は 429、ほかは ok
            case $((i % 3)) in
                0) key "$nm" $((NOW + 3600)) $((NOW + 86400)); api_body fable >"$tmp/apidir/$nm" ;;
                1) key "$nm" $((NOW - 60)) $((NOW + 86400)); api_body fable >"$tmp/apidir/$nm" ;;
                2) key "$nm" $((NOW + 3600)) $((NOW + 86400)); api_body 429 >"$tmp/apidir/$nm" ;;
            esac
        done
        if [[ $extra == 1 ]]; then
            cp "$CAM" "$HOME/.cam/bin/cam"; printf 'x\n' >"$HOME/.cam/bin/.hidden"
        fi
        if [[ $slow == 1 ]]; then
            rm -f "$tmp/apidir/${NAMES[0]}"; mkfifo "$tmp/apidir/${NAMES[0]}"
            ( sleep 1; api_body fable >"$tmp/apidir/${NAMES[0]}" ) &
        fi
        # コマンド順は cam が ~/.cam/bin/* を回す順（別の bash の glob で取る）
        want=$(bash -c 'shopt -s nullglob; for f in "$1"/*; do n=${f##*/}; [[ $n == cam ]] || echo "$n"; done' _ "$HOME/.cam/bin")
        got=$(collect_usage)
        wait
        id="k=$k slow=$slow extra=$extra rep=$rep"
        check "U3 1コマンド1行をコマンド順で出す $id" "$(awk '{print $1}' <<<"$got")" "$want"
        check "U3 どの行も10列 $id" "$(awk 'NF != 10' <<<"$got" | wc -l | tr -d ' ')" "0"
        check "U3 API は期限内のコマンドだけ1回ずつ $id" "$(sort "$CAM_TEST_API_LOG" | tr '\n' ' ')" \
            "$(for ((i = 0; i < k; i++)); do [[ $((i % 3)) != 1 ]] && echo "${NAMES[i]}"; done | sort | tr '\n' ' ')"
        if [[ $rep == 1 && $slow == 0 ]]; then
            guard fake
            "$CAM" usage --json >"$JSONDIR/u3-k$k-x$extra.json" 2>"$tmp/err" || check "U3 cam usage --json が終了コード 0 $id" "rc!=0 $(cat "$tmp/err")" "0"
        fi
    done; done; done; done
    echo "U3 通り: $n" | tee -a "$LOG"
    echo "$pass $fail" >>"$COUNTS"
)
[[ $(wc -l <"$COUNTS") -ge 2 ]] || { echo "中断: U3 の子シェルが途中で終わった"; exit 2; }

# ---------------- U4 ----------------
(
    eval "$(cam_functions)"
    set +e +o pipefail
    states=(valid_non expired_non expired_ok expired_locked valid_tgt)
    U4N=(aa bb cc)
    n=0
    for s1 in "${states[@]}"; do for s2 in "${states[@]}"; do for s3 in "${states[@]}"; do for mode in extend noop; do
        n=$((n + 1))
        NOW=$(date +%s)
        rm -rf "$HOME" "$CAM_TEST_KEYCHAIN" "$tmp/apidir" "$CALLS"; mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles" "$CAM_TEST_KEYCHAIN" "$tmp/apidir" "$CALLS"
        export CAM_TEST_API="$tmp/apidir"; : >"$CAM_TEST_PS"
        echo "$mode" >"$tmp/mode"
        sts=("$s1" "$s2" "$s3"); targets=""
        for i in 0 1 2; do
            nm=${U4N[i]}; st=${sts[i]}
            mkdir -p "$HOME/.cam/profiles/$nm"; printf '#!/bin/sh\n%s\n' "$MARK" >"$HOME/.cam/bin/$nm"; chmod +x "$HOME/.cam/bin/$nm"
            api_body fable >"$tmp/apidir/$nm"
            case "$st" in valid_*) key "$nm" $((NOW + 3600)) $((NOW + 86400)) ;; *) key "$nm" $((NOW - 60)) $((NOW + 86400)) ;; esac
            [[ "$st" == expired_locked ]] && mkdir "$HOME/.cam/profiles/$nm/.oauth_refresh.lock"
            case "$st" in *_non) ;; *) targets+="$nm"$'\n' ;; esac
        done
        rows=$(collect_usage)
        # 期待: 取り直すのは、対象で、終わった後にトークンが期限内のコマンド
        fresh=""
        for i in 0 1 2; do
            case "${sts[i]}" in valid_tgt) fresh+="${U4N[i]} " ;; expired_ok) [[ $mode == extend ]] && fresh+="${U4N[i]} " ;; esac
        done
        guard fake
        : >"$CAM_TEST_API_LOG"
        out=$(auto_refresh "$rows" "$targets" 2>"$tmp/err")
        id="$s1,$s2,$s3 mode=$mode"
        check "U4 行の数と並びは変わらない $id" "$(awk '{print $1}' <<<"$out" | tr '\n' ' ')" "aa bb cc "
        for i in 0 1 2; do
            nm=${U4N[i]}
            o=$(awk -v n="$nm" '$1 == n' <<<"$out"); r=$(awk -v n="$nm" '$1 == n' <<<"$rows")
            if [[ " $fresh" == *" $nm "* ]]; then
                check "U4 期限内になった対象は取り直す（状態 ok）$id $nm" "$(awk '{print $2}' <<<"$o")" "ok"
            else
                check "U4 それ以外は元の行のまま $id $nm" "$o" "$r"
            fi
        done
        check "U4 API を呼び直すのは取り直すコマンドだけ $id" "$(sort "$CAM_TEST_API_LOG" | tr '\n' ' ')" "$(tr ' ' '\n' <<<"$fresh" | awk NF | sort | tr '\n' ' ')"
        # 本物の入口 cam usage --json --refresh で、1件目と2件目の JSON を B5・B8 用に残す（偽の claude、偽の Keychain）
        if [[ $mode == extend || $s1 == expired_locked ]]; then
            for i in 0 1 2; do
                nm=${U4N[i]}
                case "${sts[i]}" in valid_*) key "$nm" $((NOW + 3600)) $((NOW + 86400)) ;; *) key "$nm" $((NOW - 60)) $((NOW + 86400)) ;; esac
            done
            rm -rf "$HOME/.cam/usage-cache" "$HOME/.cam/refresh-at"
            guard fake
            "$CAM" usage --json --refresh >"$tmp/rj" 2>"$tmp/err"; rc=$?
            check "U4 cam usage --json --refresh は終了コード 0 $id" "$rc" "0"
            k=0
            while IFS= read -r l; do k=$((k + 1)); printf '%s\n' "$l" >"$JSONDIR/u4-$n-$mode-$k.json"; done <"$tmp/rj"
        fi
    done; done; done; done
    echo "U4 通り: $n" | tee -a "$LOG"
    echo "$pass $fail" >>"$COUNTS"
)
[[ $(wc -l <"$COUNTS") -ge 3 ]] || { echo "中断: U4 の子シェルが途中で終わった"; exit 2; }
pass=$(awk '{s += $1} END {print s}' "$COUNTS"); fail=$(awk '{s += $2} END {print s}' "$COUNTS")
echo "B5 用に残した JSON: $(ls "$JSONDIR" | wc -l | tr -d ' ') 件（${JSONDIR}）" | tee -a "$LOG"
finish usage_check
