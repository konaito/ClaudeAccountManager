---
name: verify-cam
description: cam（Claude Account Manager の bash CLI）の cam usage、cam usage --json、cam auto、cam list と、起動用コマンドの前段（cam trust、cam sync）を、偽の HOME・偽の Keychain・偽の使用率 API・偽の claude で走らせ、出力と終了コードと書いたファイルを証拠に残す台本。前の版との出力の突き合わせもできる。cam の挙動を変えた・速くした・確かめたいとき、PR を出す前に使う。
---

# verify-cam

cam は `~/Documents/cam/cam` の bash スクリプトで、`~/.cam/bin/cam` からリンクされている。本物の cam は全セッションの起動に使われているので、本物の HOME では走らせない。この台本は、作業ツリーの `cam` を一時ディレクトリの偽の HOME で走らせる。

## Launch

常駐するものは無い。走らせるたびに、`scripts/fixture.sh` の `scene` が偽の HOME を作り直す。

- 要るもの: `bash`（macOS の 3.2 で動く）、`jq`、`perl`、`shasum`、`git`。`command -v jq` で確かめる
- 差し替え: `CAM_TEST_KEYCHAIN`（Keychain）、PATH の先頭の偽の `security`（setup-token の項目。issue #95）、`CAM_TEST_API`（使用率の API）、`CAM_TEST_PS`（動いている claude の一覧）、`CAM_TEST_MANAGED_SETTINGS`、`CAM_TEST_NOW`。PATH の先頭に偽の `claude`、偽の `date`（`date +%s` だけを 1796221920 に固定）、偽の `uuidgen`（`4F1B2C3D-0000-4000-8000-000000000000` を出す）を置く
- シーン（`scripts/fixture.sh` の `scene`）
  - `mixed`: 小数の使用率、limited（429）、notoken、expired（控えあり・なし）、cached、error、5時間より古い控え、`--default` のコマンド（`main`）
  - `badjson`: 壊れた・空の・無い・値が2つある `.claude.json`、メールが文字列でないもの、組織の既定モデル、配列の `~/.claude.json`
  - `settings`: settings.json の model、env.ANTHROPIC_MODEL、agent だけ、remote-settings、`/model` の保存、配列の settings.json
  - `settings_cwd`: `settings` に作業フォルダの `.claude/settings.json` と `.claude/settings.local.json` を足したもの
  - `managed`: `settings` に managed-settings を足したもの
  - `limit`: 全部が上限
  - `fallback`: 保護枠を使う候補しか無く、期限切れのコマンドがある（更新を試す）
  - `fresh`: 60秒以内の控え（issue #51）。aa は30秒前の控えが API と違う値、bb は90秒前の控え、cc は10秒前の控えで Keychain が無い
  - `setup_token`: setup-token のコマンド（issue #95）。aa は10日前に発行し /login の資格情報は期限切れで、statusline の写しがある。bb は /login で 429、cc は期限の30日前を切っていて写しが無い、dd は見込みの期限を過ぎた
  - `prefix_*`（12個）: 起動用コマンドの前段のシーン。`prefix_first`（共通の値の控えが無い初回）、`prefix_adopt`（プロファイルにだけある MCP）、`prefix_ledger_space`・`prefix_ledger_empty`・`prefix_ledger_odd`（cam の書く形でない台帳、空の台帳、大元から消した名前）、`prefix_conflict`（共通の値が2つのファイルで別々に変わった）、`prefix_fresh`（`.claude.json` の無いプロファイル）、`prefix_badjson`、`prefix_lock`（ロックを別の cam が持つ）、`prefix_trusted`（作業フォルダが信頼済みの git の中）、`prefix_model`（settings.json に model が無い）、`prefix_upgrade`（前の版の起動用コマンド）。中身は `fixture.sh` の `prefix_base` と `scene`

## Doctor

走らせる前に1回だけ見る。どれかが違えば走らせない。

```bash
cd <作業ツリー>
bash -n cam && echo "構文 ok"
command -v jq && jq --version
git rev-parse --short HEAD; git diff --stat -- cam
readlink ~/.cam/bin/cam   # 本物の cam。これを書き換えたり、これで試したりしない
```

`scripts/fixture.sh` の `guard` は、HOME が一時ディレクトリで、`~/.cam/bin` の起動用コマンドが全部偽物で、`claude` と `date` と `uuidgen` と `security` が偽物を指すことを、毎回走らせる前に確かめる。違えば終了コード 2 で止まる。

## Drive

1回だけ走らせて証拠を残す。

```bash
.claude/skills/verify-cam/scripts/drive.sh <シーン> [環境変数=値 ...] -- <cam の引数...>
.claude/skills/verify-cam/scripts/drive.sh mixed -- usage
.claude/skills/verify-cam/scripts/drive.sh settings ANTHROPIC_MODEL=fable -- usage --json
.claude/skills/verify-cam/scripts/drive.sh fallback -- auto
```

前の版と出力を丸ごと突き合わせる。usage まわりの7つのシーンと13のコマンドの全部の組み合わせ（91組）と、prefix_* の12シーンと前段の5つのコマンド（`trust`、`sync aa`、両方を2回くり返す並び、前の版の前段と作業ツリーの `sync aa --trust` の組2つ）の組み合わせ（60組）を、同じ偽の HOME と同じ時刻で、前の版と作業ツリーの cam で1回ずつ走らせる。標準出力、標準エラー、終了コード、走った後の偽の HOME のファイル（名前と sha1）、偽の claude の呼ばれ方を比べる。挙動を変えないはずの変更（速くする、整理する）の確かめに使う。負荷平均が高いと1組に1分近くかかる。

```bash
.claude/skills/verify-cam/scripts/compare_old_new.sh [比べる版=origin/main] [証拠のディレクトリ] [シーン,シーン...]
.claude/skills/verify-cam/scripts/drive.sh prefix_adopt -- sync aa
```

cam auto が新しいセッションに `--session-id` と `--name` を足すようにしたので、それより前の版と比べると、`auto` と `auto --model …` の組は標準出力の `launched <名前>` の直後に `--session-id 4f1b2c3d-0000-4000-8000-000000000000 --name work-4f1b2c3d` が入るだけ違い、標準エラーに `cam: セッションの名前: work-4f1b2c3d` の1行が増える。`auto --resume` の組は同じになる。

#51 で `cam usage --json` に `from_cache` を足したので、#51 より前の版と比べると、`--json` を含む4コマンド×7シーンの28組が標準出力だけ違う（`from_cache` の項目だけ）。`jq -c 'del(.accounts[]?.from_cache)'` で両方を読んで同じなら、挙動は変わっていない。`fresh` のシーンは前の版と出力が違うのが正しいので、突き合わせの既定のシーンに入れていない。

#94 で CamBar の更新の対象を広げたので、#94 より前の版と比べると、`mixed` の `usage`・`usage --json` を含む6組が違う。期限切れで5時間以内の控えがある cc が `refresh_targets` に入り、期限切れの理由の文が「CamBar が画面のついている間に更新する。すぐなら cam refresh cc」になる。`usage --json --refresh` の組は、cc の claude の呼び出しと `refresh-at/cc`、`refresh-log/cc` が増える。`auto` の組は同じになる（2026-12-17 に `compare_old_new.sh origin/main <証拠> mixed` で確かめた）。

#95 で起動用コマンドの形を変えた（継いだ `CLAUDE_CODE_OAUTH_TOKEN` などを外す行と、setup-token のトークンを Keychain から読む行を足した）。#95 より前の版と比べると、`prefix_upgrade` の `cam sync` を走らせる4組は、走った後の偽の HOME（`.home`）の起動用コマンドの sha1 が違う。ほかの prefix_* のシーンの起動用コマンドは cam の形でない偽物なので、差は出ない。`--json` を含む組は、各コマンドに `auth` と `token_expires_at` が増えるだけで、`jq -c 'del(.accounts[]?.auth, .accounts[]?.token_expires_at)'` で読むと同じになる（2026-12-17 に mixed、prefix_upgrade、prefix_first の23組で確かめた）。`setup_token` のシーンは前の版と出力が違うのが正しいので、突き合わせの既定のシーンに入れていない。

#101 段2 で起動用コマンドの形を変えた（`cam sync <名前> --trust --bg` を裏で起動し、1行を読んだら claude を exec する）。#101 段2 より前の版と比べると、`prefix_upgrade` の `cam sync` を走らせる4組は、走った後の偽の HOME（`.home`）の起動用コマンド（`.cam/bin/bb`）の sha1 だけが違う。突き合わせは `cam sync` を `--bg` 無しで直接走らせるので、`~/.cam/sync-bg.log` と `~/.cam/sync-bg.state` は作られず、ほかの56組は同じになる（2026-12-19 に prefix_* の12シーンの60組で確かめた）。裏で書く形は `tests/sync_bg_test.sh` で見る。

#92 で`~/.claude`に先に作るフォルダに`themes`と`output-styles`を足したので、#92 より前の版と比べると、`cam sync`を走らせる組は、走った後の偽の HOME のファイルの一覧（`.home`）に、プロファイルのこの2つのリンクが増える。

コマンドの行に「 ; 」があると、同じ偽の HOME で順に走らせ、出力をつなげて比べる（終了コードは1行に1つ）。「 + 」でつないだものは1回の起動の前段として続けて走らせ、終了コードを1つにまとめる。「環境変数|前の版の引数|作業ツリーの引数」の行は、版ごとに別の引数で走らせる（#84 で起動用コマンドの前段の呼び方が変わったため）。

機能ごとの手順は `features/README.md` にある。

## Evidence

- 置き場は本体の checkout の `artifacts/`（gitignore 済み）。作業ツリーの中には置かない。既定は `~/Documents/cam/artifacts/verify-cam/drive-<時刻>-<シーン>/`（同じ秒に続けて走らせたときは `-2`、`-3` が付く） と `.../compare-<時刻>/`
- `drive.sh` は `command.txt`（走らせた cam の版、シーン、コマンド）、`stdout.txt`、`stderr.txt`、`exit_code.txt`、`home_files.txt`（走った後の偽の HOME）、`claude_calls.txt` を残す
- `compare_old_new.sh` は組み合わせごとに `<シーン>.<コマンド>.{old,new}.{out,err,rc,home,calls}` と、差があったときの `diff.*`、全体の `summary.txt` を残す。差があれば終了コード 1
- 判定は文言の雰囲気でなく、終了コード、`--json` の値（`jq` で `.best`、`.accounts[].status`、`.model`）、`cam auto:` の行、起動用コマンドが出す `launched <名前>`、書かれたファイルで見る
- 本物の使用率 API と Keychain は使わない。本物で確かめたことにしない

## Cleanup

台本は自分が作った一時ディレクトリ（`mktemp -d`）だけを `trap` で消す。証拠のディレクトリは消さない。走らせた後に `ls <証拠のディレクトリ>` で残っていることを確かめる。プロセスは常駐させないので、止めるものは無い。

## Helpers

- `scripts/fixture.sh`: 読み込んで使う。`fx_init`、`scene <名前>`、`guard`、偽物を作る関数
- `scripts/drive.sh`: 1回走らせて証拠を残す。偽の security の呼ばれ方を `security_calls.txt` に残す
- `scripts/compare_old_new.sh`: 前の版との突き合わせ
- 速さを測るのは `bench/usage_local.sh`（usage、usage --json、auto）と `bench/launch_prefix.sh`（起動用コマンドの前段）、`bench/floors.sh`（速くしても縮まない部分）。こちらは本物の `.claude.json` の写しで測る。試験や突き合わせと同時に走らせない
- 2回続けて呼んだときの2回目の時間（60秒以内の控え）は `bench/usage_second.sh` で測る
- 新しいセッションの `cam auto` が claude を呼ぶまでの通しの時間（起動用コマンドの前段を含む）と、`cam auto` を4つ同時に起動したときの1つ目と4つ目は `bench/auto_launch.sh` で測る。本物と同じく全コマンドを setup-token にし、使用率を statusline の控えの写しから読む一時 HOME で測る（`bench/setup_token_home.sh`、issue #101）
- 起動用コマンドの前段（`cam sync <名前> --trust`）が全部の `.claude.json` を書く回の時間は `bench/sync_change.sh` で測る。新しいフォルダで起動した回（trust）、ほかのセッションが githubRepoPaths を変えた後の回（share）、書き込みの無い回（none）を前の版と交互に走らせ、2つの版の書いたファイルの中身が同じことも確かめる（issue #101）
- 回帰テストは `tests/*.sh`（19本）。`for t in tests/*.sh; do bash "$t" || echo "FAIL $t"; done`
