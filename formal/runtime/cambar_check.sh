#!/bin/bash
# B4・B5・B8: CamBar を、本物の cam（worktree の cam）と組んで網羅して走らせる有界検査。
# CamBar は ~/.cache/cam49/cambar-build に swift build する（worktree の外）。CAM_BIN は、受けた引数を記録して
# 標準出力を写しながら worktree の cam を走らせるラッパー（$tmp の中）にする。本物の ~/.cam/bin/cam は呼ばない。
# B4: 画面（on・off・asleep）× aa（期限内・期限切れで控えなし・期限切れで同じ設定ディレクトリの claude が動いている）
#     × bb（期限内・期限切れで控えなし・期限切れで5時間以内の控えあり）= 27 通り。
#     off と asleep では cam に --refresh を渡さず、claude を1回も呼ばず、refresh-at も作らないこと。on は対照で --refresh を渡すこと。
# B5: B4 で cam が出した JSON の全部、usage_check.sh が残した JSON（$EVID/json）の全部、下の CAM_TEST_USAGE の網羅で
#     cam usage --json が出した JSON の全部を、CamBar --render に通し、終了コード 0 で読めること。
#     網羅: 0〜1コマンド、2コマンドの 10×10 の行の種類 × ANTHROPIC_MODEL（無し・Fable）、3コマンドの 5^3。
# B8: --render が出すタイトルが、JSON の best とその five_hour（丸めは Swift の rounded と同じ四捨五入）から決まる文字と同じで、
#     best が null でないのは choice が normal か fallback のときだけであること。CAM_TEST_USAGE の網羅では、best が
#     cam の choose_of（mask_fable を通した行。cam の関数を子シェルで読んで呼ぶ）の名前と同じであることも見る。
# 使い方: formal/runtime/cambar_check.sh   （失敗があれば 1、中断は 2。先に usage_check.sh を走らせておく）
LOG=/Users/konaito/Documents/cam/artifacts/issue-49/runtime/cambar_check.log
source "$(dirname "$0")/lib.sh"
: >"$LOG"
SCRATCH="/Users/konaito/.cache/cam49/cambar-build"
(cd "$ROOT/menubar" && swift build -q --scratch-path "$SCRATCH") || { echo "中断: swift build が失敗した"; exit 2; }
BINCB="$SCRATCH/debug/CamBar"
[[ -x "$BINCB" ]] || { echo "中断: CamBar が無い: $BINCB"; exit 2; }
JSONDIR="$EVID/json"
B4DIR="$EVID/json-b4"; GRIDDIR="$EVID/json-grid"; PNGDIR="$tmp/png"
rm -rf "$B4DIR" "$GRIDDIR"; mkdir -p "$B4DIR" "$GRIDDIR" "$PNGDIR"
export CAM_TEST_API="$tmp/apidir"
export CAM_TEST_API_LOG="$tmp/api-log"

# CAM_BIN のラッパー。引数を1行ずつ残し、標準出力を写しながら worktree の cam を走らせる
WRAP="$tmp/cam-wrap"
cat >"$WRAP" <<EOF
#!/bin/bash
echo "\$*" >>"$tmp/cam-args"
"$CAM" "\$@" | tee -a "$tmp/cam-stdout"
exit \${PIPESTATUS[0]}
EOF
chmod +x "$WRAP"
export CAM_BIN="$WRAP"

guard_cb() {
    local seen
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ "$CAM_BIN" == "$WRAP" ]] || { echo "中断: CAM_BIN がラッパーでない"; exit 2; }
    seen=$(env PATH="$("$BINCB" --print-path)" /bin/bash -c 'command -v claude')
    [[ "$seen" == "$HOME/.local/bin/claude" ]] || { echo "中断: CamBar の PATH で claude が偽物を指していない: $seen"; exit 2; }
    grep -qx '# cam-test-fake-claude' "$seen" || { echo "中断: 偽の claude の目印が無い"; exit 2; }
}
api() { printf '%s\n200' "{\"five_hour\":{\"utilization\":$2,\"resets_at\":\"2030-01-01T00:00:00+00:00\"},\"seven_day\":{\"utilization\":10.0,\"resets_at\":\"2030-01-05T00:00:00+00:00\"}}" >"$CAM_TEST_API/$1"; }

# ---------------- B4 ----------------
n=0
for disp in on off asleep; do for sa in valid expired running; do for sb in valid expired cached; do
    n=$((n + 1)); NOW=$(date +%s)
    rm -rf "$HOME" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API" "$CALLS" "$tmp/cam-args" "$tmp/cam-stdout"
    mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles/aa" "$HOME/.cam/profiles/bb" "$HOME/.local/bin" "$CAM_TEST_KEYCHAIN" "$CAM_TEST_API" "$CALLS"
    cp "$FAKE/claude" "$HOME/.local/bin/claude"
    echo extend >"$tmp/mode"; : >"$CAM_TEST_PS"
    for nm in aa bb; do printf '#!/bin/sh\n%s\n' "$MARK" >"$HOME/.cam/bin/$nm"; chmod +x "$HOME/.cam/bin/$nm"; done
    api aa 95.0; api bb 10.0
    case "$sa" in valid) key aa $((NOW + 3600)) $((NOW + 86400)) ;; *) key aa $((NOW - 60)) $((NOW + 86400)) ;; esac
    [[ "$sa" == running ]] && echo "4242 claude PATH=/bin CLAUDE_CONFIG_DIR=$HOME/.cam/profiles/aa" >"$CAM_TEST_PS"
    case "$sb" in valid) key bb $((NOW + 3600)) $((NOW + 86400)) ;; *) key bb $((NOW - 60)) $((NOW + 86400)) ;; esac
    if [[ "$sb" == cached ]]; then mkdir -p "$HOME/.cam/usage-cache"; echo "20 30 $((NOW + 3600)) $((NOW + 86400)) $((NOW - 600)) - 0" >"$HOME/.cam/usage-cache/bb"; fi
    guard_cb
    "$BINCB" --poll --display "$disp" >"$tmp/out" 2>"$tmp/err" </dev/null; rc=$?
    id="display=$disp aa=$sa bb=$sb"
    targets=0; [[ $sa != valid ]] && targets=1; [[ $sb == expired ]] && targets=1
    check "B4 CamBar --poll の終了コード $id" "$rc" "0"
    nref=$(grep -c -- '--refresh' "$tmp/cam-args")
    if [[ $disp == on ]]; then
        check "B4 対照: 画面がついていれば --refresh を付ける $id" "$nref" "1"
        [[ $targets == 1 ]] && check "B4 対照: 対象があれば claude を呼ぶ $id" "$([[ $(calls) -ge 1 ]] && echo yes)" "yes"
    else
        check "B4 画面が消えているかスリープの通知の後は --refresh を付けない $id" "$nref $(wc -l <"$tmp/cam-args" | tr -d ' ')" "0 1"
        check "B4 claude を呼ばず、試した時刻も残さない $id" "$(calls) $([[ -e "$HOME/.cam/refresh-at" ]] && echo left || echo none)" "0 none"
    fi
    k=0
    while IFS= read -r l; do
        [[ -n "$l" ]] || continue
        k=$((k + 1)); printf '%s\n' "$l" >"$B4DIR/$disp-$sa-$sb-$k.json"
    done < <(jq -c . "$tmp/cam-stdout")
done; done; done
echo "B4 通り: $n" | tee -a "$LOG"

# ---------------- CAM_TEST_USAGE の網羅で JSON を作る ----------------
export CAM_TEST_USAGE="$tmp/rows"
unset CAM_TEST_API CAM_TEST_API_LOG
NOWG=$(date +%s); export CAM_TEST_NOW=$NOWG
H=$((NOWG + 3600)); W=$((NOWG + 86400 * 3))
rowkind() {  # rowkind <種類> <名前> : collect_usage の1行
    case "$1" in
        k1) echo "$2 ok 20.0 30.0 $H $W $NOWG - - 0" ;;
        k2) echo "$2 ok 95.0 30.0 $H $W $NOWG - - 0" ;;
        k3) echo "$2 ok 100.0 30.0 $H $W $NOWG - - 0" ;;
        k4) echo "$2 cached 12.5 40.0 $H $W $((NOWG - 600)) - - 0" ;;
        k5) echo "$2 cached 0 44.0 0 $W $((NOWG - 86400)) expired - 0" ;;
        k6) echo "$2 notoken - - 0 0 0 expired - 0" ;;
        k7) echo "$2 limited - - 0 0 0 - - 0" ;;
        k8) echo "$2 ok 50.5 99.5 $H $W $NOWG - 100.0 $W" ;;
        k9) echo "$2 ok 0.5 2.5 $H $W $NOWG - 0.5 $W" ;;
        k10) echo "$2 cached 99.5 10.0 $H $W $((NOWG - 60)) - 20.0 $W" ;;
    esac
}
K10=(k1 k2 k3 k4 k5 k6 k7 k8 k9 k10); K5=(k1 k3 k5 k6 k9)
gen() {  # gen <ファイル名> <モデル> <種類...>
    local f="$1" model="$2" i=0 k; shift 2
    : >"$tmp/rows"
    for k in "$@"; do i=$((i + 1)); rowkind "$k" "c$i" >>"$tmp/rows"; done
    rm -rf "$HOME"; mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles"
    if [[ $model == fable ]]; then
        ANTHROPIC_MODEL=claude-fable-5-2 "$CAM" usage --json >"$GRIDDIR/$f.json" 2>"$tmp/err"
    else
        env -u ANTHROPIC_MODEL "$CAM" usage --json >"$GRIDDIR/$f.json" 2>"$tmp/err"
    fi || check "B5 cam usage --json の終了コード $f" "$(cat "$tmp/err")" "0"
    # choose_of（cam の関数）の結果を控える
    (
        eval "$(cam_functions)"; set +e +o pipefail
        rows=$(cat "$tmp/rows")
        if [[ $model == fable ]]; then export ANTHROPIC_MODEL=claude-fable-5-2; else unset ANTHROPIC_MODEL; fi
        models=$(models_of_rows "$rows")
        mask_fable "$rows" "$models" | choose_of
    ) >"$GRIDDIR/$f.choose"
}
guard fake
gen g0 none
for a in "${K10[@]}"; do gen "g1-$a" none "$a"; done
for model in none fable; do for a in "${K10[@]}"; do for b in "${K10[@]}"; do gen "g2-$model-$a-$b" "$model" "$a" "$b"; done; done; done
for a in "${K5[@]}"; do for b in "${K5[@]}"; do for c in "${K5[@]}"; do gen "g3-$a-$b-$c" none "$a" "$b" "$c"; done; done; done
unset CAM_TEST_NOW

# ---------------- B5・B8 ----------------
# 期待するタイトル（main.swift の menuTitle を docs/invariants.md の B8 の文で書き直したもの）
want_title() {
    jq -r 'def pct: if . == null then "?" else "\((. + 0.5) | floor)%" end;
           (.best) as $b
           | (if $b != null then (.accounts | map(select(.name == $b)) | first) else null end) as $a
           | if $a != null then " \($b) \($a.five_hour | pct)"
             elif .choice == "unknown" then " 不明" else " なし" end' "$1"
}
nj=0
for f in "$JSONDIR"/*.json "$B4DIR"/*.json "$GRIDDIR"/*.json; do
    [[ -f "$f" ]] || continue
    nj=$((nj + 1))
    rel=${f#"$EVID"/}
    out=$("$BINCB" --render "$f" "$PNGDIR/x.png" "$(date +%s)" 2>"$tmp/err"); rc=$?
    check "B5 CamBar が読める $rel" "$rc" "0"
    check "B8 タイトル $rel" "${out#title:}" "$(want_title "$f")"
    check "B8 best が入るのは choice が normal か fallback のときだけ $rel" \
        "$(jq -r '(.best != null) == (.choice == "normal" or .choice == "fallback")' "$f")" "true"
    if [[ -f "${f%.json}.choose" ]]; then
        read -r cmode cname _ <"${f%.json}.choose"
        check "B8 best は choose_of の名前と同じ $rel" "$(jq -r '"\(.choice) \(.best // "")"' "$f")" \
            "$cmode $([[ $cmode == normal || $cmode == fallback ]] && echo "$cname")"
    fi
done
echo "B5・B8 で読んだ JSON: $nj 件（usage_check $(ls "$JSONDIR" 2>/dev/null | wc -l | tr -d ' ')、B4 $(ls "$B4DIR" | wc -l | tr -d ' ')、網羅 $(ls "$GRIDDIR"/*.json | wc -l | tr -d ' ')）" | tee -a "$LOG"
echo "choice の内訳: $(cat "$JSONDIR"/*.json "$B4DIR"/*.json "$GRIDDIR"/*.json 2>/dev/null | jq -r .choice | sort | uniq -c | tr '\n' ' ')" | tee -a "$LOG"
[[ $(ls "$JSONDIR" 2>/dev/null | wc -l) -gt 0 ]] || { echo "中断: usage_check.sh の JSON が無い（先に走らせる）"; exit 2; }
finish cambar_check
