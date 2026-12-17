#!/bin/bash
# この作業ツリーの cam を、fixture.sh のシーンの偽の HOME で1回走らせ、コマンド、標準出力、標準エラー、終了コード、
# 走った後の偽の HOME のファイル一覧、偽の claude が呼ばれた記録を証拠のディレクトリに残す。
# 使い方: drive.sh <シーン> [環境変数=値 ...] -- <cam の引数...>
#   例: drive.sh mixed -- usage --json
#       drive.sh settings ANTHROPIC_MODEL=fable -- auto
#   証拠のディレクトリは DRIVE_OUT で替えられる（既定は本体の checkout の artifacts/verify-cam/drive-<時刻>-<シーン>）。
#   終了コードは cam の終了コード。中断は 2（そのときは証拠を残さない）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../../.." && pwd)"
MAIN="$(cd "$(git -C "$REPO" rev-parse --git-common-dir)/.." && pwd)"
[[ $# -ge 2 ]] || { sed -n '4,7p' "$0" >&2; exit 2; }
SC="$1"; shift
envs=()
while [[ $# -gt 0 && "$1" != -- ]]; do envs+=("$1"); shift; done
[[ "${1:-}" == -- ]] || { echo "中断: -- の後に cam の引数を書く" >&2; exit 2; }
shift
if [[ -n "${DRIVE_OUT:-}" ]]; then
    OUT="$DRIVE_OUT"
else
    # 同じ秒に続けて走らせると名前が重なり、前の証拠を上書きするので、重なったら -2、-3 と番号を付ける
    mkdir -p "$MAIN/artifacts/verify-cam"
    OUT="$MAIN/artifacts/verify-cam/drive-$(/bin/date +%Y%m%d-%H%M%S)-$SC"
    if ! mkdir "$OUT" 2>/dev/null; then
        n=2
        until mkdir "$OUT-$n" 2>/dev/null; do n=$((n + 1)); done
        OUT="$OUT-$n"
    fi
fi
FX=$(mktemp -d); trap 'rm -rf "$FX"' EXIT
FX=$(cd "$FX" && pwd -P)
. "$HERE/fixture.sh"
fx_init
scene "$SC"
guard
cd "$FX/work" || exit 2
mkdir -p "$OUT"
{
    echo "cam: $REPO/cam（$(git -C "$REPO" rev-parse --short HEAD)$(git -C "$REPO" diff --quiet -- cam || echo '＋未コミットの変更')）"
    echo "シーン: $SC  時刻: ${FIXED_NOW}（偽の date）  HOME: 一時ディレクトリ"
    echo "コマンド: ${envs[*]+${envs[*]} }cam $*"
} >"$OUT/command.txt"
env ${envs[@]+"${envs[@]}"} "$REPO/cam" "$@" >"$OUT/stdout.txt" 2>"$OUT/stderr.txt" </dev/null
rc=$?
echo "$rc" >"$OUT/exit_code.txt"
(cd "$HOME" && find . \( -type f -o -type l \) | LC_ALL=C sort) >"$OUT/home_files.txt"
cat "$FX/claude_calls" >"$OUT/claude_calls.txt" 2>/dev/null || : >"$OUT/claude_calls.txt"
cat "$FX/security_calls" >"$OUT/security_calls.txt" 2>/dev/null || : >"$OUT/security_calls.txt"
cat "$OUT/command.txt"
echo "---- stdout"; cat "$OUT/stdout.txt"
echo "---- stderr"; cat "$OUT/stderr.txt"
echo "---- exit $rc  証拠: $OUT"
exit "$rc"
