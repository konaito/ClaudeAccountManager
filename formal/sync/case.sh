#!/bin/bash
# 1ケース（gen.py の1行の JSON）を、偽の HOME で本物の cam に走らせ、性質を判定して JSON を1行出す。
# 使い方: formal/sync/case.sh '<ケースの JSON>'
# 判定する性質: 全ケースで S4・S5・S6・S7・S9・S15（権限）、生成ごとに S1〜S3（mcp）、S8（top・lm・gh）、S16（model）。
# 落ちたケースは、同期の前後の HOME を $ART/cases/<id>/ に残す。
set -u
. "$(dirname "$0")/lib.sh"
spec="$1"
new_home physical
trap 'rm -rf "$T"' EXIT
P="$HOME/.cam/profiles"
mkdir -p "$P/p1" "$P/p2"
jget() { jq -c "$1" <<<"$spec"; }
id=$(jq -r .id <<<"$spec"); gen=$(jq -r .gen <<<"$spec")
path_of() { case "$1" in master) echo "$HOME/.claude.json" ;; *) echo "$P/$1/.claude.json" ;; esac; }

# --- 置く ---
for k in master p1 p2; do
    v=$(jget ".files.$k")
    [[ "$v" == null ]] && continue
    f=$(path_of "$k")
    jq . <<<"$v" >"$f"; chmod 644 "$f"
done
v=$(jget .mcp_ledger); [[ "$v" == null ]] || printf '%s\n' "$v" >"$HOME/.cam/mcp-distributed.json"
v=$(jget .share_ledger)
if [[ "$v" != null ]]; then
    if [[ "$(jq -r type <<<"$v")" == string ]]; then
        jq -r . <<<"$v" >"$HOME/.cam/shared-config.json"
    else
        jq -c --arg h "$HOME" --arg p "$P" '.files |= map(if . == "master" then "\($h)/.claude.json" else "\($p)/\(.)/.claude.json" end)' <<<"$v" \
            >"$HOME/.cam/shared-config.json"
    fi
fi
if [[ "$gen" == model ]]; then
    st=$(jq -r .settings <<<"$spec"); form=$(jq -r .settings_form <<<"$spec")
    pin=$(jq -r '.pin // ""' <<<"$spec"); cat=$(jq -r '.catalog // ""' <<<"$spec")
    sf="$HOME/.claude/settings.json"
    if [[ "$form" == link ]]; then mkdir -p "$HOME/dotfiles"; sreal="$HOME/dotfiles/claude-settings.json"; ln -s "$sreal" "$sf"; else sreal="$sf"; fi
    case "$st" in
        absent) ;;
        notjson) printf 'not json\n' >"$sreal" ;;
        nomodel) printf '{"effortLevel":"high"}\n' >"$sreal" ;;
        null) printf '{"effortLevel":"high","model":null}\n' >"$sreal" ;;
        empty) printf '{"effortLevel":"high","model":""}\n' >"$sreal" ;;
        *) printf '{"effortLevel":"high","model":"%s"}\n' "$st" >"$sreal" ;;
    esac
    [[ -e "$sreal" ]] && chmod 640 "$sreal"
    [[ -n "$pin" ]] && printf '%s\n' "$pin" >"$HOME/.cam/model-pin"
    mkdir -p "$HOME/.claude/cache/model-catalog"
    if [[ -n "$cat" ]]; then
        printf '{"source":"hosted","version":2,"document":{"surfaces":{"cc":{"model_selector_state":[{"id":"cc","model":"%s","selection_source":"global_default"}]}}}}\n' "$cat" \
            >"$HOME/.claude/cache/model-catalog/published-abc.json"
    fi
    printf '%s\n' '{"sources":{}}' >"$HOME/.claude/cache/model-catalog/published-floor.json"
fi
# 変更時刻（秒単位でずらす）
for k in master p1 p2; do
    f=$(path_of "$k"); [[ -f "$f" ]] || continue
    s=$(jget ".mtimes.$k"); touch -t "20260101000$s.00" "$f"
done
cp -Rp "$HOME" "$T/before"
# settings.json はリンクのことがあり、写しのリンクは同期の後の実体を指すので、同期の前の中身を別に控える
[[ -e "$HOME/.claude/settings.json" ]] && cat "$HOME/.claude/settings.json" >"$T/settings.before"

fails=()
notes=()
fail() { fails+=("$1"); }

# --- S6: 計画の need と、sync_claude_json を全ファイルに当てたときに中身が変わるファイル ---
# 偽 HOME の写しで、apply_sync_plan と同じ順（取り込み → 計画の取り直し）に本物の関数を呼ぶ
cp -Rp "$T/before" "$T/ana"
# 控えの files は HOME の絶対パスなので、写しの HOME に合わせる（合わせないと控えのファイルが1つも当たらない）
if [[ -f "$T/ana/.cam/shared-config.json" ]]; then
    sed "s|$HOME/|$T/ana/|g" "$T/ana/.cam/shared-config.json" >"$T/sl" && cat "$T/sl" >"$T/ana/.cam/shared-config.json"
    touch -r "$T/before/.cam/shared-config.json" "$T/ana/.cam/shared-config.json"
fi
s6=$(
    export HOME="$T/ana"
    source_cam
    self="$PROFILES/p1"
    fresh=0; [[ -f "$self/.claude.json" ]] || fresh=1
    plan=$(sync_plan 1 1 1) || { echo '{"planfail":true}'; exit 0; }
    { IFS= read -r add; IFS= read -r keys; IFS= read -r mcp; IFS= read -r trusted; IFS= read -r c; IFS= read -r sl; IFS= read -r model; } <<<"$plan"
    adopted=0
    if [[ "$add" != '{}' && -f "$MASTER_JSON" ]]; then
        adopt_write_master "$add" 2>/dev/null && adopted=1
        plan=$(sync_plan 0 1 1) || { echo '{"planfail":true}'; exit 0; }
        { IFS= read -r add; IFS= read -r keys; IFS= read -r mcp; IFS= read -r trusted; IFS= read -r c; IFS= read -r sl; IFS= read -r model; } <<<"$plan"
    fi
    need=$(tail -n +8 <<<"$plan" | sed '/^$/d')
    [[ $fresh == 1 ]] && need+=$'\n'"$self/.claude.json"
    # 中身が変わるか: 当てる前と後の inode（無いファイルは新しくできたか）
    D=""
    targets=("$self/.claude.json")
    for pj in "$PROFILES"/*/.claude.json; do [[ "$pj" != "$self/.claude.json" ]] && targets+=("$pj"); done
    for pj in "${targets[@]}"; do
        before=$(stat -f %i "$pj" 2>/dev/null || echo none)
        sync_claude_json "${pj%/*}" "$mcp" "$trusted" "$c" 2>/dev/null
        after=$(stat -f %i "$pj" 2>/dev/null || echo none)
        [[ "$before" != "$after" ]] && D+="$pj"$'\n'
    done
    if [[ -f "$MASTER_JSON" ]]; then
        before=$(stat -f %i "$MASTER_JSON")
        sync_claude_json "$HOME" null '[]' "$c" 2>/dev/null
        after=$(stat -f %i "$MASTER_JSON")
        [[ "$before" != "$after" ]] && D+="$MASTER_JSON"$'\n'
    fi
    rel() { sed "s|^$HOME/||" | sed '/^$/d' | sort -u | jq -R . | jq -sc .; }
    jq -nc --argjson need "$(rel <<<"$need")" --argjson d "$(rel <<<"$D")" --argjson adopted $adopted --argjson fresh $fresh \
        '{need: $need, d: $d, adopted: ($adopted == 1), fresh: ($fresh == 1)}'
)
[[ -n "$s6" ]] || s6='{"planfail":true}'
planfail=$(jq -r '.planfail // false' <<<"$s6")
if [[ "$planfail" == true ]]; then
    # sync_plan が失敗すると、cam は計画を使わず1つずつ同期する（sync_each_claude_json）。S6 の対象外
    notes+=(S6-na)
elif [[ "$(jq -c '.need == .d' <<<"$s6")" != true ]]; then
    fail S6
fi

# --- 本物の cam sync（1回目） ---
snapshot >"$T/snap0"
"$CAM" sync p1 >"$T/out1" 2>&1; rc1=$?
[[ $rc1 == 0 ]] || fail "EXIT1:$rc1"
snapshot >"$T/snap1"
# 1回目で書かれた .claude.json（inode が変わった、または新しくできた）
W=$(join -a2 -o '0,1.2,2.2' <(awk '$2 == "S" {print $1, $5}' "$T/snap0" | sort) <(awk '$2 == "S" {print $1, $5}' "$T/snap1" | sort) 2>/dev/null \
    | awk '$1 ~ /\.claude\.json$/ && $2 != $3 {sub(/^\.\//, "", $1); print $1}' | jq -R . | jq -sc .)

# --- 2回目（S5: どのファイルも書かない） ---
"$CAM" sync p1 >"$T/out2" 2>&1; rc2=$?
[[ $rc2 == 0 ]] || fail "EXIT2:$rc2"
snapshot >"$T/snap2"
if ! cmp -s "$T/snap1" "$T/snap2"; then
    # 変わったファイルの名前を付けて記録し、3回目で収まるかも見る
    for r in $(diff "$T/snap1" "$T/snap2" | awk '/^[<>]/{print $2}' | sort -u); do
        fail "S5:${r#./}"
    done
    snapshot >"$T/snap2b"
    "$CAM" sync p1 >"$T/out3" 2>&1
    snapshot >"$T/snap3"
    cmp -s "$T/snap2b" "$T/snap3" || fail S5-3rd
fi

# --- S15: 書いた .claude.json の権限は 600 ---
for r in $(jq -r '.[]' <<<"$W"); do
    [[ "$(stat -f %Lp "$HOME/$r")" == 600 ]] || fail "S15:$r"
done
# 書いたファイルは need（と取り込みの大元）に入っている
if [[ "$planfail" != true ]] && [[ "$(jq -c --argjson s "$s6" '. - ($s.need + (if $s.adopted then [".claude.json"] else [] end)) | length' <<<"$W")" != 0 ]]; then
    fail S6w
fi

# --- 前後のファイルを1つの JSON にまとめて、性質を jq で判定する ---
collect() {  # collect <HOME>
    local h="$1" k f
    for k in master p1 p2; do
        case "$k" in master) f="$h/.claude.json" ;; *) f="$h/.cam/profiles/$k/.claude.json" ;; esac
        if [[ -f "$f" ]]; then jq -c --arg k "$k" '{($k): .}' "$f"; else jq -nc --arg k "$k" '{($k): null}'; fi
    done | jq -sc add
}
B=$(collect "$T/before"); A=$(collect "$HOME")
led_before=$(jq -c 'if type == "array" then . else [] end' "$T/before/.cam/mcp-distributed.json" 2>/dev/null || echo '[]')
led_after=$(jq -c . "$HOME/.cam/mcp-distributed.json" 2>/dev/null || echo null)
KEYS_JSON=$(shared_keys)
mt=$(jget .mtimes)
sl_before=$(jq -c 'if type == "object" then . else null end' "$T/before/.cam/shared-config.json" 2>/dev/null || echo null)
[[ -n "$sl_before" ]] || sl_before=null

props=$(jq -nc --argjson b "$B" --argjson a "$A" --argjson L "$led_before" --argjson La "$led_after" \
    --argjson keys "$KEYS_JSON" --arg gen "$gen" --argjson mt "$mt" --argjson sl "$sl_before" --arg h "$HOME" --arg tb "$T/before" '
def profs: ["p1", "p2"];
def tset: [(.projects // {}) | to_entries[] | select(.value | type == "object" and .hasTrustDialogAccepted == true) | .key] | sort;
# 共通の項目の正規化（RESULT.md に書いた定義）: null と「無い」は同じ。projects[p].mcpServers の {} と「無い」は同じ。
# githubRepoPaths はオブジェクトでなければ {}、値が null の鍵は無いものとする
def topn: . as $v | reduce $keys[] as $k ({}; if ($v | type) == "object" and $v[$k] != null then .[$k] = $v[$k] else . end);
def lmn: (.projects // {}) | if type == "object" then [to_entries[] | select(.value | type == "object")
    | select(.value.mcpServers | type == "object" and length > 0) | {key, value: .value.mcpServers}] | from_entries else {} end;
def extn: [(.projects // {}) | if type == "object" then to_entries[] else empty end
    | select(.value | type == "object" and .hasClaudeMdExternalIncludesApproved == true) | .key] | sort;
def ghn: (.githubRepoPaths | if type == "object" then with_entries(select(.value != null)) else {} end);
def share: {top: topn, lm: lmn, ext: extn, gh: ghn};
# S9: 管理する値を除いた残り。空になった projects のエントリと projects は除く
def strip: del(.mcpServers, .githubRepoPaths) | reduce $keys[] as $k (.; del(.[$k]))
    | if (.projects | type) == "object" then
        .projects |= (map_values(if type == "object" then del(.hasTrustDialogAccepted, .mcpServers, .hasClaudeMdExternalIncludesApproved) else . end)
                      | with_entries(select(.value != {})))
        | if .projects == {} then del(.projects) else . end
      else . end;
# ログイン済み（同期の後に .claude.json がある）プロファイル
($a | [profs[] as $p | select($a[$p] != null) | $p]) as $logged
| ([]
  # S4: 信頼済みは減らない。同期の後、ログイン済みの全プロファイルに和が入る
  + ([$b[] | select(. != null) | tset[]] | unique) as $T
  | (if any(["master", profs[]][] as $k | select($b[$k] != null) | (($b[$k] | tset) - ($a[$k] | tset) | length > 0); .) then ["S4-lost"] else [] end)
  + (if any($logged[]; ($T - ($a[.] | tset)) | length > 0) then ["S4-union"] else [] end)
  # S7: 大元とログイン済みの全プロファイルで共通の項目が同じ
  + (if $a.master != null and ([$a.master, $a[$logged[]]] | map(share) | unique | length) > 1 then ["S7"] else [] end)
  # S9
  + (if any(["master", profs[]][] as $k | select($b[$k] != null) | (($b[$k] | strip) != ($a[$k] | strip)); .) then ["S9"] else [] end)
  # S1〜S3（mcp の生成）
  + (if $gen != "mcp" then [] else
      (if $b.master == null then
         # 大元が無いときは MCP を配らない。プロファイルの MCP は消えない
         (if any(profs[] as $p | select($b[$p] != null) | (($b[$p].mcpServers // {}) != ($a[$p].mcpServers // {})); .) then ["S2-nomaster"] else [] end)
       else
         ($b.master.mcpServers // {}) as $m0
         | ([profs[] as $p | $b[$p] | select(. != null) | (.mcpServers // {}) | keys[]] | unique
            | map(select(. as $k | ($m0 | has($k) | not) and ($L | index($k) | not)))) as $adopt
         | ($a.master.mcpServers // {}) as $m1
         | (if any($logged[]; $a[.].mcpServers != $m1) then ["S1"] else [] end)
         + (if any($m0 | keys[]; $m1[.] != $m0[.]) then ["S1-master-value"] else [] end)
         + (if any($adopt[] as $k | (($m1 | has($k) | not) or any($logged[]; $a[.].mcpServers | has($k) | not)); .) then ["S2"] else [] end)
         + (if any($L[] as $k | (($m0 | has($k) | not) and ($m1 | has($k))); .) then ["S3"] else [] end)
         + (if ($m1 | keys) != (($m0 | keys) + $adopt | unique) then ["S1-keys"] else [] end)
         + (if $La != ($m1 | keys) then ["S3-ledger"] else [] end)
       end)
    end)
  # S8（top・lm・gh）: 控えと比べて値を変えたファイルの値が全部に写る。変えたファイルが2つ以上で値が違えば、変更時刻の新しいほう
  + (if ($gen | IN("top", "lm", "gh")) and $a.master != null then
      ($sl | if type == "object" then . else null end) as $l
      | ([["master", profs[]][] as $k | select($b[$k] != null) | $k]) as $objs
      | (if $l == null then $objs else [$objs[] as $k | select(($l.files | index(if $k == "master" then "\($h)/.claude.json" else "\($h)/.cam/profiles/\($k)/.claude.json" end)) != null) | $k] end) as $known
      | (if $gen == "top" then ["theme"] elif $gen == "lm" then ["/w/x"] else ["r"] end) as $items
      | [ $items[] as $it
          | (if $gen == "top" then (($l.top // {})[$it]) elif $gen == "lm" then (($l.lm // {})[$it]) else (($l.gh // {})[$it]) end) as $base
          | def val($k): ($b[$k] | if $gen == "top" then topn[$it] elif $gen == "lm" then lmn[$it] else ghn[$it] end);
            def vala($k): ($a[$k] | if $gen == "top" then topn[$it] elif $gen == "lm" then lmn[$it] else ghn[$it] end);
          [ $known[] | select(val(.) != $base) ] as $ch
          | ([$ch[] | val(.)] | unique) as $chv
          | (if $gen == "gh" and $l == null then
               # 控えが無い初回は和（大元が先）
               reduce $objs[] as $k (null; if (val($k) | type) == "array" then ((. // []) + (val($k) - (. // []))) else . end)
             elif ($chv | length) == 0 then $base
             elif ($chv | length) == 1 then $chv[0]
             else ($ch | max_by($mt[.]) | val(.)) end) as $want
          | (if ($chv | length) > 1 and (($gen == "gh" and $l == null) | not) then "S8m" else "S8" end) as $tag
          | select(any(["master", $logged[]][]; vala(.) != $want)) | $tag ]
    else [] end)
  # S16（model）
  ) | unique') || props='["JQERR"]'
[[ -n "$props" ]] || props='["JQERR"]'
for p in $(jq -r '.[]' <<<"$props"); do fail "$p"; done

stats='{}'
if [[ "$gen" == model ]]; then
    # S16: 控えと違う（または控えの無い）、空でない文字列の model は書き換えない。リンクはリンクのまま。権限は元のまま
    m0=$(jq -r 'if type == "object" then (.model | if type == "string" then . else "<\(type)>" end) else "<notobj>" end' "$T/settings.before" 2>/dev/null || echo '<absent>')
    m1=$(jq -r 'if type == "object" then (.model | if type == "string" then . else "<\(type)>" end) else "<notobj>" end' "$HOME/.claude/settings.json" 2>/dev/null || echo '<absent>')
    p0=$(cat "$T/before/.cam/model-pin" 2>/dev/null); p1v=$(cat "$HOME/.cam/model-pin" 2>/dev/null)
    if [[ "$m0" != "<"* && -n "$m0" && "$m0" != "$p0" && "$m1" != "$m0" ]]; then fail S16; fi
    # 控えと同じ model（README の既知の制限）は S16 の外。cam が書き換えたかを数えるだけ
    known_case=false; [[ "$m0" != "<"* && -n "$m0" && "$m0" == "$p0" ]] && known_case=true
    if [[ "$(jq -r .settings_form <<<"$spec")" == link ]]; then
        [[ -L "$HOME/.claude/settings.json" ]] || fail S16-link
    fi
    if [[ -f "$T/settings.before" ]]; then
        rp() { local f="$1"; [[ -L "$f" ]] && f="$(dirname "$f")/../dotfiles/claude-settings.json"; echo "$f"; }
        [[ "$(stat -f %Lp "$(rp "$HOME/.claude/settings.json")")" == 640 ]] || fail S16-mode
        # model 以外の値は変えない
        if [[ "$(jq -c 'del(.model)' "$T/settings.before" 2>/dev/null)" != "$(jq -c 'del(.model)' "$HOME/.claude/settings.json" 2>/dev/null)" ]]; then fail S16-other; fi
    fi
    stats=$(jq -nc --arg m0 "$m0" --arg m1 "$m1" --arg p0 "$p0" --arg p1 "$p1v" --argjson known $known_case \
        '{model_before: $m0, model_after: $m1, pin_before: $p0, pin_after: $p1, wrote_model: ($m0 != $m1), known: $known}')
fi
[[ -s "$T/fake-calls" ]] && fail FAKE-CALLED

fj=$(printf '%s\n' ${fails[@]+"${fails[@]}"} | sed '/^$/d' | sort -u | jq -R . | jq -sc .)
if [[ "$fj" != '[]' ]]; then
    d="$ART/cases/$id"; rm -rf "$d"; mkdir -p "$d"
    cp -Rp "$T/before" "$d/before"; cp -Rp "$HOME" "$d/after"
    cp "$T"/out* "$T"/snap* "$d/" 2>/dev/null
    printf '%s\n' "$spec" >"$d/spec.json"
fi
jq -nc --arg id "$id" --arg gen "$gen" --argjson fails "$fj" --argjson s6 "$s6" --argjson w "$W" --argjson stats "$stats" \
    --argjson multi "$(jq -c '.multi // false' <<<"$spec")" \
    --argjson notes "$(printf '%s\n' ${notes[@]+"${notes[@]}"} | sed '/^$/d' | jq -R . | jq -sc .)" \
    '{id: $id, gen: $gen, multi: $multi, notes: $notes, fails: $fails, need: $s6.need, d: $s6.d, w: $w, adopted: $s6.adopted, fresh: $s6.fresh} + $stats'
