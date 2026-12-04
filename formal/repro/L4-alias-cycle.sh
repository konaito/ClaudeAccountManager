#!/bin/bash
# L4 の反例の再現（issue #49）。ANTHROPIC_DEFAULT_OPUS_MODEL=opus のように別名が自分（か別の別名を経て自分）を指すと、
# watches_fable が自分を呼び続け、cam usage（と cam auto）が終わらない。
# HOME は一時ディレクトリ、使用率は CAM_TEST_USAGE。settings.json の model を opus にして watches_fable まで進ませる。
# 10秒で打ち切るときは、cam が作った子のプロセスもまとめて止める（プロセスグループごと kill -9）。
# 使い方: formal/repro/L4-alias-cycle.sh   （反例が出れば終了コード 1、直れば 0）
set -u
CAM="${CAM_UNDER_TEST:-$(cd "$(dirname "$0")/../.." && pwd)/cam}"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" CAM_TEST_USAGE="$tmp/usage" CAM_TEST_MANAGED_SETTINGS="$tmp/none.json"
mkdir -p "$HOME/.cam/bin" "$HOME/.claude" "$tmp/work"
echo '{"model":"opus"}' >"$HOME/.claude/settings.json"
echo "aa ok 10.0 10.0 1893456000 1893801600 $(date +%s)" >"$CAM_TEST_USAGE"
fail=0
for pair in "ANTHROPIC_DEFAULT_OPUS_MODEL=opus" "ANTHROPIC_DEFAULT_OPUS_MODEL=sonnet ANTHROPIC_DEFAULT_SONNET_MODEL=opus"; do
    start=$(date +%s)
    (cd "$tmp/work" && env $pair perl -e 'my $c = fork; if (!$c) { setpgrp(0, 0); exec @ARGV } $SIG{ALRM} = sub { kill 9, -$c; exit 142 }; alarm 10; waitpid($c, 0); exit($? >> 8)' "$CAM" usage >"$tmp/out" 2>&1); rc=$?
    echo "$pair: 終了コード ${rc}（$(( $(date +%s) - start )) 秒）"
    if [[ $rc -eq 142 ]]; then echo "FAIL $pair で cam usage が10秒たっても終わらない"; fail=1; else echo "ok   $pair で cam usage が終わる"; fi
done
exit $fail
