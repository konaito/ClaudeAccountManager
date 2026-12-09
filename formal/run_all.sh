#!/bin/bash
# issue #49 の検査を全部流し直し、docs/invariants.md の判定どおりの結果になるかを見る。
# 反例の再現（formal/repro/*.sh）は、直る前の cam では終了コード 1 になるのが見込みどおり。直った反例は 0 になり、
# その行は「見込みと違う（直った？）」と出る。直したら、docs/invariants.md の判定とこのスクリプトの見込みを書き換える。
# L3-user-line-dropped.sh は反例ではなく、#73 で意図どおりと決めた動きの確かめなので、0 が見込み。
# #72 で直った反例（S2、S10、S11、S12、B7 の7本）と、#77 で直した S10-release-window も 0 が見込み。
# どの検査も偽の HOME と CAM_TEST_* で走り、本物の ~/.cam、~/.claude、Keychain、API、claude には触らない。
# 使い方: formal/run_all.sh [領域...]   領域は z3 misc repro tla sync runtime（省くと全部。runtime は約1時間かかる）
#   出力は標準出力と、ARTIFACTS（既定は ~/Documents/cam/artifacts/issue-49/run_all）に残す。
#   全部が見込みどおりなら終了コード 0、どれかが違えば 1。
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ART="${ARTIFACTS:-$HOME/Documents/cam/artifacts/issue-49/run_all}"
mkdir -p "$ART"
areas=("$@")
[[ ${#areas[@]} -gt 0 ]] || areas=(z3 misc repro tla sync runtime)
bad=0
summary=()

# run <名前> <見込みの終了コード> <コマンド...>
run() {
    local name="$1" want="$2" log rc start
    shift 2
    log="$ART/${name//\//_}.log"
    start=$(date +%s)
    (cd "$ROOT" && "$@") >"$log" 2>&1
    rc=$?
    if [[ $rc == "$want" ]]; then
        summary+=("ok   ${name}（終了コード ${rc}、$(( $(date +%s) - start )) 秒）")
    else
        summary+=("NG   ${name}（終了コード ${rc}、見込みは ${want}。ログ: ${log}）")
        bad=1
    fi
    echo "${summary[${#summary[@]}-1]}"
}

uvpy() { uv run -q --with z3-solver python "$@"; }

for a in "${areas[@]}"; do
    case "$a" in
        z3)
            run z3/choose 0 uvpy formal/z3/choose.py
            run z3/diff 0 uvpy formal/z3/diff.py 3000 49
            run z3/diff-seed2 0 uvpy formal/z3/diff.py 3000 7
            ;;
        misc)
            run misc/names 0 uvpy formal/misc/names.py
            run misc/perm_e1 0 python3 formal/misc/perm_e1.py 4   # E1。反例（issue #57）は PR #74 で直した
            ;;
        repro)
            for f in "$ROOT"/formal/repro/*.sh; do
                case "$(basename "$f")" in
                    L3-user-line-dropped.sh) want=0 ;;   # 反例ではなく、#73 で意図どおりと決めた動きの確かめ
                    E1-perm-escalation.sh | L1-remove-cam.sh | L4-alias-cycle.sh) want=0 ;;   # PR #74 で直した反例（#57、#58、#59）
                    # #72 で直った反例（#54 #55 #56 #60）
                    S2-lockless-mcp-loss.sh|S10-stale-lock-double-holder.sh|S10-holdover-double-holder.sh|S11-stale-lock-race.sh|S12-profile-overwrite.sh|S12-master-overwrite.sh|B7-stale-clock.sh) want=0 ;;
                    S10-release-window-double-holder.sh) want=0 ;;   # #77 で直した反例。直す前の cam で 1 になることは formal/tla/run.sh で見る
                    S17-home-git-root.sh) want=0 ;;   # #70 で、一番上がホームなら起動したフォルダを書くと決めた
                    # #64〜#68 で直した反例（S5、S6、S7、S14 の2本）と、#69 で意図どおりと決めた S14-foreign-link-kept
                    S5-fresh-ledger-rewrite.sh|S6-explicit-null-need.sh|S6-gh-null-need.sh|S7-nonobject-githubRepoPaths.sh|S7-nonobject-projects.sh) want=0 ;;
                    S14-relative-per-account-link.sh|S14-cam-replaced-in-master.sh|S14-foreign-link-kept.sh) want=0 ;;
                    A2b-fable-reserve.sh) want=0 ;;   # #61 で直した反例。直す前の cam で 1 になることは issue #61 のコメントに残した
                    *) want=1 ;;
                esac
                run "repro/$(basename "$f" .sh)" "$want" bash "$f"
            done
            ;;
        tla) run tla/run 0 bash formal/tla/run.sh ;;
        sync) run sync/run 0 bash formal/sync/run.sh ;;
        runtime) run runtime/run 0 bash formal/runtime/run.sh ;;
        *) echo "知らない領域: $a"; exit 2 ;;
    esac
done

{
    echo "== formal/run_all.sh（$(git -C "$ROOT" rev-parse --short HEAD)、$(date '+%Y-%m-%d %H:%M')）"
    printf '%s\n' "${summary[@]}"
    if [[ $bad == 0 ]]; then echo "全部見込みどおり"; else echo "見込みと違うものがある"; fi
} | tee "$ART/summary.txt" | tail -1
exit $bad
