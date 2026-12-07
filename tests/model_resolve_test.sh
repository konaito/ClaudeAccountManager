#!/bin/bash
# 起動するモデルで Fable の週枠を見るかを決める回帰テスト（issue #43）。
# HOME と作業フォルダを一時ディレクトリに替え、使用率は CAM_TEST_USAGE で渡すので、本物の設定・API には触らない。
# settings.json の model、/model の保存（cache/model-catalog の控え）、ANTHROPIC_MODEL、--resume の会話記録を置いて、
# cam auto が起動するコマンドと、cam usage・cam auto が出すモデルの行を見る。
# 使い方: tests/model_resolve_test.sh   （失敗があれば終了コード 1）
set -u
CAM="$(cd "$(dirname "$0")/.." && pwd)/cam"
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
export CAM_TEST_MANAGED_SETTINGS="$tmp/managed-settings.json"
unset ANTHROPIC_MODEL ANTHROPIC_DEFAULT_MODEL ANTHROPIC_DEFAULT_FABLE_MODEL ANTHROPIC_DEFAULT_OPUS_MODEL \
    ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL
MARK='# cam-test-fake-launcher'
mkdir -p "$tmp/fakebin" "$tmp/work"
printf '#!/bin/sh\n# cam-test-fake-claude\necho x >>"%s"\n' "$tmp/claude_calls" >"$tmp/fakebin/claude"
chmod +x "$tmp/fakebin/claude"
# cam auto は新しいセッションに --session-id と --name を足す（tests/auto_name_test.sh）。出力が決まるよう uuidgen を偽物にする
printf '#!/bin/sh\necho 00000000-0000-4000-8000-000000000000\n' >"$tmp/fakebin/uuidgen"
chmod +x "$tmp/fakebin/uuidgen"
N="--session-id 00000000-0000-4000-8000-000000000000 --name work-00000000"
export PATH="$tmp/fakebin:$PATH"
cd "$tmp/work" || exit 2

T2332=1796221920        # 2026-12-02 23:32 JST
R7=1796731199           # 2026-12-08 20:59 JST
ORG=d14a3821-0000-4000-8000-000000000000
# ceo は5時間枠も全モデルの週枠も cto より空いているが、Fable の週枠が 100%。
# Fable の週枠を見れば cto、見なければ ceo を選ぶ
ROWS=("ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 100.0 $R7"
      "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7")

# setup <名前...>。プロファイルと偽物の起動用コマンドを作る。アカウントの UUID は名前から作る
setup() {
    local n
    rm -rf "$HOME" "$tmp/work/.claude"
    mkdir -p "$HOME/.cam/bin" "$HOME/.claude/projects/p"
    for n in "$@"; do
        printf '#!/bin/sh\n%s\necho "%s" "$@"\n' "$MARK" "$n" >"$HOME/.cam/bin/$n"
        chmod +x "$HOME/.cam/bin/$n"
        mkdir -p "$HOME/.cam/profiles/$n/cache/model-catalog"
        printf '{"oauthAccount":{"organizationUuid":"%s","accountUuid":"%s"}}\n' "$ORG" "$(uuid_of "$n")" \
            >"$HOME/.cam/profiles/$n/.claude.json"
    done
}
uuid_of() { printf '%08x-0000-4000-8000-000000000000' "$(cksum <<<"$1" | cut -d' ' -f1)"; }
# pick <名前> <モデル> [<selection_source>]。/model の保存の控えを置く（Claude Code 2.1.334 と同じファイル名）
pick() {
    local scope
    scope=$(printf %s "$(uuid_of "$1")" | shasum -a 256 | cut -c1-12)
    printf '{"version":1,"catalog":{"state":{"id":"cc","model":"%s","selection_source":"%s"}}}\n' "$2" "${3:-user_setting}" \
        >"$HOME/.cam/profiles/$1/cache/model-catalog/$ORG-$scope-cc.json"
}
# user_model <名前> <モデル>。プロファイルの settings.json に model を書く
user_model() { printf '{"model":"%s"}\n' "$2" >"$HOME/.cam/profiles/$1/settings.json"; }
check() {  # check <説明> <実際の値> <期待する値>
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "     want: $3"; echo "     got:  $2"; fail=1; fi
}
# auto [cam auto の引数...]。起動したコマンドと引数、終了コードを1行で返す。標準エラーは $tmp/err
auto() {
    local f got
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ "$(command -v claude)" == "$tmp/fakebin/claude" ]] || { echo "中断: claude が偽物を指していない"; exit 2; }
    for f in "$HOME/.cam/bin"/*; do
        [[ -x "$f" ]] && grep -qx "$MARK" "$f" || { echo "中断: 偽物ではないコマンドがある: $f"; exit 2; }
    done
    printf '%s\n' "${ROWS[@]}" >"$tmp/rows"
    got=$(CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW=$T2332 "$CAM" auto "$@" 2>"$tmp/err"; echo "exit=$?")
    echo "${got//$'\n'/ }"
}
usage() {
    printf '%s\n' "${ROWS[@]}" >"$tmp/rows"
    CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW=$T2332 "$CAM" usage "$@"
}

# 1. settings.json の model が opus なら Fable の週枠を見ないので、Fable 100% の ceo も選べる
setup ceo cto
user_model ceo opus; user_model cto opus
check "settings.json が opus なら Fable 100% のコマンドも選ぶ" "$(auto)" "ceo $N exit=0"
check "cam auto がモデルと出所を1行出す" "$(grep -c '^cam: モデル: opus（settings.json）' "$tmp/err")" "1"
check "cam usage も opus なら Fable 100% のコマンドを選ぶ" "$(usage | grep '^cam auto:')" "cam auto: ceo"
check "cam usage がモデルと出所を1行出す" "$(usage | grep -c '^モデル: opus（settings.json）。Fable の週枠は見ない')" "1"

# 2. settings.json の model が fable なら Fable の週枠を見て、Fable 100% の ceo を外す
user_model ceo fable; user_model cto fable
check "settings.json が fable なら Fable 100% のコマンドを外す" "$(auto)" "cto $N exit=0"
check "cam usage も fable なら外す" "$(usage | grep '^cam auto:')" "cam auto: cto"

# 3. 決まらないとき（settings に model が無く、/model の保存の控えも無い）は今までどおり Fable の週枠を見る
setup ceo cto
check "モデルが決まらなければ Fable の週枠を見る" "$(auto)" "cto $N exit=0"
check "決まらないときもそう出す" "$(usage | grep -c '^モデル: 決まらない（/model の保存の控えが無い）。Fable の週枠も見る')" "1"

# 4. /model の保存（アカウントごと）。ceo は Opus を保存、cto は Fable を保存
setup ceo cto
pick ceo claude-opus-5-5; pick cto claude-fable-5-2
check "/model で Opus を保存したアカウントは Fable の週枠を見ない" "$(auto)" "ceo $N exit=0"
check "アカウントごとにモデルが違えば並べて出す" \
    "$(usage | grep '^モデル:')" \
    "モデル: ceo は claude-opus-5-5（/model の保存）、cto は claude-fable-5-2（/model の保存）。Fable の週枠を見るのは cto"
pick ceo claude-fable-5-2
check "/model で Fable を保存したアカウントは Fable の週枠を見る" "$(auto)" "cto $N exit=0"
# 選んだのがサーバーの既定（global_default）なら、/model の保存は無く Claude Code の既定で動く
pick ceo claude-opus-5-5 global_default
check "保存が無ければ Claude Code の既定（Fable ではない）" "$(auto)" "ceo $N exit=0"
check "Claude Code の既定と出す" "$(grep -c '^cam: モデル: default（Claude Code の既定）' "$tmp/err")" "1"

# 5. 優先順。settings.json の model は /model の保存より先、--model と ANTHROPIC_MODEL はそれより先
setup ceo cto
pick ceo claude-fable-5-2; pick cto claude-fable-5-2
user_model ceo opus; user_model cto opus
check "settings.json の model は /model の保存より先" "$(auto)" "ceo $N exit=0"
mkdir -p "$tmp/work/.claude"
printf '{"model":"fable"}\n' >"$tmp/work/.claude/settings.json"
check "フォルダの .claude/settings.json はユーザーの settings.json より先" "$(auto)" "cto $N exit=0"
printf '{"model":"opus"}\n' >"$tmp/work/.claude/settings.local.json"
check ".claude/settings.local.json は .claude/settings.json より先" "$(auto)" "ceo $N exit=0"
check "ANTHROPIC_MODEL は settings より先" "$(ANTHROPIC_MODEL=claude-fable-5-2 auto)" "cto $N exit=0"
check "--model は ANTHROPIC_MODEL より先" "$(ANTHROPIC_MODEL=claude-fable-5-2 auto --model opus)" "ceo $N --model opus exit=0"
rm -rf "$tmp/work/.claude"
# --model default は settings を飛ばして /model の保存から見る
check "--model default は /model の保存を見る" "$(auto --model default)" "cto $N --model default exit=0"
# --agent は、エージェントの定義の model が先に効くので決めない
check "--agent があれば決めない" "$(auto --agent foo)" "cto $N --agent foo exit=0"

# 6. --resume は、会話の最後の応答のモデルに戻る（--model と ANTHROPIC_MODEL が無いとき）
setup ceo cto
user_model ceo opus; user_model cto opus
sid=11111111-2222-4333-8444-555555555555
{
    echo '{"type":"assistant","message":{"model":"claude-opus-5-5","content":[]}}'
    echo '{"type":"assistant","message":{"model":"claude-fable-5-2","content":[]}}'
    echo '{"type":"assistant","message":{"model":"<synthetic>","content":[]}}'
} >"$HOME/.claude/projects/p/$sid.jsonl"
check "Fable で終わった会話を再開するなら Fable の週枠を見る" "$(auto --resume "$sid")" "cto --resume $sid exit=0"
check "再開する会話のモデルと出す" "$(grep -c '^cam: モデル: claude-fable-5-2（再開する会話）' "$tmp/err")" "1"
check "--resume でも --model があればそちら" "$(auto --resume "$sid" --model opus)" "ceo --resume $sid --model opus exit=0"
echo '{"type":"assistant","message":{"model":"claude-opus-5-5","content":[]}}' >>"$HOME/.claude/projects/p/$sid.jsonl"
check "Opus で終わった会話を再開するなら見ない" "$(auto --resume "$sid")" "ceo --resume $sid exit=0"
check "再開する会話を選ばない --resume は決めない" "$(auto --resume)" "cto --resume exit=0"
check "-c は決めない" "$(auto -c)" "cto -c exit=0"

# 7. --json にアカウントごとのモデルを出す
setup ceo cto
pick ceo claude-opus-5-5
check "--json にモデルと出所と Fable の週枠を見るかを出す" \
    "$(usage --json | jq -c '[.accounts[] | [.name, .model, .model_source, .watches_fable]]')" \
    '[["ceo","claude-opus-5-5","/model の保存",false],["cto",null,"/model の保存の控えが無い",true]]'

# 8. settings の model・env.ANTHROPIC_MODEL・agent のどれかが空でも、列がずれない（issue #62）。
# 前は3つを IFS=$'\t' で読んでいたので、空の列が詰まり、agent の有無の「1」をモデルとして読んでいた
ceo_model() { usage --json | jq -c '.accounts[] | select(.name == "ceo") | [.model, .model_source, .watches_fable]'; }
setup ceo cto
printf '{"agent":"x"}\n' >"$HOME/.cam/profiles/ceo/settings.json"
check "agent だけの settings.json ではモデルを決めない" "$(ceo_model)" '[null,"settings.json に agent がある",true]'
printf '{"env":{"ANTHROPIC_MODEL":"opus"},"agent":"y"}\n' >"$HOME/.cam/profiles/ceo/settings.json"
check "env.ANTHROPIC_MODEL と agent の settings.json は env のモデル" "$(ceo_model)" '["opus","settings.json の env",false]'
printf '{"env":{"ANTHROPIC_MODEL":"opus"}}\n' >"$HOME/.cam/profiles/ceo/settings.json"
mkdir -p "$tmp/work/.claude"
printf '{"model":"fable"}\n' >"$tmp/work/.claude/settings.json"
check "env.ANTHROPIC_MODEL はほかのファイルの model より先" "$(ceo_model)" '["opus","settings.json の env",false]'
rm -rf "$tmp/work/.claude"

# 9. 別名の環境変数が自分を指しても終わる（issue #59）。前は watches_fable が自分を呼び続けて終わらなかった。
# 終わらなかったときに試験ごと止まらないよう、10秒で打ち切る（プロセスグループごと kill -9。終了コード 142）
in10() { perl -e 'my $c = fork; if (!$c) { setpgrp(0, 0); exec @ARGV } $SIG{ALRM} = sub { kill 9, -$c; exit 142 }; alarm 10; waitpid($c, 0); exit($? >> 8)' "$@"; }
setup ceo cto
user_model ceo opus; user_model cto opus
printf '%s\n' "${ROWS[@]}" >"$tmp/rows"
alias_watch() {  # alias_watch <環境変数=値...>。ceo の watches_fable と終了コードを出す
    local out rc
    out=$(export "$@" CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW=$T2332; in10 "$CAM" usage --json 2>/dev/null)
    rc=$?
    echo "$(jq -c '.accounts[] | select(.name == "ceo") | .watches_fable' <<<"$out" 2>/dev/null) rc=$rc"
}
check "ANTHROPIC_DEFAULT_OPUS_MODEL=opus でも終わり、決まらないので Fable の週枠を見る" \
    "$(alias_watch ANTHROPIC_DEFAULT_OPUS_MODEL=opus)" "true rc=0"
check "ANTHROPIC_DEFAULT_OPUS_MODEL='Opus[1m]' でも終わる" \
    "$(alias_watch 'ANTHROPIC_DEFAULT_OPUS_MODEL=Opus[1m]')" "true rc=0"
check "opus と sonnet が互いを指しても終わる" \
    "$(alias_watch ANTHROPIC_DEFAULT_OPUS_MODEL=sonnet ANTHROPIC_DEFAULT_SONNET_MODEL=opus)" "true rc=0"
check "循環しない読み替えは前と同じ（opus → sonnet、sonnet は未設定なので見ない）" \
    "$(alias_watch ANTHROPIC_DEFAULT_OPUS_MODEL=sonnet)" "false rc=0"
check "循環しない読み替えは前と同じ（opus → sonnet → fable なので見る）" \
    "$(alias_watch ANTHROPIC_DEFAULT_OPUS_MODEL=sonnet ANTHROPIC_DEFAULT_SONNET_MODEL=claude-fable-5-2)" "true rc=0"
got=$(ANTHROPIC_DEFAULT_OPUS_MODEL=opus CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW=$T2332 in10 "$CAM" auto 2>"$tmp/err"; echo "exit=$?")
check "cam auto も ANTHROPIC_DEFAULT_OPUS_MODEL=opus で終わり、Fable の週枠を見て cto を選ぶ" "${got//$'\n'/ }" "cto $N exit=0"

[[ ! -e "$tmp/claude_calls" ]] || { echo "FAIL claude を走らせた"; fail=1; }
exit $fail
