#!/bin/bash
# formal/tla の全検査を流し直す。TLC のモデル検査（Lock・Refresh・CamBar）と、本物の cam での再現（formal/repro）。
# 終了コード: 0 = 全部の検査が RESULT.md の判定どおりの結果になった（反例は反例として出た、通るものは通った）
#             Lock.tla は #72 のロック（pid、生死の確認、.sync.break）と #77 で直した解放を写す（#76）。Lock_v72_* は #72 の解放の
#             反例（#77）、Lock_rename_only は解放だけ直した作りの反例、Lock_fix_* は解放と pid の読み直しを直した作り。Lock_fix_4cams・nopid・nobreak は、直した後にも残る穴と前提を示す反例が見込み。
#             本物の cam での再現（S10、S11、S12）は直ったので 0 が見込み。S10-release-window は 7381f8d の cam で 1 になることも見る
#             1 = どれかが RESULT.md と違う結果になった（cam が直った、またはモデルや再現が壊れた）
# 判定ごとの出力は /Users/konaito/Documents/cam/artifacts/issue-49/tla/ に残す。所要は約12分（Lock_fix_4cams_nobrkcrash と Lock_fix_4cams が合わせて約7分、CamBar_safety が約3分）。
# TLC は TLA2TOOLS（既定 ~/.cache/cam49/tla-v1.8.0/tla2tools.jar）と JAVA（既定 /opt/homebrew/opt/openjdk/bin/java）を使う。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REPRO="$(cd "$HERE/../repro" && pwd)"
ART="/Users/konaito/Documents/cam/artifacts/issue-49/tla"
JAVA="${JAVA:-/opt/homebrew/opt/openjdk/bin/java}"
TLA2TOOLS="${TLA2TOOLS:-$HOME/.cache/cam49/tla-v1.8.0/tla2tools.jar}"
SHA=05d7411488abe0abaa2a9f6c8cbb2a1cfa5003e25775b3b8e4c80999bb32f63e
[[ -f "$TLA2TOOLS" ]] || { echo "tla2tools.jar が無い: ${TLA2TOOLS}（RESULT.md の取得方法を見る）"; exit 1; }
[[ "$(shasum -a 256 "$TLA2TOOLS" | cut -d' ' -f1)" == "$SHA" ]] || { echo "tla2tools.jar の sha256 が RESULT.md と違う"; exit 1; }
mkdir -p "$ART/tlc"
META=$(mktemp -d); trap 'rm -rf "$META"' EXIT
bad=0
# tlc <モジュール> <設定> <期待する終了コード> [破れるはずの性質]
#   TLC の終了コード: 0 = 通った、12 = 安全性（不変条件）の違反、13 = 活性（時相の性質）の違反。ほかは構文などの誤り
tlc() {
    local mod="$1" cfg="$2" want="$3" prop="${4:-}" out="$ART/tlc/$2.out" rc got
    (cd "$HERE" && "$JAVA" -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC -config "$cfg.cfg" -metadir "$META/$cfg" -workers 4 -deadlock "$mod.tla") >"$out" 2>&1
    rc=$?
    got="終了コード $rc"
    [[ -n "$prop" ]] && grep -qE "(Invariant|Temporal property) $prop (is|was) violated" "$out" && got+="（$prop が破れた）"
    local exp="終了コード $want"; [[ -n "$prop" ]] && exp+="（$prop が破れた）"
    if [[ "$got" == "$exp" ]]; then echo "ok   TLC $cfg: $got"; else echo "DIFF TLC $cfg: 期待 ${exp}、実際 ${got}（${out}）"; bad=1; fi
}
# repro <スクリプト> <期待する終了コード>
repro() {
    local s="$1" want="$2" rc
    "$REPRO/$s" >"$ART/${s%.sh}.out" 2>&1; rc=$?
    if [[ $rc == "$want" ]]; then echo "ok   再現 $s: 終了コード ${rc}（$(tail -1 "$ART/${s%.sh}.out")）"; else echo "DIFF 再現 $s: 期待 ${want}、実際 ${rc}（$ART/${s%.sh}.out）"; bad=1; fi
}

# repro_old <コミット> <スクリプト> <期待する終了コード> : そのコミットの cam で再現を流す
repro_old() {
    local c="$1" s="$2" want="$3" rc cam
    cam="$META/cam-$c"
    git -C "$HERE" show "$c:cam" >"$cam" 2>/dev/null && chmod +x "$cam" || { echo "DIFF 再現 ${s}（${c} の cam）: cam を取り出せない"; bad=1; return; }
    GATE_CAM="$cam" GATE_ART="$ART/old-$c" "$REPRO/$s" >"$ART/${s%.sh}.$c.out" 2>&1; rc=$?
    if [[ $rc == "$want" ]]; then echo "ok   再現 ${s}（${c} の cam）: 終了コード ${rc}（$(tail -1 "$ART/${s%.sh}.$c.out")）"; else echo "DIFF 再現 ${s}（${c} の cam）: 期待 ${want}、実際 ${rc}（$ART/${s%.sh}.$c.out）"; bad=1; fi
}

echo "## S10・S11（Lock.tla）"
tlc Lock Lock_v72_mutex 12 Mutex             # #72 の解放（pid を消してから rmdir）。#77 の穴
tlc Lock Lock_v72_work 12 WorkMutex          # 同じ穴で、B と C が同時に同期する
tlc Lock Lock_rename_only_mutex 12 Mutex     # 解放だけ直し、pid の読み直しが無い。読んでから kill -0 までにロックが替わる
tlc Lock Lock_fix_mutex 0                    # #77 で直した解放と pid の読み直し。cam 3つ、どこでも止まる、残りから始める
tlc Lock Lock_fix_live 0                     # S11: 止まらなかった cam は同期を終える
tlc Lock Lock_fix_4cams_nobrkcrash 0         # cam 4つ。消す役の中では止まらない
tlc Lock Lock_fix_4cams 12 Mutex             # 残る穴: 消す役の中で止まった cam の .sync.break（issue #79）
tlc Lock Lock_fix_nopid 12 Mutex             # 前提 PidWithin1Min が要る
tlc Lock Lock_fix_nobreak 12 Mutex           # 前提 BreakWithin1Min が要る
repro S10-stale-lock-double-holder.sh 0      # #72 で直った
repro S10-holdover-double-holder.sh 0        # #72 で直った
repro S10-release-window-double-holder.sh 0  # #77 で直った
repro_old 7381f8d S10-release-window-double-holder.sh 1   # 直す前の cam では再現する
repro S11-stale-lock-race.sh 0               # #72 で直った
echo "## R4 の並行（Refresh.tla）"
tlc Refresh Refresh_once 12 AtMostOneRun
tlc Refresh Refresh_overlap 12 NoOverlap
repro R4-concurrent-refresh.sh 1
echo "## S12"
repro S12-profile-overwrite.sh 0   # #72 で直った
repro S12-master-overwrite.sh 0   # #72 で直った
echo "## B1・B2・B3（CamBar.tla）"
tlc CamBar CamBar_safety 0
tlc CamBar CamBar_live 0
tlc CamBar CamBar_B2alive 12 B2_Alive
tlc CamBar CamBar_witness 12 B3_Witness
tlc CamBar CamBar_noexitfair 13 B3_Live
tlc CamBar CamBar_mut_poll 12 B3_Safety
tlc CamBar CamBar_mut_run 12 B1_Alive
if [[ $bad == 0 ]]; then echo "全部 RESULT.md のとおり"; else echo "RESULT.md と違う結果がある"; fi
exit $bad
