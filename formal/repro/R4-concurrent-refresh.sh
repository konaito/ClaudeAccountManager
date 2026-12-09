#!/bin/bash
# R4（並行）の再現: 同じコマンドの cam refresh を2つほぼ同時に走らせると、両方が 1449〜1453行で
# ~/.cam/refresh-at/<名前> を読んで「10分以内に試していない」と見た後に、1490行で時刻を書く。両方が claude を走らせる。
# README の「cam auto での更新」の節に「同じコマンドの更新が2回走ることがあります…cam はこのためのロックを作りません」と書いてある既知の制限。
# 重なりは、1490行の mkdir -p "$REFRESH_AT" の前で A を待たせ、B が同じ行に来てから進めて決め打ちにする。
# claude は偽物（Keychain の代わりのファイルの expiresAt を延ばし、1秒眠る）。本物の claude・Keychain・API には触らない。
# TLA+ の反例 Refresh_once と同じ並び。
# 終了コード: 1 = 再現した（10分の窓の中で claude が2回走った）、0 = 再現しない、2 = 中断
source "$(cd "$(dirname "$0")/../tla/gate" && pwd)/lib.sh"
guard
export GATE_MATCH="$HOME/.cam/refresh-at"
now=$(date +%s)
mkdir -p "$HOME/.cam/profiles/ceo"; touch "$HOME/.cam/bin/ceo"
printf '{"claudeAiOauth":{"accessToken":"at","refreshToken":"old","expiresAt":%s,"refreshTokenExpiresAt":%s}}\n' \
    "$(( (now - 60) * 1000 ))" "$(( (now + 86400) * 1000 ))" >"$CAM_TEST_KEYCHAIN/ceo"
echo 1 >"$G_TMP/claude-sleep"
gate A.mkdir.1 start.B.mkdir.1
run_cam A refresh ceo & run_cam B refresh ceo & wait
echo "--- 合図の記録（時刻 秒）"; sort -n "$GATE_DIR/log"
echo "--- 偽の claude の記録"; cat "$G_CALLS/log" 2>/dev/null
echo "--- A: $(cat "$GATE_DIR/out.A")（終了コード $(cat "$GATE_DIR/rc.A")）"
echo "--- B: $(cat "$GATE_DIR/out.B")（終了コード $(cat "$GATE_DIR/rc.B")）"
grep -q timeout "$GATE_DIR/log" && echo "注意: 待ちが打ち切られた（決めた順序にならなかった）"
runs=$(grep -c ' start ' "$G_CALLS/log" 2>/dev/null); runs=${runs:-0}
# 2つの claude が同時に動いていたか（始まりと終わりの時刻で見る）
overlap=$(sort -n "$G_CALLS/log" 2>/dev/null | awk '$2=="start"{n++; if(n>m)m=n} $2=="end"{n--} END{print m+0}')
if [[ $runs -ge 2 ]]; then
    v="反例: 10分の窓の中で同じコマンドの claude が ${runs} 回走った（R4 の並行）。同時に動いていた claude の最大 ${overlap}"
    echo "$v"; save_evidence R4 "$v"; exit 1
fi
v="再現しない: claude は ${runs} 回"
echo "$v"; save_evidence R4 "$v"; exit 0
