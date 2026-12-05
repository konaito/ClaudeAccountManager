#!/bin/bash
# S13・S14 の有界検査。sync_profile のリンク張り（unlink_per_account、adopt、link_master）を、
# 名前 × ~/.claude の状態 × プロファイルの状態の全部の組み合わせで、本物の cam sync に走らせる。
# 使い方: formal/sync/links.sh            全部を流して $ART/results-links.jsonl に書く（落ちたら終了コード 1）
#         formal/sync/links.sh one <名前> <~/.claude の状態> <プロファイルの状態>   1件だけ
# S13: 同期の前に ~/.claude とプロファイルにあった実体のファイル（中身は1つずつ違う）が、同期の後も
#      ~/.claude かプロファイル（.cam-replaced を含む）のどこかに残る。
# S14: 同期の後、~/.claude にある名前のうち PER_ACCOUNT に当たるものは、プロファイルで ~/.claude を指すリンクではない。
#      当たらないものは、プロファイルで ~/.claude/<名前> を指すリンクになっている（相対パスで同じ先を指すものも通す）。
set -u
. "$(dirname "$0")/lib.sh"

NAMES=(settings.json plain .hidden ..foo 'a b' 'x*y' lock backups2 foo.locked
       .claude.json .credentials.json mcp-needs-auth-cache.json backups foo.lock foo.lock.owner
       policy-limits.json.1 remote-settings.json x.bak x.bak-1 x.tmp.1 .DS_Store .cam-replaced)
MSTATES=(absent file dir link-elsewhere)
PSTATES=(absent file dir link-master link-elsewhere link-master-relative)

if [[ "${1:-}" != one ]]; then
    check_cam_sha
    mkdir -p "$ART"
    out="$ART/results-links.jsonl"
    rm -rf "$ART/cases/links-"*
    for n in "${NAMES[@]}"; do for m in "${MSTATES[@]}"; do for p in "${PSTATES[@]}"; do
        printf '%s\0%s\0%s\0%s\0' one "$n" "$m" "$p"
    done; done; done | xargs -0 -n4 -P "${CAM49_JOBS:-8}" "$0" >"$out"
    want=$(( ${#NAMES[@]} * ${#MSTATES[@]} * ${#PSTATES[@]} ))
    echo "== links: $(wc -l <"$out" | tr -d ' ') / $want ケース"
    jq -r '.fails[]' "$out" | sort | uniq -c | sed 's/^/   落ちた /'
    [[ "$(wc -l <"$out" | tr -d ' ')" == "$want" ]] || { echo "!! 行数が合わない"; exit 1; }
    [[ "$(jq -s 'map(.fails | length) | add' "$out")" == 0 ]] && exit 0 || exit 1
fi

name="$2" mst="$3" pst="$4"
new_home physical
trap 'rm -rf "$T"' EXIT
M="$HOME/.claude" D="$HOME/.cam/profiles/p1"
mkdir -p "$D" "$T/elsewhere"
uniq_id=0
put() {  # put <パス> <状態> <ラベル>
    local f="$1" st="$2" lb="$3"
    case "$st" in
        absent) ;;
        file) printf 'content:%s:%s\n' "$lb" "$name" >"$f" ;;
        dir) mkdir -p "$f"; printf 'content:%s:c1\n' "$lb" >"$f/c1"; printf 'content:%s:only\n' "$lb" >"$f/$lb-only" ;;
        link-elsewhere) printf 'content:elsewhere:%s:%s\n' "$lb" "$name" >"$T/elsewhere/$lb-x"; ln -s "$T/elsewhere/$lb-x" "$f" ;;
        link-master) ln -s "$M/$name" "$f" ;;
        link-master-relative) ln -s "../../../.claude/$name" "$f" ;;
    esac
}
put "$M/$name" "$mst" master
put "$D/$name" "$pst" profile
contents() {  # 実体のファイルの中身の一覧（リンクはたどらない）
    { find "$M" "$D" -type f -exec cat {} + 2>/dev/null; } | grep '^content:' | sort -u
}
contents >"$T/c0"
cp -Rp "$HOME" "$T/before" 2>/dev/null
"$CAM" sync p1 >"$T/out" 2>&1; rc=$?
fails=()
[[ $rc == 0 ]] || fails+=("EXIT:$rc")
contents >"$T/c1"
lost=$(comm -23 "$T/c0" "$T/c1")
[[ -z "$lost" ]] || fails+=(S13)

# PER_ACCOUNT は cam の一覧（仕様）をそのまま使う
pats=$(sed -n '/^PER_ACCOUNT=(/,/)$/p' "$CAM" | tr '\n' ' ' | sed 's/^PER_ACCOUNT=(//; s/)[[:space:]]*$//')
eval "PA=($pats)"
[[ ${#PA[@]} -ge 10 ]] || abort "PER_ACCOUNT を読めない"
is_pa() { local p; for p in "${PA[@]}"; do [[ "$1" == $p ]] && return 0; done; return 1; }
# 同期の後の ~/.claude の名前ぜんぶについて見る（RUNTIME_DIRS も含む）
shopt -s nullglob dotglob
for e in "$M"/*; do
    n=${e##*/}
    pf="$D/$n"
    if is_pa "$n"; then
        if [[ -L "$pf" ]]; then
            t=$(readlink "$pf"); [[ "$t" == /* ]] || t="$D/$t"
            # 指す先を正規化して ~/.claude の下かを見る
            td=$(cd "$(dirname "$t")" 2>/dev/null && pwd -P)
            md=$(cd "$M" && pwd -P)
            [[ "$td/" == "$md/"* || "$td" == "$md" ]] && fails+=("S14-pa-link:$n")
        fi
    else
        # リンクの指す先を解決して ~/.claude/<名前> と比べる（相対パスで指すリンクも、同じ先なら通す）
        ok_link=0
        if [[ -L "$pf" ]]; then
            t=$(readlink "$pf"); [[ "$t" == /* ]] || t="$D/$t"
            td=$(cd "$(dirname "$t")" 2>/dev/null && pwd -P)
            [[ -n "$td" && "$td/${t##*/}" == "$(cd "$M" && pwd -P)/$n" ]] && ok_link=1
        fi
        if [[ $ok_link == 0 ]]; then
            if [[ -L "$T/before/.cam/profiles/p1/$n" ]]; then fails+=("S14-kept-link:$n"); else fails+=("S14-nolink:$n"); fi
        fi
    fi
done
shopt -u nullglob dotglob
fj=$(printf '%s\n' ${fails[@]+"${fails[@]}"} | sed '/^$/d' | sort -u | jq -R . | jq -sc .)
if [[ "$fj" != '[]' ]]; then
    d="$ART/cases/links-$(printf '%s' "$name-$mst-$pst" | tr -c 'A-Za-z0-9._-' '_')"
    rm -rf "$d"; mkdir -p "$d"
    cp -Rp "$T/before" "$d/before"; cp -Rp "$HOME" "$d/after"; cp "$T/out" "$d/"
    printf '%s\n' "$lost" >"$d/lost"
fi
jq -nc --arg n "$name" --arg m "$mst" --arg p "$pst" --argjson fails "$fj" '{name: $n, master: $m, profile: $p, fails: $fails}'
