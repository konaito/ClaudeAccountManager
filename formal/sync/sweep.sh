#!/bin/bash
# gen.py の生成を全部 case.sh に流し、結果を $ART/results-<生成>.jsonl に書いて、性質ごとに数える。
# 使い方: formal/sync/sweep.sh [生成の名前...]   （省くと全部）。並列数は CAM49_JOBS（既定 8）
set -u
. "$(dirname "$0")/lib.sh"
check_cam_sha
mkdir -p "$ART"
# cam の関数の写しと SHARED_CONFIG_KEYS を1回だけ作り、各ケースに渡す
CAM49_FUNCS=$(mktemp "${TMPDIR:-/tmp}/cam49-funcs.XXXXXX")
sed '/^case "\${1:-}" in$/,$d' "$CAM" >"$CAM49_FUNCS"
export CAM49_FUNCS
trap 'rm -f "$CAM49_FUNCS"' EXIT
CAM49_KEYS=$(sed -n "/^SHARED_CONFIG_KEYS='/,/'\$/p" "$CAM" | sed "s/^SHARED_CONFIG_KEYS='//; s/'\$//" | jq -c .)
[[ "$(jq 'length' <<<"$CAM49_KEYS")" -gt 30 ]] || abort "SHARED_CONFIG_KEYS を読めない"
export CAM49_KEYS
gens=("$@"); [[ ${#gens[@]} -gt 0 ]] || gens=(mcp trust top lm gh ext model)
for g in "${gens[@]}"; do
    out="$ART/results-$g.jsonl"
    rm -rf "$ART/cases/$g-"*
    start=$(date +%s)
    (cd "$ROOT" && uv run --quiet python formal/sync/gen.py "$g") | tr '\n' '\0' \
        | xargs -0 -n1 -P "${CAM49_JOBS:-8}" "$SYNC_DIR/case.sh" >"$out"
    n=$(wc -l <"$out" | tr -d ' ')
    want=$(cd "$ROOT" && uv run --quiet python formal/sync/gen.py "$g" | wc -l | tr -d ' ')
    echo "== $g: $n / $want ケース（$(( $(date +%s) - start )) 秒）"
    [[ "$n" == "$want" ]] || echo "!! $g: 結果の行数がケース数と合わない"
    jq -r '.fails[]' "$out" | sed 's/:.*//' | sort | uniq -c | sed 's/^/   落ちた /'
    jq -r '.notes[]?' "$out" | sort | uniq -c | sed 's/^/   注記 /'
done
