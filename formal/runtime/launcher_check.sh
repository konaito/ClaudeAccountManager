#!/bin/bash
# L3: upgrade_launchers は cam が作った起動用コマンド（2行目の説明が、そのファイル名の cam の形）だけを書き換える。
# 本物の cam sync <名前> を走らせる有界検査。~/.cam/bin に下の 20 種類のファイルを置き、1種類ずつ（20 回）と
# 全部まとめて（1 回）の計 21 回、cam sync を走らせ、走らせる前と後で各項目の中身・権限・種類（リンク先）を比べる。
# 全部まとめた回は、続けてもう1回走らせ、2回目は何も変えないことも見る。
# 書き換わってよいのは「2行目が cam の形で、中身が今の形と違う」もの（old-prof、old-def、user-edit、no-eol、glob-name、binary）だけで、
# 書き換えた後の中身は今の形（launcher_text_v。cam の関数を子シェルで読んで取る）と同じ。
# 使い方: formal/runtime/launcher_check.sh   （失敗があれば 1、中断は 2）
LOG=/Users/konaito/Documents/cam/artifacts/issue-49/runtime/launcher_check.log
guard_bin_skip=1   # ~/.cam/bin に偽物でないファイルを置く検査なので、bin の確かめは外す（どれも起動しない）
source "$(dirname "$0")/lib.sh"
: >"$LOG"
B="$HOME/.cam/bin"
P="$HOME/.cam/profiles"

cur() { (eval "$(cam_functions)"; launcher_text_v "$1" "$2"; printf "%s" "$LAUNCHER_TEXT"); }   # 今の形
# place <種類> : その種類のファイルを ~/.cam/bin に置き、名前を出す。書き換わるはずなら2列目に profile か default
place() {
    case "$1" in
        cur-prof) cur p1 profile >"$B/p1"; chmod 755 "$B/p1"; echo "p1 -" ;;
        cur-def) cur d1 default >"$B/d1"; chmod 755 "$B/d1"; echo "d1 -" ;;
        old-prof) printf '%s\n' '#!/bin/bash' "# cam: p2 は ~/.cam/profiles/p2 で起動する" "\"$B/cam\" sync p2 || true" \
                      "CLAUDE_CONFIG_DIR=\"$P/p2\" exec claude \"\$@\"" >"$B/p2"; chmod 755 "$B/p2"; echo "p2 profile" ;;
        old-def) printf '%s\n' '#!/bin/bash' "# cam: d2 は ~/.claude（既定のログイン）で起動する" 'exec claude "$@"' >"$B/d2"; chmod 755 "$B/d2"; echo "d2 default" ;;
        user-edit) { cur p3 profile; echo 'echo 本人が足した行'; } >"$B/p3"; chmod 755 "$B/p3"; echo "p3 profile" ;;
        no-eol) printf '#!/bin/bash\n# cam: p4 は ~/.cam/profiles/p4 で起動する' >"$B/p4"; chmod 755 "$B/p4"; echo "p4 profile" ;;
        other-name) cur p1 profile >"$B/x1"; chmod 755 "$B/x1"; echo "x1 -" ;;
        trailing-sp) printf '%s\n' '#!/bin/bash' "# cam: x2 は ~/.cam/profiles/x2 で起動する " 'exec claude' >"$B/x2"; chmod 755 "$B/x2"; echo "x2 -" ;;
        crlf) printf '#!/bin/bash\r\n# cam: x3 は ~/.cam/profiles/x3 で起動する\r\nexec claude\r\n' >"$B/x3"; chmod 755 "$B/x3"; echo "x3 -" ;;
        line1) printf '%s\n' "# cam: x4 は ~/.cam/profiles/x4 で起動する" '#!/bin/bash' >"$B/x4"; chmod 755 "$B/x4"; echo "x4 -" ;;
        one-line) printf '%s\n' '#!/bin/bash' >"$B/x5"; chmod 755 "$B/x5"; echo "x5 -" ;;
        empty) : >"$B/x6"; echo "x6 -" ;;
        binary) printf '\x00\x01\n# cam: x7 は ~/.cam/profiles/x7 で起動する\n\xff' >"$B/x7"; echo "x7 profile" ;;   # 1行目が壊れていても、2行目が cam の形なので書き換わる
        random) head -c 4096 /dev/urandom | LC_ALL=C tr -d '\n' >"$B/x9"; printf '\n' >>"$B/x9"; head -c 512 /dev/urandom >>"$B/x9"; echo "x9 -" ;;
        link) mkdir -p "$tmp/target"; printf '%s\n' '#!/bin/bash' "# cam: l1 は ~/.cam/profiles/l1 で起動する" 'old' >"$tmp/target/l1"
              ln -s "$tmp/target/l1" "$B/l1"; echo "l1 -" ;;
        named-cam) printf '%s\n' '#!/bin/bash' "# cam: cam は ~/.cam/profiles/cam で起動する" 'old' >"$B/cam"; echo "cam -" ;;
        dir) mkdir -p "$B/dd"; printf '%s\n' '#!/bin/bash' "# cam: dd は ~/.cam/profiles/dd で起動する" >"$B/dd/inner"; echo "dd -" ;;
        unreadable) printf '%s\n' '#!/bin/bash' "# cam: x8 は ~/.cam/profiles/x8 で起動する" 'old' >"$B/x8"; chmod 000 "$B/x8"; echo "x8 -" ;;
        hidden) printf '%s\n' '#!/bin/bash' "# cam: .h1 は ~/.cam/profiles/.h1 で起動する" 'old' >"$B/.h1"; echo ".h1 -" ;;
        glob-name) printf '%s\n' '#!/bin/bash' "# cam: p* は ~/.cam/profiles/p* で起動する" 'old' >"$B/p*"; chmod 755 "$B/p*"; echo "p* profile" ;;   # 名前は cam が作らない形だが、2行目は cam の形なので書き換わる
    esac
}
KINDS=(cur-prof cur-def old-prof old-def user-edit no-eol other-name trailing-sp crlf line1 one-line empty binary link named-cam dir unreadable hidden glob-name random)

# snap : ~/.cam/bin の各項目の「名前 種類 権限 中身のハッシュ（リンクはリンク先）」を出す。リンク先のファイルの中身も含める
snap() {
    local f
    for f in "$B"/* "$B"/.[!.]*; do
        [[ -e "$f" || -L "$f" ]] || continue
        if [[ -L "$f" ]]; then echo "${f##*/} link $(readlink "$f") $(shasum -a 256 <"$(readlink "$f")" | cut -c1-16)"
        elif [[ -d "$f" ]]; then echo "${f##*/} dir $(stat -f %Lp "$f") $(find "$f" -type f -exec shasum -a 256 {} + | shasum -a 256 | cut -c1-16)"
        else echo "${f##*/} file $(stat -f %Lp "$f") $(sudo_free_hash "$f")"; fi
    done | LC_ALL=C sort
}
sudo_free_hash() { if [[ -r "$1" ]]; then shasum -a 256 <"$1" | cut -c1-16; else echo unreadable; fi; }

run_case() {  # run_case <説明> <種類...>
    local label="$1" k line name mode want_changed="" before after changed
    shift
    rm -rf "$HOME" "$tmp/target"; mkdir -p "$B" "$P/pp" "$HOME/.claude"
    for k in "$@"; do
        line=$(place "$k"); name=${line% *}; mode=${line##* }
        [[ "$mode" != - ]] && want_changed+="$name:$mode "
    done
    before=$(snap)
    guard fake
    "$CAM" sync pp >"$tmp/out" 2>&1; rc=$?
    after=$(snap)
    check "L3 cam sync の終了コード [$label]" "$rc" "0"
    changed=$(diff <(echo "$before") <(echo "$after") | awk '/^>/ {print $2}' | LC_ALL=C sort -u | tr '\n' ' ')
    check "L3 書き換わったのは cam の形のものだけ [$label]" "$changed" \
        "$(for x in $want_changed; do echo "${x%%:*}"; done | LC_ALL=C sort -u | tr '\n' ' ')"
    for x in $want_changed; do
        name=${x%%:*}; mode=${x##*:}
        check "L3 書き換えた後は今の形で 755 [$label $name]" "$(cat "$B/$name")|$(stat -f %Lp "$B/$name")" "$(cur "$name" "$mode")|755"
    done
    check "L3 一時ファイルを残さない [$label]" "$(ls -A "$B" | grep -c '\.cam\.')" "0"
    check "L3 消えた項目が無い [$label]" "$(diff <(echo "$before" | awk '{print $1}') <(echo "$after" | awk '{print $1}') | grep -c '^<')" "0"
}

for k in "${KINDS[@]}"; do run_case "$k" "$k"; done
run_case all "${KINDS[@]}"
# 2回目は何も変えない
before=$(snap); guard fake; "$CAM" sync pp >/dev/null 2>&1; after=$(snap)
check "L3 続けて2回目の cam sync は ~/.cam/bin を変えない" "$(diff <(echo "$before") <(echo "$after") | wc -l | tr -d ' ')" "0"
chmod 644 "$B/x8" 2>/dev/null
echo "種類: ${#KINDS[@]}（1種類ずつ ${#KINDS[@]} 回と、全部まとめて 1 回）" | tee -a "$LOG"
finish launcher_check
