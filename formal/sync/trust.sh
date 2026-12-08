#!/bin/bash
# S17 の有界検査。フォルダの木 R/a/b/c（深さ3）の各ノードに .git を（無し・フォルダ・ファイル）で置き、
# ホームの位置（木の外、R、R/a、R/a/b）と HOME の書き方（/var/folders のままのパス、物理パス）を変え、
# 起動したフォルダ（cwd）を全部のノードにして、本物の cam trust を走らせる。
# 前もって信頼済みのフォルダ: 無し、大元だけ R/a、p1 だけ R/a/b/c。
# 期待値は cam の外で作る: cwd の物理パスから / まで上へたどり、.git（フォルダかファイル）があるところで止めた範囲。
#   書く先 = git の中ならその一番上、外なら cwd。cwd がホームなら、どのファイルも変えない（例外として数える）。
#   一番上がホームのとき（ホームに .git がある）は、書く先を cwd にする（issue #70）。
#   それ以外は、全ファイル（大元とログイン済みのプロファイル）で範囲のどこかが信頼済みになる。範囲のどこかが既に
#   信頼済みのファイルは変えない。そうでないファイルには projects[書く先].hasTrustDialogAccepted = true だけを足す。
#   ホームフォルダは書かない。ログインしていないプロファイルに .claude.json を作らない。
# 使い方: formal/sync/trust.sh        全部を流して $ART/results-trust17.jsonl に書く（落ちたら終了コード 1）
#         formal/sync/trust.sh one <書き方> <ホームの位置> <.git の置き方（4桁、0=無し 1=フォルダ 2=ファイル）>
set -u
. "$(dirname "$0")/lib.sh"

if [[ "${1:-}" != one ]]; then
    check_cam_sha
    mkdir -p "$ART"
    out="$ART/results-trust17.jsonl"
    rm -rf "$ART/cases/trust17-"*
    for form in logical physical; do for hp in out R a b; do
        for g0 in 0 1 2; do for g1 in 0 1 2; do for g2 in 0 1 2; do for g3 in 0 1 2; do
            printf '%s\0%s\0%s\0%s\0' one "$form" "$hp" "$g0$g1$g2$g3"
        done; done; done; done
    done; done | xargs -0 -n4 -P "${CAM49_JOBS:-8}" "$0" >"$out"
    want=$(( 2 * 4 * 81 * 4 * 3 ))
    echo "== trust17: $(wc -l <"$out" | tr -d ' ') / $want 回"
    jq -r '.fails[]' "$out" | sed 's/:.*//' | sort | uniq -c | sed 's/^/   落ちた /'
    jq -r 'select(.home_exception) | "home"' "$out" | sort | uniq -c | sed 's/^/   ホームの例外（何も書かない） /'
    jq -r 'select(.home_root) | "home-root"' "$out" | sort | uniq -c | sed 's/^/   一番上がホームなので cwd を書く（#70） /'
    jq -r 'select(.wrote > 0) | "wrote"' "$out" | sort | uniq -c | sed 's/^/   書いた回 /'
    [[ "$(wc -l <"$out" | tr -d ' ')" == "$want" ]] || { echo "!! 行数が合わない"; exit 1; }
    [[ "$(jq -s 'map(.fails | length) | add' "$out")" == 0 ]] && exit 0 || exit 1
fi

form="$2" hp="$3" gits="$4"
new_home "$form"
trap 'rm -rf "$T"' EXIT
R="$T/w"
N=("$R" "$R/a" "$R/a/b" "$R/a/b/c")
mkdir -p "${N[3]}"
for i in 0 1 2 3; do
    case "${gits:$i:1}" in 1) mkdir "${N[$i]}/.git" ;; 2) printf 'gitdir: /nowhere\n' >"${N[$i]}/.git" ;; esac
done
case "$hp" in R) H="${N[0]}" ;; a) H="${N[1]}" ;; b) H="${N[2]}" ;; *) H="$HOME" ;; esac
export HOME="$H"
mkdir -p "$HOME/.claude" "$HOME/.cam/profiles/p1" "$HOME/.cam/profiles/p2" "$HOME/.cam/profiles/p3"
home_phys=$(cd "$HOME" && pwd -P)
files=("$HOME/.claude.json" "$HOME/.cam/profiles/p1/.claude.json" "$HOME/.cam/profiles/p2/.claude.json")
phys() { (cd "$1" && pwd -P); }

out_lines=()
for pre in none master-a p1-abc; do
    for ci in 0 1 2 3; do
        # 置き直す
        for f in "${files[@]}"; do
            jq -n --arg k "${f#$HOME/}" '{numStartups: 1, owner: $k, projects: {"/w/z": {"hasTrustDialogAccepted": true, "x": 1}}}' >"$f"
            chmod 644 "$f"
        done
        rm -f "$HOME/.cam/profiles/p3/.claude.json"
        case "$pre" in
            master-a) jq --arg p "$(phys "${N[1]}")" '.projects[$p].hasTrustDialogAccepted = true' "${files[0]}" >"$T/x" && mv "$T/x" "${files[0]}" ;;
            p1-abc) jq --arg p "$(phys "${N[3]}")" '.projects[$p].hasTrustDialogAccepted = true' "${files[1]}" >"$T/x" && mv "$T/x" "${files[1]}" ;;
        esac
        for f in "${files[@]}"; do cp -p "$f" "$f.before"; done
        # 期待値（cam の外で作る）
        cwd=$(phys "${N[$ci]}")
        range=(); root=""; d="$cwd"
        while :; do
            range+=("$d")
            if [[ -d "$d/.git" || -f "$d/.git" ]]; then root="$d"; break; fi
            [[ "$d" == / ]] && break
            d=$(dirname "$d")
        done
        key="${root:-$cwd}"
        # 一番上がホームなら cwd を書く（issue #70）。数えるために home_root に控える
        home_root=false; [[ "$key" == "$home_phys" && "$cwd" != "$home_phys" ]] && { key="$cwd"; home_root=true; }
        exc=false; [[ "$cwd" == "$home_phys" ]] && exc=true
        rjson=$(printf '%s\n' "${range[@]}" | jq -R . | jq -sc .)
        (cd "${N[$ci]}" && "$CAM" trust >"$T/out" 2>&1); rc=$?
        fails=()
        [[ $rc == 0 ]] || fails+=("EXIT:$rc")
        wrote=0
        for f in "${files[@]}"; do
            b="$f.before"
            had=$(jq --argjson r "$rjson" '[$r[] as $p | .projects[$p].hasTrustDialogAccepted == true] | any' "$b")
            if cmp -s "$b" "$f"; then changed=false; else changed=true; wrote=$((wrote + 1)); fi
            if [[ $exc == true || $had == true ]]; then
                [[ $changed == false ]] || fails+=("S17-wrote-unneeded:${f#$HOME/}")
            else
                # 足したのは projects[key] の信頼だけで、ほかは同じ
                [[ "$(jq -c --arg k "$key" '.projects[$k].hasTrustDialogAccepted = true' "$b")" == "$(jq -c . "$f")" ]] \
                    || fails+=("S17-content:${f#$HOME/}")
                [[ "$(jq --argjson r "$rjson" '[$r[] as $p | .projects[$p].hasTrustDialogAccepted == true] | any' "$f")" == true ]] \
                    || fails+=("S17-range:${f#$HOME/}")
                [[ "$(stat -f %Lp "$f")" == 600 ]] || fails+=("S15-mode:${f#$HOME/}")
            fi
            # ホームフォルダの信頼を新しく書かない（前からあったものは数えない）
            [[ "$(jq --arg h "$home_phys" '.projects | has($h)' "$f")" == "$(jq --arg h "$home_phys" '.projects | has($h)' "$b")" ]] || fails+=("S17-home:${f#$HOME/}")
            rm -f "$b"
        done
        [[ -e "$HOME/.cam/profiles/p3/.claude.json" ]] && fails+=(S17-p3)
        [[ -s "$T/fake-calls" ]] && fails+=(FAKE-CALLED)
        fj=$(printf '%s\n' ${fails[@]+"${fails[@]}"} | sed '/^$/d' | sort -u | jq -R . | jq -sc .)
        out_lines+=("$(jq -nc --arg form "$form" --arg hp "$hp" --arg g "$gits" --arg pre "$pre" --argjson ci "$ci" \
            --arg key "${key#$(phys "$T")}" --argjson exc $exc --argjson hr $home_root --argjson wrote $wrote --argjson fails "$fj" \
            '{form: $form, home: $hp, git: $g, pre: $pre, cwd: $ci, key: $key, home_exception: $exc, home_root: $hr, wrote: $wrote, fails: $fails}')")
        if [[ "$fj" != '[]' ]]; then
            dd="$ART/cases/trust17-$form-$hp-$gits-$pre-$ci"; rm -rf "$dd"; mkdir -p "$dd"
            for f in "${files[@]}"; do cp "$f" "$dd/$(echo "${f#$HOME/}" | tr / _)"; done
            cp "$T/out" "$dd/"
        fi
    done
done
printf '%s\n' "${out_lines[@]}"
