#!/bin/bash
# R1〜R6（逐次の R4）: cam refresh <名前> の判定表を、本物の cam で網羅して走らせる有界検査。
# 軸: コマンドの種類（プロファイル・--default）
#     × expiresAt（無い・60秒前・2分後・4分50秒後・5分10秒後・1時間後）
#     × refreshTokenExpiresAt（無い・60秒前・1日後）
#     × refresh-at（無い・60秒前・9分50秒前・10分10秒前・20分前・壊れた中身）
#     × 動いている claude（無い・同じ設定ディレクトリ・別のディレクトリ）
#     × ロック（無い・.oauth_refresh.lock のフォルダ・同じ名前の壊れたリンク・<dir>.lock のファイル・<dir>.lock の壊れたリンク）
#     × claude が PATH にあるか。2×6×3×6×3×5×2 = 6480 通り。時刻は通りごとに取り直し、境目は ±10 秒で置く。各通りで cam refresh を2回続けて走らせる。
# 期待値は docs/invariants.md の R1〜R5 から独立に書いた判定（expect_call）。偽の claude は Keychain を書き換えない（noop）。
# R6 は claude が呼ばれた全部の回で、環境変数・cwd・標準入力を見る。
# 使い方: formal/runtime/refresh_check.sh [--quick]   （失敗があれば 1、中断は 2）
LOG=/Users/konaito/Documents/cam/artifacts/issue-49/runtime/refresh_check.log
source "$(dirname "$0")/lib.sh"
: >"$LOG"
QUICK=0; [[ "${1:-}" == --quick ]] && QUICK=1

PATH_FAKE="$PATH"
PATH_NONE="/usr/bin:/bin:/usr/sbin:/sbin"
CALLER="$tmp/caller"   # cam を呼ぶフォルダ。claude の cwd がここにならないことを見る
mkdir -p "$CALLER"; touch "$CALLER/not-empty"
# セッションから継いだ変数として立てるもの（cam の一覧に当たる名前）と、消してはいけない変数
SESSION_VARS=(CLAUDE_CODE_OAUTH_TOKEN=x ANTHROPIC_API_KEY=x ANTHROPIC_AUTH_TOKEN=x ANTHROPIC_BASE_URL=http://x
    ANTHROPIC_MODEL=x CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=s CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CODE_CHILD_SESSION=1
    CLAUDE_PID=1 CLAUDE_CODE_MESSAGING_SOCKET=/x CLAUDE_EFFORT=low CLAUDE_PLUGIN_DATA=/x CLAUDE_PLUGIN_ROOT=/x
    CLAUDE_ENV_FILE=/x CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
    CLAUDE_CONFIG_DIR=/elsewhere/profile)
FORBIDDEN='^(ANTHROPIC_[^=]*|CLAUDE_CODE_[^=]*|CLAUDE_PLUGIN_[^=]*|CLAUDECODE|CLAUDE_PID|CLAUDE_EFFORT|CLAUDE_ENV_FILE)='

kinds=(profile default); exps=(none past soon edge_in edge_out far); rexps=(none past future)
ats=(none recent edge_block edge_ok old broken); runs=(none same other); locks=(none oauth-dir oauth-link dirlock-file dirlock-link)
paths=(fake none)
if [[ $QUICK == 1 ]]; then exps=(past soon edge_out); ats=(none edge_block); locks=(none oauth-dir); kinds=(profile); fi

# blockers: R1〜R5 と「claude が PATH に無い」のうち、この通りで走らせない理由になる規則を空白区切りで出す。
# docs/invariants.md の文から独立に書いた（cam の行は見ていない）。空なら claude を1回呼ぶはず
blockers() {
    local exp="$1" rexp="$2" at="$3" run="$4" lock="$5" path="$6" b=""
    case "$exp" in none|edge_out|far) b+=" R1" ;; esac                     # 期限が分からないか、5分前より前
    [[ "$rexp" != future ]] && b+=" R5"
    case "$at" in recent|edge_block) b+=" R4" ;; esac                     # 10分以内に試した
    [[ "$run" == same ]] && case "$exp" in soon|edge_in) b+=" R2" ;; esac   # 期限の前で、同じ設定ディレクトリの claude
    [[ "$lock" != none ]] && b+=" R3"
    [[ "$path" == none ]] && b+=" PATH"
    echo "${b# }"
}

secs() { case "$1" in past) echo $((NOW - 60)) ;; soon) echo $((NOW + 120)) ;; edge_in) echo $((NOW + 290)) ;;
         edge_out) echo $((NOW + 310)) ;; far) echo $((NOW + 3600)) ;; future) echo $((NOW + 86400)) ;; none) echo none ;; esac; }
only_R1=0; only_R2=0; only_R3=0; only_R4=0; only_R5=0; only_PATH=0   # bash 3.2 なので連想配列を使わない

n=0; called_total=0
for kind in "${kinds[@]}"; do for exp in "${exps[@]}"; do for rexp in "${rexps[@]}"; do for at in "${ats[@]}"; do
for run in "${runs[@]}"; do for lock in "${locks[@]}"; do for path in "${paths[@]}"; do
    n=$((n + 1))
    NOW=$(date +%s)
    rm -rf "$HOME" "$CAM_TEST_KEYCHAIN" "$CALLS"; mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles" "$HOME/.claude" "$CALLS"
    name=aa
    if [[ $kind == profile ]]; then mkdir -p "$HOME/.cam/profiles/aa"; dir="$HOME/.cam/profiles/aa"; else dir="$HOME/.claude"; fi
    echo aa >"$tmp/default_name"
    touch "$HOME/.cam/bin/aa"
    key aa "$(secs "$exp")" "$(secs "$rexp")"
    mkdir -p "$HOME/.cam/refresh-at"
    case "$at" in recent) echo $((NOW - 60)) >"$HOME/.cam/refresh-at/aa" ;; edge_block) echo $((NOW - 590)) >"$HOME/.cam/refresh-at/aa" ;;
                  edge_ok) echo $((NOW - 610)) >"$HOME/.cam/refresh-at/aa" ;; old) echo $((NOW - 1200)) >"$HOME/.cam/refresh-at/aa" ;;
                  broken) echo "12x" >"$HOME/.cam/refresh-at/aa" ;; none) rmdir "$HOME/.cam/refresh-at" ;; esac
    at_before=$(cat "$HOME/.cam/refresh-at/aa" 2>/dev/null || echo -)
    case "$run" in
        none) : >"$CAM_TEST_PS" ;;
        same) if [[ $kind == profile ]]; then echo "4242 claude PATH=/bin CLAUDE_CONFIG_DIR=$dir TERM=x" >"$CAM_TEST_PS"
              else echo "4242 claude --resume PATH=/bin TERM=x" >"$CAM_TEST_PS"; fi ;;
        other) echo "4243 claude PATH=/bin CLAUDE_CONFIG_DIR=$HOME/.cam/profiles/zz TERM=x" >"$CAM_TEST_PS" ;;
    esac
    case "$lock" in
        oauth-dir) mkdir -p "$dir/.oauth_refresh.lock" ;;
        oauth-link) ln -s "$tmp/gone" "$dir/.oauth_refresh.lock" ;;
        dirlock-file) touch "$dir.lock" ;;
        dirlock-link) ln -s "$tmp/gone" "$dir.lock" ;;
    esac
    bl=$(blockers "$exp" "$rexp" "$at" "$run" "$lock" "$path")
    if [[ -z "$bl" ]]; then want=1; else want=0; fi
    [[ -n "$bl" && "$bl" != *" "* ]] && eval "only_$bl=\$((only_$bl + 1))"
    id="kind=$kind exp=$exp rexp=$rexp at=$at run=$run lock=$lock path=$path"
    if [[ $path == fake ]]; then export PATH="$PATH_FAKE"; guard fake; else export PATH="$PATH_NONE"; guard none; fi
    t0=$(date +%s)
    (cd "$CALLER" && printf 'stdin-should-not-reach-claude\n' | env "${SESSION_VARS[@]}" "$CAM" refresh aa) >"$tmp/out1" 2>&1; rc1=$?
    c1=$(calls)
    (cd "$CALLER" && env "${SESSION_VARS[@]}" "$CAM" refresh aa </dev/null) >"$tmp/out2" 2>&1; rc2=$?
    c2=$(calls)
    export PATH="$PATH_FAKE"
    check "R1-R5 claude の回数（1回目） $id" "$c1" "$want"
    check "R4 続けて2回目は走らせない $id" "$c2" "$want"
    at_after=$(cat "$HOME/.cam/refresh-at/aa" 2>/dev/null || echo -)
    if [[ $want == 1 ]]; then
        called_total=$((called_total + 1))
        check "R4 走らせた回は試した時刻を残す $id" "$(( at_after >= t0 && at_after <= NOW + 100000 ))" "1"
        d="$CALLS/1"
        check "R6 セッションから継いだ変数が残っていない $id" "$(grep -cE "$FORBIDDEN" "$d/env")" "0"
        if [[ $kind == profile ]]; then
            check "R6 CLAUDE_CONFIG_DIR はそのプロファイル $id" "$(grep '^CLAUDE_CONFIG_DIR=' "$d/env")" "CLAUDE_CONFIG_DIR=$dir"
        else
            check "R6 --default は CLAUDE_CONFIG_DIR を消す $id" "$(grep -c '^CLAUDE_CONFIG_DIR=' "$d/env")" "0"
        fi
        p=$(cat "$d/pwd")
        check "R6 cwd は空 $id" "$(cat "$d/entries")" "0"
        check "R6 cwd は呼んだフォルダでも HOME の下でもなく、終わったら消えている $id" \
            "$([[ "$p" != "$CALLER" && "$p" != "$HOME"* && ! -e "$p" ]] && echo yes)" "yes"
        check "R6 標準入力は渡さない $id" "$(wc -c <"$d/stdin" | tr -d ' ')" "0"
        check "R6 消さない変数（HOME）は残る $id" "$(grep -c "^HOME=$HOME\$" "$d/env")" "1"
    else
        # 走らせなかった回は、claude が PATH に無いときを含めて、試した時刻を変えない
        check "R4 走らせなかった回は試した時刻を変えない $id" "$at_after" "$at_before"
    fi
done; done; done; done; done; done; done
echo "通り: ${n}（claude を呼ぶはずの通り: ${called_total}）" | tee -a "$LOG"
echo "その規則だけが止める通り: R1=$only_R1 R2=$only_R2 R3=$only_R3 R4=$only_R4 R5=$only_R5 PATH=$only_PATH" | tee -a "$LOG"
for r in R1 R2 R3 R4 R5 PATH; do
    v="only_$r"; [[ ${!v} -gt 0 ]] || { echo "中断: $r だけが止める通りが無い（範囲が空）" | tee -a "$LOG"; exit 2; }
done
[[ $called_total -gt 0 ]] || { echo "中断: claude を呼ぶはずの通りが無い" | tee -a "$LOG"; exit 2; }
finish refresh_check
