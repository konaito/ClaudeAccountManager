# verify-cam の台本が読み込む。偽の HOME を作る関数と、走らせる前の安全確認を置く。
# 本物の ~/.claude.json、~/.cam、Keychain、使用率の API、claude には触らない。
# 使う前に FX（作業用の一時ディレクトリ。TMPDIR の下）を決めておく。
#   $FX/home      偽の HOME（シーンごとに作り直す）
#   $FX/kc        Keychain の代わり（CAM_TEST_KEYCHAIN）。コマンド名ごとに claudeAiOauth の JSON
#   $FX/api       使用率の API の代わり（CAM_TEST_API）。コマンド名ごとに「本文、改行、HTTP の状態コード」
#   $FX/fakebin   PATH の先頭に置く偽物（claude と date）
#   $FX/work      cam を走らせる作業フォルダ（.claude/settings.json を置くシーンがある）
# 時刻は FIXED_NOW に固定する。偽の date は「date +%s」だけを FIXED_NOW にし、ほかは /bin/date に渡す。

FIXED_NOW=1796221920   # 2026-12-02 23:32 JST
MARK="# cam-verify-fake-launcher"
ORG=d14a3821-0000-4000-8000-000000000000

fx_init() {
    local tmproot
    tmproot=$(cd "${TMPDIR:-/tmp}" && pwd -P)
    case "$FX" in "$tmproot"/*) ;; *) echo "中断: FX が一時ディレクトリではない: $FX" >&2; exit 2 ;; esac
    mkdir -p "$FX/fakebin" "$FX/work"
    printf '#!/bin/sh\n# cam-verify-fake-claude\necho "$CLAUDE_CONFIG_DIR $*" >>"%s/claude_calls"\necho %s\n' \
        "$FX" "'{\"type\":\"result\",\"subtype\":\"success\",\"num_turns\":0}'" >"$FX/fakebin/claude"
    printf '#!/bin/sh\n# cam-verify-fake-date\nif [ "$#" = 1 ] && [ "$1" = +%%s ]; then echo %s; else exec /bin/date "$@"; fi\n' \
        "$FIXED_NOW" >"$FX/fakebin/date"
    chmod +x "$FX/fakebin/claude" "$FX/fakebin/date"
    export PATH="$FX/fakebin:$PATH" TZ=Asia/Tokyo
    export CAM_TEST_KEYCHAIN="$FX/kc" CAM_TEST_API="$FX/api" CAM_TEST_PS="$FX/ps" CAM_TEST_NOW=$FIXED_NOW
    export CAM_TEST_MANAGED_SETTINGS="$FX/managed-settings.json"
    unset CAM_TEST_USAGE CAM_TEST_API_LOG CAM_USAGE_FRESH_SECONDS ANTHROPIC_MODEL ANTHROPIC_DEFAULT_MODEL ANTHROPIC_DEFAULT_FABLE_MODEL \
        ANTHROPIC_DEFAULT_OPUS_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL CLAUDE_CONFIG_DIR
    export HOME="$FX/home"
}

# guard。HOME が一時ディレクトリで、~/.cam/bin の起動用コマンドが全部偽物で、claude と date が偽物を指すことを確かめる
guard() {
    local f
    case "$HOME" in "$FX"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME" >&2; exit 2 ;; esac
    [[ "$(command -v claude)" == "$FX/fakebin/claude" ]] || { echo "中断: claude が偽物を指していない" >&2; exit 2; }
    [[ "$(command -v date)" == "$FX/fakebin/date" ]] || { echo "中断: date が偽物を指していない" >&2; exit 2; }
    for f in "$HOME/.cam/bin"/*; do
        grep -qx "$MARK" "$f" || { echo "中断: 偽物ではない起動用コマンドがある: $f" >&2; exit 2; }
    done
}

# cmd <名前> [default]。起動用コマンド（呼ばれたら名前と引数を出すだけ）を置く。default 以外はプロファイルも作る
cmd() {
    printf '#!/bin/sh\n%s\necho "launched %s $*"\n' "$MARK" "$1" >"$HOME/.cam/bin/$1"
    chmod +x "$HOME/.cam/bin/$1"
    [[ "${2:-}" == default ]] || mkdir -p "$HOME/.cam/profiles/$1"
}
uuid_of() { printf '%08x-0000-4000-8000-000000000000' "$(cksum <<<"$1" | cut -d' ' -f1)"; }
# login <名前> <.claude.json の置き場>。ログインしたアカウントの .claude.json を置く
login() {
    printf '{"oauthAccount":{"emailAddress":"%s@example.com","organizationUuid":"%s","accountUuid":"%s"},"numStartups":3}\n' \
        "$1" "$ORG" "$(uuid_of "$1")" >"$2"
}
# key <名前> <有効期限までの秒（負なら切れている）>
key() {
    printf '{"claudeAiOauth":{"accessToken":"at-%s","refreshToken":"rt","expiresAt":%s,"refreshTokenExpiresAt":%s}}\n' \
        "$1" "$(((FIXED_NOW + $2) * 1000))" "$(((FIXED_NOW + 86400) * 1000))" >"$FX/kc/$1"
}
# api <名前> <状態コード> [5h 7d [Fable]]。5h と 7d は小数のまま本文に入れる
api() {
    local fable=""
    if [[ $2 != 200 ]]; then printf '{"error":"x"}\n%s' "$2" >"$FX/api/$1"; return 0; fi
    [[ -n "${5:-}" ]] && fable=",\"limits\":[{\"kind\":\"weekly_scoped\",\"percent_precise\":$5,\"resets_at\":\"2026-12-08T11:59:59.000000+00:00\",\"scope\":{\"model\":{\"display_name\":\"Fable\"}}}]"
    printf '%s\n200' "{\"five_hour\":{\"utilization\":$3,\"resets_at\":\"2026-12-02T16:00:00.123456+00:00\"},\"seven_day\":{\"utilization\":$4,\"resets_at\":\"2026-12-08T11:59:59.000000+00:00\"}$fable}" >"$FX/api/$1"
}
# cache <名前> <5h> <7d> <取った時刻の何秒前> [Fable]。前回取れた使用率の控え
cache() {
    mkdir -p "$HOME/.cam/usage-cache"
    echo "$2 $3 $((FIXED_NOW + 1800)) $((FIXED_NOW + 500000)) $((FIXED_NOW - $4)) ${5:--} 0" >"$HOME/.cam/usage-cache/$1"
}
pick() {  # pick <名前> <モデル>。/model の保存の控え
    local scope
    scope=$(printf %s "$(uuid_of "$1")" | shasum -a 256 | cut -c1-12)
    mkdir -p "$HOME/.cam/profiles/$1/cache/model-catalog"
    printf '{"version":1,"catalog":{"state":{"id":"cc","model":"%s","selection_source":"user_setting"}}}\n' "$2" \
        >"$HOME/.cam/profiles/$1/cache/model-catalog/$ORG-$scope-cc.json"
}

# scene <名前>。偽の HOME、Keychain、API をそのシーンの形に作り直す
#   mixed     小数の使用率、limited（429）、notoken、expired（控えあり・なし）、cached、error、--default のコマンド
#   badjson   壊れた .claude.json、空の .claude.json、無い .claude.json、値が2つの .claude.json、メールが文字列でないもの、
#             メールに改行と US を含むもの、組織の既定モデル、配列の ~/.claude.json
#   settings  settings.json の model、env.ANTHROPIC_MODEL、agent だけ、remote-settings、managed、作業フォルダの settings、/model の保存
#   limit     全部が上限（cam auto は起動せずに終わる）
#   fallback  保護枠を使う候補しか無く、期限切れのコマンドがある（cam auto と --refresh が更新を試す）
#   fresh     60秒以内の控え（issue #51）。aa は30秒前の控えが API と違う値、bb は90秒前の控え、cc は10秒前の控えで Keychain が無い
scene() {
    rm -rf "$HOME" "$FX/kc" "$FX/api" "$FX/work/.claude" "$FX/claude_calls" "$CAM_TEST_MANAGED_SETTINGS"
    mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles" "$HOME/.claude/projects/p" "$FX/kc" "$FX/api"
    : >"$FX/ps"
    case "$1" in
        mixed)
            cmd aa; login aa "$HOME/.cam/profiles/aa/.claude.json"; key aa 3600; api aa 200 12.5 33.33 45.6
            cmd bb; login bb "$HOME/.cam/profiles/bb/.claude.json"; key bb 3600; api bb 429; cache bb 7.25 20.5 600 10.0
            cmd cc; login cc "$HOME/.cam/profiles/cc/.claude.json"; key cc -60; api cc 200 1 1; cache cc 3.5 4.75 1200
            cmd dd; login dd "$HOME/.cam/profiles/dd/.claude.json"; key dd -60; api dd 200 1 1
            cmd ee; login ee "$HOME/.cam/profiles/ee/.claude.json"; api ee 200 1 1
            cmd ff; login ff "$HOME/.cam/profiles/ff/.claude.json"; key ff 3600; api ff 500
            cmd gg; login gg "$HOME/.cam/profiles/gg/.claude.json"; key gg 3600; api gg 500; cache gg 99.5 10 30000
            cmd main default; login main "$HOME/.claude.json"; key main 3600; api main 200 50.0 60.123
            ;;
        badjson)
            cmd aa; printf '{"oauthAccount":' >"$HOME/.cam/profiles/aa/.claude.json"; key aa 3600; api aa 200 10 10
            cmd bb; : >"$HOME/.cam/profiles/bb/.claude.json"; key bb 3600; api bb 200 20 20
            cmd cc; key cc 3600; api cc 200 30 30
            cmd dd; printf '{"oauthAccount":{"emailAddress":42,"organizationUuid":"%s","accountUuid":"x"}}\n' "$ORG" \
                >"$HOME/.cam/profiles/dd/.claude.json"; key dd 3600; api dd 200 40 40
            cmd ee; printf '{"oauthAccount":{"emailAddress":"ee@example.com"},"orgModelDefaultCache":{"m":"x"}}\n' \
                >"$HOME/.cam/profiles/ee/.claude.json"; key ee 3600; api ee 200 50 50
            cmd ff; printf '{"a":1}\n{"b":2}\n' >"$HOME/.cam/profiles/ff/.claude.json"; key ff 3600; api ff 200 60 60
            cmd gg; printf '{"oauthAccount":{"emailAddress":"g1\\ng2\\u001fg3"}}\n' >"$HOME/.cam/profiles/gg/.claude.json"
            key gg 3600; api gg 200 65 65
            cmd main default; printf '[1,2]\n' >"$HOME/.claude.json"; key main 3600; api main 200 70 70
            ;;
        settings)
            local n
            for n in aa bb cc dd ee ff; do cmd $n; login $n "$HOME/.cam/profiles/$n/.claude.json"; key $n 3600; done
            cmd main default; login main "$HOME/.claude.json"; key main 3600
            api aa 200 10 10 100; api bb 200 20 20 5; api cc 200 30 30 5; api dd 200 40 40 5
            api ee 200 50 50 100; api ff 200 60 60 5; api main 200 70 70 5
            printf '{"model":"opus"}\n' >"$HOME/.cam/profiles/aa/settings.json"
            printf '{"env":{"ANTHROPIC_MODEL":"sonnet"},"model":"fable"}\n' >"$HOME/.cam/profiles/bb/settings.json"
            printf '{"agent":"x"}\n' >"$HOME/.cam/profiles/cc/settings.json"
            printf '{"model":"Fable[1m]"}\n' >"$HOME/.cam/profiles/dd/remote-settings.json"
            pick ee opus; pick ff fable
            printf '{"model":"haiku"}\n' >"$HOME/.claude/settings.json"
            printf '[1]\n' >"$HOME/.cam/profiles/ff/settings.json"
            ;;
        settings_cwd)
            scene settings
            mkdir -p "$FX/work/.claude"
            printf '{"model":"claude-opus-4-1"}\n' >"$FX/work/.claude/settings.json"
            printf '{"env":{"ANTHROPIC_MODEL":"fable"}}\n' >"$FX/work/.claude/settings.local.json"
            ;;
        managed)
            scene settings
            printf '{"model":"sonnet","env":{"ANTHROPIC_MODEL":""}}\n' >"$CAM_TEST_MANAGED_SETTINGS"
            ;;
        limit)
            cmd aa; login aa "$HOME/.cam/profiles/aa/.claude.json"; key aa 3600; api aa 200 100.0 50
            cmd bb; login bb "$HOME/.cam/profiles/bb/.claude.json"; key bb 3600; api bb 200 20 100
            ;;
        fallback)
            cmd aa; login aa "$HOME/.cam/profiles/aa/.claude.json"; key aa 3600; api aa 200 10 97.5
            cmd bb; login bb "$HOME/.cam/profiles/bb/.claude.json"; key bb -60; api bb 200 5 5; cache bb 5 5 99999
            ;;
        fresh)
            cmd aa; login aa "$HOME/.cam/profiles/aa/.claude.json"; key aa 3600; api aa 200 80 80; cache aa 12.5 20 30
            cmd bb; login bb "$HOME/.cam/profiles/bb/.claude.json"; key bb 3600; api bb 200 40 40; cache bb 5 5 90
            cmd cc; login cc "$HOME/.cam/profiles/cc/.claude.json"; api cc 200 1 1; cache cc 30 30 10
            ;;
        *) echo "中断: 知らないシーン: $1" >&2; exit 2 ;;
    esac
}
