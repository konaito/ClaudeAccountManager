#!/bin/bash
# formal/sync の共通部分。偽の HOME を作り、本物に触る経路（PATH の claude・security、Keychain、API、ps）をふさぐ。
# source して使う。cam は書き換えない。
SYNC_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$SYNC_DIR/../.." && pwd)
# 変異試験（mutants.sh）のときだけ、壊した写しを CAM49_CAM で渡す
CAM="${CAM49_CAM:-$ROOT/cam}"
# 検査の対象の cam の sha256。並行する子が worktree の cam を書き換えたら、検査の対象が変わるので中断する
# 00d59a1 の cam は a2ff1e98…5df0。main（ad51836、#47 と #63）を取り込んだ後の cam は 642d8dec…e6b4。PR #74 の後は 4b3530fc…64ca。
# PR #74 の後の main に #72（#54 #55 #56 #60）を重ねた cam は 5e32292f…6c43。それに #50 の整理を重ねた cam（7381f8d）は e3b3eb4c…7877。
# それに #77 の直し（解放の名前の変更と、sync_lock_stale の pid の読み直し）を重ねた cam は d92a9eed…ee5d。
# それに #51（PR #83、60秒以内の使用率の控え）と #82（台帳を jq なしで読む、sync_plan と trust のサブシェルを減らす）を重ねた cam は ffcf21d7…caca6。
# それに cam auto のセッションの名前（session_args。同期の部分は変えていない）を重ねた cam（7106bbb）は 59f14c72…b887。
# PR #90 の側: それに #70（一番上がホームなら起動したフォルダを書く）を重ねた cam は 4b677b35…b5b4。
# それに #84（起動用コマンドの前段を cam sync <名前> --trust の1回にする）を重ねた cam（87d8441）は 47b19969…6af2。
# main の側: 7106bbb に #64〜#68 の直し（形の違う projects・githubRepoPaths、null の値、初回の控え、.cam-replaced、相対リンク、
# ロックの trap）を重ねた cam（d5507de）は 44c3beb6…3ca8。main 側で #40（cam re の権限の指定の重なり）と
# #61（choose_of の保護枠。同期の部分は変えていない）を重ねた cam（1414926）は 7467b59b…7156。その2つを merge した cam（360f2c5）は 0acffed9…c5f4。
# PR #90 の側（87d8441）に main（360f2c5）を merge した cam（235d02e）は 03ce9ae8…bf99。
# それに #92（RUNTIME_DIRS に themes と output-styles を足す）を重ねた cam（4a7a7a4）は f1122457…401a1。この値で流したのは s15.sh と links.sh だけ。
# それに #94（CamBar の更新の対象、ログインの期限切れ。同期の部分は変えていない）を重ねた cam は b6d332f8…c3fb。
# それに #95（setup-token。起動用コマンドの形を変えた。同期の部分は変えていない）を重ねた cam は 03ea7da5…9adf。
# それに #101（cam auto の前段を並べた。.claude.json の1ファイルの書き込みを jq 1回にした（sync_claude_json_file））を重ねた cam は 81c2b59f…e94e。
# 今の値は、それに #107（statusline の控えの読み方。同期の部分は変えていない）を重ねた cam のもの。この値で流したのは s15.sh だけ。
# cam を直したら、流し直す前にここを直す
CAM_SHA_EXPECTED=06de8b5ede81baa8c7b7f66ad3e114d003273ec520f59f43967cedf185728954
ART="${CAM49_ART:-/Users/konaito/Documents/cam/artifacts/issue-49/sync}"
# 本物の HOME。最初に source した時点の値を子プロセスへ引き継ぐ
export CAM49_REAL_HOME="${CAM49_REAL_HOME:-$HOME}"

abort() { echo "中断: $*" >&2; exit 2; }

check_cam_sha() {
    local s
    s=$(shasum -a 256 "$CAM" | cut -d' ' -f1)
    [[ "$s" == "$CAM_SHA_EXPECTED" ]] || abort "cam の中身が CAM_SHA_EXPECTED と違う（${s}）"
}

# new_home [<HOME にするパスの形>]。$T（一時ディレクトリ、物理パス）と HOME を作る。
# 形を "logical" にすると、HOME を /var/folders/...（/private/var へのリンクを含むパス）のまま渡す。
new_home() {
    local form="${1:-physical}" tmproot
    T=$(mktemp -d)
    [[ "$form" == logical ]] || T=$(cd "$T" && pwd -P)
    export HOME="$T/home"
    mkdir -p "$HOME/.claude" "$HOME/.cam/profiles" "$T/fakebin"
    tmproot=$(cd "${TMPDIR:-/tmp}" && pwd -P)
    local phys
    phys=$(cd "$T" && pwd -P)
    [[ "$HOME" != "$CAM49_REAL_HOME" && "$phys" == "$tmproot"/* ]] || abort "HOME が一時ディレクトリではない: $HOME"
    for c in claude security; do
        printf '#!/bin/sh\n# cam49-fake-%s\necho "$0 $*" >>"%s/fake-calls"\nexit 44\n' "$c" "$T" >"$T/fakebin/$c"
        chmod +x "$T/fakebin/$c"
    done
    local jqdir
    jqdir=$(dirname "$(command -v jq)")
    export PATH="$T/fakebin:$jqdir:/usr/bin:/bin:/usr/sbin:/sbin"
    case ":$PATH:" in *":$CAM49_REAL_HOME/.cam/bin:"*) abort "PATH に本物の ~/.cam/bin が残っている" ;; esac
    [[ "$(command -v claude)" == "$T/fakebin/claude" ]] || abort "claude が偽物を指していない: $(command -v claude)"
    [[ "$(command -v security)" == "$T/fakebin/security" ]] || abort "security が偽物を指していない"
    export CAM_TEST_KEYCHAIN="$T/keychain-none"
    export CAM_TEST_USAGE="$T/usage-none"
    export CAM_TEST_API="$T/api-none"
    export CAM_TEST_PS="$T/ps-none"
    export CAM_TEST_MANAGED_SETTINGS="$T/managed-none.json"
    unset CLAUDE_CONFIG_DIR
}

# cam の関数を、いまの HOME で読み込む（末尾の case より前だけ）。サブシェルの中で呼ぶこと
source_cam() {
    # /bin/bash 3.2 は source <(...) を読めないので、一時ファイルに切り出してから読む
    # sweep.sh が切り出した写しがあればそれを読む（ケースごとに切り出すと遅い）
    local fn="${CAM49_FUNCS:-}"
    if [[ -z "$fn" || ! -f "$fn" ]]; then
        fn=$(mktemp "${TMPDIR:-/tmp}/cam49-funcs.XXXXXX")
        sed '/^case "\${1:-}" in$/,$d' "$CAM" >"$fn"
    fi
    # shellcheck disable=SC1090
    source "$fn"
    [[ "$fn" == "${CAM49_FUNCS:-}" ]] || rm -f "$fn"
    set +e
    [[ "$MASTER_JSON" == "$HOME/.claude.json" && "$HOME" != "$CAM49_REAL_HOME" ]] || abort "source した cam が偽 HOME を見ていない: $MASTER_JSON"
}

# 偽 HOME の下のファイルとリンクの、パス・inode・変更時刻・権限・中身の一覧。フォルダは数えない
# （同期のロックの mkdir・rmdir で ~/.cam の変更時刻は毎回変わるため）
snapshot() {
    local root="${1:-$HOME}"
    # stat と shasum をまとめて1回ずつ起動する（ファイルごとに起動すると遅い）
    (cd "$root" && {
        find . \( -type f -o -type l \) ! -path './.cam/.sync.lock*' -exec stat -f '%N %Sp %i %Fm %Y' {} + | awk '{print $1, "S", $0}'
        find . -type f ! -path './.cam/.sync.lock*' -exec shasum -a 256 {} + | awk '{print $2, "H", substr($1, 1, 16)}'
    } | sort)
}

# cam の SHARED_CONFIG_KEYS（JSON の配列）
shared_keys() {
    [[ -n "${CAM49_KEYS:-}" ]] && { printf '%s' "$CAM49_KEYS"; return; }
    ( source_cam; printf '%s' "$SHARED_CONFIG_KEYS" | jq -c . )
}
