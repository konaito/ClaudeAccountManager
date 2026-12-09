#!/bin/bash
# cam auto の選び方の回帰テスト（issue #14）。API と Keychain は使わない。
# 使い方: tests/auto_choice_test.sh   （失敗があれば終了コード 1）
set -u
CAM="$(cd "$(dirname "$0")/.." && pwd)/cam"
NOW=1795671753          # 2026-11-26 14:42 JST
fail=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

expect() {  # expect <説明> <期待する "cam auto:" 行> <入力の行...>
    local desc="$1" want="$2"; shift 2
    printf '%s\n' "$@" >"$tmp/rows"
    got=$(CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW=$NOW "$CAM" usage | grep '^cam auto:')
    if [[ "$got" == "$want" ]]; then echo "ok   $desc"; else echo "FAIL $desc"; echo "     want: $want"; echo "     got:  $got"; fail=1; fi
}

# 9時間前の控えの 5h 0% で、上限中の ceo を選ばない（issue #14 の実例）
expect "5時間より前の控えでは選ばない" "cam auto: cto" \
    "ceo cached 0.0 17.0 0 1796126400 1795637731" \
    "cto ok 10.0 10.0 1795678800 1796205600 $NOW"

# 1時間前の控えは、これまでどおり取れた値と同じに扱う
expect "5時間以内の控えは使う" "cam auto: ceo" \
    "ceo cached 0.0 17.0 0 1796126400 $((NOW - 3600))" \
    "cto ok 10.0 10.0 1795678800 1796205600 $NOW"

# 古い控えしか無いときは「判定できない」になる
expect "古い控えだけなら判定できない" "cam auto: （判定できない）" \
    "ceo cached 0.0 17.0 0 1796126400 1795637731"

# ---- 判定できないとき cam auto が起動するコマンド（issue #18） ----
# cam auto は選んだコマンドを exec する。HOME を一時ディレクトリに替え、~/.cam/bin に名前を出すだけの
# 偽物を置く。本物のコマンドを起動しないよう、走らせる前に HOME と偽物を確かめ、違えば中断する。
export HOME="$tmp/home"
MARK="# cam-test-fake"
# 判定できないとき、cam auto は期限切れのコマンドを cam refresh で更新しようとする（issue #29）。
# ここでは Keychain を空のディレクトリ（CAM_TEST_KEYCHAIN）に替えてトークンが無い形にし、更新を飛ばさせる。
# 万一走っても本物に届かないよう、claude は呼ばれた回数を残すだけの偽物を PATH の先頭に置き、
# 動いている claude の一覧（CAM_TEST_PS）も空にする。
export CAM_TEST_KEYCHAIN="$tmp/keychain"
export CAM_TEST_PS="$tmp/ps"
mkdir -p "$CAM_TEST_KEYCHAIN" "$tmp/fakebin"
: >"$CAM_TEST_PS"
printf '#!/bin/sh\n# cam-test-fake-claude\necho x >>"%s"\n' "$tmp/claude_calls" >"$tmp/fakebin/claude"
chmod +x "$tmp/fakebin/claude"
export PATH="$tmp/fakebin:$PATH"
# cam auto は新しいセッションに --session-id と --name を足す（tests/auto_name_test.sh）。出力が決まるよう、
# uuidgen を偽物にし、cam auto は決まったフォルダ（$tmp/w）で走らせる
printf '#!/bin/sh\necho 00000000-0000-4000-8000-000000000000\n' >"$tmp/fakebin/uuidgen"
chmod +x "$tmp/fakebin/uuidgen"
mkdir -p "$tmp/w"
N="--session-id 00000000-0000-4000-8000-000000000000 --name w-00000000"
setup_bin() {  # setup_bin <--default のコマンド（無ければ -）> <名前...>
    local def="$1" n; shift
    rm -rf "$HOME"
    mkdir -p "$HOME/.cam/bin" "$HOME/.cam/profiles"
    for n in "$@"; do
        printf '#!/bin/sh\n%s\necho "%s" "$@"\n' "$MARK" "$n" >"$HOME/.cam/bin/$n"
        chmod +x "$HOME/.cam/bin/$n"
        [[ "$n" == "$def" ]] || mkdir -p "$HOME/.cam/profiles/$n"
    done
}
expect_auto() {  # expect_auto <説明> <今の時刻> <期待する起動先> <入力の行...>。ARGS に cam auto の引数を入れられる
    local desc="$1" now="$2" want="$3" f; shift 3
    local -a args=()
    [[ -n "${ARGS:-}" ]] && read -r -a args <<<"$ARGS"
    case "$HOME" in "$tmp"/*) ;; *) echo "中断: HOME が一時ディレクトリではない: $HOME"; exit 2 ;; esac
    [[ "$(command -v claude)" == "$tmp/fakebin/claude" ]] || { echo "中断: claude が偽物を指していない: $(command -v claude)"; exit 2; }
    for f in "$HOME/.cam/bin"/*; do
        [[ -x "$f" ]] && grep -qx "$MARK" "$f" || { echo "中断: 偽物ではないコマンドがある: $f"; exit 2; }
    done
    printf '%s\n' "$@" >"$tmp/rows"
    got=$(cd "$tmp/w" && CAM_TEST_USAGE="$tmp/rows" CAM_TEST_NOW=$now "$CAM" auto ${args[@]+"${args[@]}"} 2>"$tmp/err"; echo "exit=$?")
    got=${got//$'\n'/ }
    if [[ "$got" == "$want" ]]; then echo "ok   $desc"; else echo "FAIL $desc"; echo "     want: $want"; echo "     got:  $got"; fail=1; fi
}

# 2026-11-28 1:30 の状況（issue #18 の実例）。agent は値が取れて 5h 100%。
# coo・cto・shared は 11/27 03:22〜03:36 の控えしか無く、トークンも期限切れ。値は 01:52 の cam usage から取った。
# ceo の 1:30 の値は記録が無い。issue の「ほかの4アカウントは5時間より前の控えしか無かった」に合わせ、
# coo と同じ時刻の控えで 7d 45%（01:52 の値）と仮置きした。
T0130=1795797000        # 2026-11-28 01:30 JST
setup_bin - agent ceo coo cto shared
expect_auto "判定できないとき上限のアカウントを選ばない（1:30 の実例）" $T0130 "ceo $N exit=0" \
    "agent ok 100.0 81.0 1795798740 1796180340 $T0130" \
    "ceo cached 0.0 45.0 0 1796126340 1795717353 expired" \
    "coo cached 0.0 49.0 0 1796021940 1795717353 expired" \
    "cto cached 0.0 43.0 0 1796205540 1795717353 expired" \
    "shared cached 0 36.0 0 1796011200 1795718198 expired"

# 値の分からないコマンドの中では、控えの5時間枠のリセット時刻を過ぎたものを先に選ぶ
setup_bin - agent ceo coo
expect_auto "判定できないとき5時間枠が戻った控えのコマンドを先に選ぶ" $T0130 "coo $N exit=0" \
    "agent ok 100.0 81.0 1795798740 1796180340 $T0130" \
    "ceo notoken - - 0 0 0" \
    "coo cached 0.0 49.0 0 1796021940 1795717353 expired"

# 5時間以内の控えで上限のコマンドも、値が分かるものとして外す
setup_bin - agent ceo
expect_auto "判定できないとき新しい控えで上限のコマンドも選ばない" $T0130 "ceo $N exit=0" \
    "agent cached 100.0 81.0 1795798740 1796180340 $((T0130 - 600))" \
    "ceo notoken - - 0 0 0"

# 古い控えでも7日枠が 100% のコマンドは後にする（7日枠は5時間では戻らない）
setup_bin - agent ceo coo
expect_auto "判定できないとき古い控えで7日枠が上限のコマンドは後にする" $T0130 "coo $N exit=0" \
    "agent ok 100.0 81.0 1795798740 1796180340 $T0130" \
    "ceo cached 0.0 100.0 0 1796126340 1795717353 expired" \
    "coo cached 0.0 49.0 0 1796021940 1795717353 expired"

# 変わらない場面: 値の分かるコマンドが無いときは、これまでどおり --default、無ければ最初のコマンド
setup_bin ceo agent ceo
expect_auto "判定できないとき控えが無ければ --default のコマンド" $T0130 "ceo $N exit=0" \
    "agent notoken - - 0 0 0" \
    "ceo limited - - 0 0 0"
setup_bin - agent ceo
expect_auto "判定できないとき控えが無ければ最初のコマンド" $T0130 "agent $N exit=0" \
    "agent notoken - - 0 0 0" \
    "ceo limited - - 0 0 0"

# 変わらない場面: 全部が上限と分かっているときは起動しない
setup_bin - agent ceo
expect_auto "全部が上限なら起動しない" $T0130 "exit=1" \
    "agent ok 100.0 81.0 1795798740 1796180340 $T0130" \
    "ceo ok 30.0 100.0 1795798740 1796180340 $T0130"
if grep -q '^cam: 使えるコマンドがありません。いちばん早く戻るのは agent' "$tmp/err"; then
    echo "ok   全部が上限なら戻る時刻を出す"
else
    echo "FAIL 全部が上限なら戻る時刻を出す"; echo "     got:  $(head -1 "$tmp/err")"; fail=1
fi

# ---- Fable の週枠（issue #41） ----
# 行の9列目が Fable の週枠の使用率、10列目がそのリセット時刻。8列目はわけで、無ければ -。
# 2026-12-02 23:32 の実例に近い形。ceo は5時間枠も全モデルの週枠も cto より空いているが、Fable の週枠が 100%
T2332=1796221920        # 2026-12-02 23:32 JST
R7=1796731199           # 2026-12-08 20:59 JST
expect "Fable の週枠だけが 100% のコマンドを選ばない" "cam auto: cto" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 100.0 $R7" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7"

# Fable の週枠の残りが全モデルの週枠の残りより少なければ、そちらを W にする。
# ceo は Fable の週枠の残りが 5% で、保護枠（15%）を割るので通常候補にしない
expect "Fable の週枠の残りが保護枠を割るコマンドは通常候補にしない" "cam auto: cto" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 95.0 $R7" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7"

# Fable の週枠が分からない（9列目が無い、か -）コマンドは、それだけでは外さない
expect "Fable の週枠が分からなければ外さない" "cam auto: ceo" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7"

# Fable の週枠を見るコマンドは、全モデルの週枠と Fable の週枠のそれぞれで保護枠を残せるときだけ通常候補にする（issue #61）。
# Fable で使った量は全モデルの週枠にも数えられるので、どちらの枠も使った後に保護枠を割らないようにする。
# ceo は全モデルの週枠 84%（残り 0.16、リセットは5日後、保護枠 0.15）、Fable の週枠 85%（リセットは1時間後、保護枠 0.00625）。
# Fable の週枠だけで見ると通常候補だが、使った後の全モデルの週枠は 0.14 で保護枠を割る
expect "全モデルの週枠で保護枠を割るなら、Fable の週枠に余裕があっても通常候補にしない" "cam auto: cto" \
    "ceo ok 0.0 84.0 0 $((NOW + 5 * 86400)) $NOW - 85.0 $((NOW + 3600))" \
    "cto ok 80.0 50.0 $((NOW + 3600)) $((NOW + 5 * 86400)) $NOW - 20.0 $((NOW + 5 * 86400))"
# 逆向き。ceo は全モデルの週枠 95%（リセットは1時間後、保護枠 0.00625）で、全モデルの週枠だけで見ると通常候補。
# Fable の週枠は 90%（残り 0.10、リセットは5日後、保護枠 0.15）で、使った後に保護枠を割る
expect "Fable の週枠で保護枠を割るなら、全モデルの週枠に余裕があっても通常候補にしない" "cam auto: cto" \
    "ceo ok 0.0 95.0 0 $((NOW + 3600)) $NOW - 90.0 $((NOW + 5 * 86400))" \
    "cto ok 50.0 81.0 $((NOW + 3600)) $((NOW + 5 * 86400)) $NOW - 20.0 $((NOW + 5 * 86400))"
# 保護枠を使う候補の中では、どの週枠でも新しく保護枠を割らないコマンドを先にする。
# ceo は Fable の週枠がすでに保護枠を割っていて（残り 0.10）、使うと全モデルの週枠（残り 0.16）が新しく保護枠を割る。
# cto は全モデルの週枠がすでに保護枠を割っていて、Fable の週枠は分からない。使っても新しく割る枠は無い
expect "保護枠を使うときは、どの週枠でも新しく保護枠を割らないコマンドを先にする" \
    "cam auto: cto（7日枠の保護枠を残せるコマンドが無いので、保護枠を使う）" \
    "ceo ok 0.0 84.0 0 $((NOW + 5 * 86400)) $NOW - 90.0 $((NOW + 5 * 86400))" \
    "cto ok 10.0 90.0 $((NOW + 3600)) $((NOW + 5 * 86400)) $NOW"

# 全部が Fable の週枠で上限なら起動せず、Fable の週枠のリセットで戻る時刻を出す
setup_bin - ceo cto
expect_auto "全部が Fable の週枠で上限なら起動しない" $T2332 "exit=1" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 100.0 $R7" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 100.0 $((R7 + 3600))"
if grep -q "^cam: 使えるコマンドがありません。いちばん早く戻るのは ceo（12/8 20:59）" "$tmp/err"; then
    echo "ok   Fable の週枠で上限なら Fable のリセットで戻る時刻を出す"
else
    echo "FAIL Fable の週枠で上限なら Fable のリセットで戻る時刻を出す"; echo "     got:  $(head -1 "$tmp/err")"; fail=1
fi

# --model で Fable 以外を指定したときは、Fable の週枠を見ない
ARGS="--model sonnet" expect_auto "--model sonnet なら Fable の週枠を見ない" $T2332 "ceo $N --model sonnet exit=0" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 100.0 $R7" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7"
ARGS="--model=claude-opus-5-5" expect_auto "--model=<Fable 以外> でも Fable の週枠を見ない" $T2332 "ceo $N --model=claude-opus-5-5 exit=0" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 100.0 $R7" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7"
ARGS="--model claude-fable-5-2" expect_auto "--model で Fable を指定したら Fable の週枠を見る" $T2332 "cto $N --model claude-fable-5-2 exit=0" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 100.0 $R7" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7"
ARGS="--model default" expect_auto "--model default で /model の保存の控えが無ければ Fable の週枠を見る" $T2332 "cto $N --model default exit=0" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 100.0 $R7" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7"
ARGS="-p --model" expect_auto "--model の値が無ければ Fable の週枠を見る" $T2332 "cto -p --model exit=0" \
    "ceo ok 10.0 10.0 1796234999 $R7 $T2332 - 100.0 $R7" \
    "cto ok 50.0 50.0 1796234999 $R7 $T2332 - 20.0 $R7"

# 判定できないとき、古い控えで Fable の週枠が 100% のコマンドは後にする
setup_bin - agent ceo coo
expect_auto "判定できないとき古い控えで Fable の週枠が上限のコマンドは後にする" $T0130 "coo $N exit=0" \
    "agent ok 100.0 81.0 1795798740 1796180340 $T0130" \
    "ceo cached 0.0 10.0 0 1796126340 1795717353 expired 100.0 1796126340" \
    "coo cached 0.0 49.0 0 1796021940 1795717353 expired 30.0 1796021940"

# 判定できないときの試験で、トークンが無いので claude は1回も走らない
if [[ ! -e "$tmp/claude_calls" ]]; then
    echo "ok   トークンが無ければ claude を走らせない"
else
    echo "FAIL トークンが無ければ claude を走らせない"; echo "     got:  $(wc -l <"$tmp/claude_calls") 回"; fail=1
fi

exit $fail
