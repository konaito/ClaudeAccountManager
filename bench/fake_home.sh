# bench/*.sh が読み込む。本物と同じ形の一時 HOME を $H に作る（issue #26、#47）。
# 本物の ~/.claude.json とプロファイルの .claude.json は読んで一時 HOME に写すだけで、本物には書かない。
# ~/.claude とプロファイルの中身は、名前と種類（ファイル、フォルダ、リンク）だけを空の実体で写す。
# ただし起動するモデルの決め方（issue #43）が本物と同じ分岐を通るよう、~/.claude/settings.json、
# プロファイルの remote-settings.json、~/.claude/cache/model-catalog は中身ごと写す。どれも認証情報ではない。
# ログイン（Keychain）は写さない。
# 使う前に SRC（本物の HOME）、H（一時 HOME。一時ディレクトリの下）を決めておく。
copy_shape() {  # copy_shape <元のフォルダ> <先のフォルダ>。.claude.json は中身ごと、ほかは空の実体かリンクで写す
    local s="$1" d="$2" e b t
    mkdir -p "$d"
    for e in "$s"/* "$s"/.[!.]*; do
        [[ -e "$e" || -L "$e" ]] || continue
        b=${e##*/}
        if [[ -L "$e" ]]; then
            t=$(readlink "$e"); ln -s "${t/#$SRC\//$H/}" "$d/$b"
        elif [[ "$b" == .claude.json ]]; then
            cp "$e" "$d/$b"
        elif [[ -d "$e" ]]; then
            mkdir -p "$d/$b"
        else
            : >"$d/$b"
        fi
    done
}
# make_fake_home <cam の実体>。$H/.cam/bin/cam をその cam へのリンクにする
make_fake_home() {
    local tmproot p f
    tmproot=$(cd "${TMPDIR:-/tmp}" && pwd -P)
    if [[ "$H" == "$SRC" || "$H" != "$tmproot"/* ]]; then
        echo "中断: HOME が一時ディレクトリではありません: $H" >&2; exit 2
    fi
    mkdir -p "$H/.cam/profiles" "$H/.cam/bin"
    cp "$SRC/.claude.json" "$H/.claude.json"
    [[ -f "$SRC/.cam/mcp-distributed.json" ]] && cp "$SRC/.cam/mcp-distributed.json" "$H/.cam/"
    copy_shape "$SRC/.claude" "$H/.claude"
    for p in "$SRC/.cam/profiles"/*; do copy_shape "$p" "$H/.cam/profiles/${p##*/}"; done
    # モデルの決め方が本物と同じ分岐を通るよう、中身ごと写すもの
    [[ -f "$SRC/.claude/settings.json" ]] && cat "$SRC/.claude/settings.json" >"$H/.claude/settings.json"
    for p in "$SRC/.cam/profiles"/*; do
        f="$p/remote-settings.json"
        [[ -f "$f" && ! -L "$f" ]] && cp "$f" "$H/.cam/profiles/${p##*/}/remote-settings.json"
    done
    if [[ -d "$SRC/.claude/cache/model-catalog" ]]; then
        rm -rf "$H/.claude/cache/model-catalog"
        mkdir -p "$H/.claude/cache"
        cp -R "$SRC/.claude/cache/model-catalog" "$H/.claude/cache/"
    fi
    for f in "$SRC/.cam/bin"/*; do
        [[ "${f##*/}" == cam || -L "$f" ]] && continue
        sed "s#$SRC/#$H/#g" "$f" >"$H/.cam/bin/${f##*/}"; chmod 755 "$H/.cam/bin/${f##*/}"
    done
    ln -s "$1" "$H/.cam/bin/cam"
}
