#!/bin/bash
# B7 の反例の再現（issue #49）。cam は choose_of の時刻（now）で控えの古さを決め、CamBar は JSON の fetched_at で決める
# （main.swift の isStale: fetchedAt - as_of > 18000）。fetched_at は usage_json が choose_of の後に取る時刻なので、
# 控えがちょうど5時間の境目にあると、cam は控えの値で best に選び、CamBar はその best の5時間枠を「不明」と出す。
# 本物の実行では choose_of から usage_json までの遅れは1秒に届かないことが多いので、選ぶ時刻を CAM_TEST_NOW で
# 2秒前にして、その遅れを決め打ちにする（CAM_TEST_NOW は choose_of だけを差し替え、fetched_at は差し替えない）。
# HOME は一時ディレクトリ、使用率は CAM_TEST_USAGE。本物の API・Keychain には触らない。
# 使い方: formal/repro/B7-stale-clock.sh   （反例が出れば終了コード 1、直れば 0）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/../.." && pwd)/cam}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" CAM_TEST_USAGE="$tmp/usage" CAM_TEST_MANAGED_SETTINGS="$tmp/none.json"
mkdir -p "$HOME/.cam/bin" "$HOME/.claude" "$tmp/work"
T=$(( $(date +%s) - 2 ))
# aa は控え（cached）で、取った時刻がちょうど choose_of の時刻の5時間前。bb は上限
echo "aa cached 10.0 10.0 0 $((T + 3 * 86400)) $((T - 18000)) - - 0" >"$CAM_TEST_USAGE"
echo "bb ok 100.0 10.0 $((T + 3600)) $((T + 3 * 86400)) $T - - 0" >>"$CAM_TEST_USAGE"
json=$(cd "$tmp/work" && CAM_TEST_NOW=$T "$CAM" usage --json)
best=$(jq -r '.best' <<<"$json")
fetched=$(jq -r '.fetched_at' <<<"$json")
asof=$(jq -r --arg b "$best" '.accounts[] | select(.name == $b) | .as_of' <<<"$json")
st=$(jq -r --arg b "$best" '.accounts[] | select(.name == $b) | .status' <<<"$json")
echo "cam が選んだ時刻 ${T}、best=${best}（status ${st}、as_of ${asof}）、fetched_at ${fetched}"
echo "cam の判定: now - as_of = $((T - asof))（18000 以下なので控えの値を使う）"
echo "CamBar の判定: fetched_at - as_of = $((fetched - asof))（18000 を超えると5時間枠を「不明」と出す）"
if [[ "$best" != null && "$st" == cached && $((fetched - asof)) -gt 18000 ]]; then
    echo "FAIL cam が控えの値で選んだ best を、CamBar は古い控えとして5時間枠を「不明」と出す（タイトルは best の5時間枠を出す）"
    exit 1
fi
echo "ok   CamBar の古さの判定は cam の判定と一致する"
