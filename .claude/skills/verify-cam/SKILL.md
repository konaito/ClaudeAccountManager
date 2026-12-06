---
name: verify-cam
description: cam（Claude Account Manager の bash CLI）の cam usage、cam usage --json、cam auto、cam list を、偽の HOME・偽の Keychain・偽の使用率 API・偽の claude で走らせ、出力と終了コードと書いたファイルを証拠に残す台本。前の版との出力の突き合わせもできる。cam の挙動を変えた・速くした・確かめたいとき、PR を出す前に使う。
---

# verify-cam

cam は `~/Documents/cam/cam` の bash スクリプトで、`~/.cam/bin/cam` からリンクされている。本物の cam は全セッションの起動に使われているので、本物の HOME では走らせない。この台本は、作業ツリーの `cam` を一時ディレクトリの偽の HOME で走らせる。

## Launch

常駐するものは無い。走らせるたびに、`scripts/fixture.sh` の `scene` が偽の HOME を作り直す。

- 要るもの: `bash`（macOS の 3.2 で動く）、`jq`、`perl`、`shasum`、`git`。`command -v jq` で確かめる
- 差し替え: `CAM_TEST_KEYCHAIN`（Keychain）、`CAM_TEST_API`（使用率の API）、`CAM_TEST_PS`（動いている claude の一覧）、`CAM_TEST_MANAGED_SETTINGS`、`CAM_TEST_NOW`。PATH の先頭に偽の `claude` と偽の `date`（`date +%s` だけを 1796221920 に固定）を置く
- シーン（`scripts/fixture.sh` の `scene`）
  - `mixed`: 小数の使用率、limited（429）、notoken、expired（控えあり・なし）、cached、error、5時間より古い控え、`--default` のコマンド（`main`）
  - `badjson`: 壊れた・空の・無い・値が2つある `.claude.json`、メールが文字列でないもの、組織の既定モデル、配列の `~/.claude.json`
  - `settings`: settings.json の model、env.ANTHROPIC_MODEL、agent だけ、remote-settings、`/model` の保存、配列の settings.json
  - `settings_cwd`: `settings` に作業フォルダの `.claude/settings.json` と `.claude/settings.local.json` を足したもの
  - `managed`: `settings` に managed-settings を足したもの
  - `limit`: 全部が上限
  - `fallback`: 保護枠を使う候補しか無く、期限切れのコマンドがある（更新を試す）
  - `fresh`: 60秒以内の控え（issue #51）。aa は30秒前の控えが API と違う値、bb は90秒前の控え、cc は10秒前の控えで Keychain が無い

## Doctor

走らせる前に1回だけ見る。どれかが違えば走らせない。

```bash
cd <作業ツリー>
bash -n cam && echo "構文 ok"
command -v jq && jq --version
git rev-parse --short HEAD; git diff --stat -- cam
readlink ~/.cam/bin/cam   # 本物の cam。これを書き換えたり、これで試したりしない
```

`scripts/fixture.sh` の `guard` は、HOME が一時ディレクトリで、`~/.cam/bin` の起動用コマンドが全部偽物で、`claude` と `date` が偽物を指すことを、毎回走らせる前に確かめる。違えば終了コード 2 で止まる。

## Drive

1回だけ走らせて証拠を残す。

```bash
.claude/skills/verify-cam/scripts/drive.sh <シーン> [環境変数=値 ...] -- <cam の引数...>
.claude/skills/verify-cam/scripts/drive.sh mixed -- usage
.claude/skills/verify-cam/scripts/drive.sh settings ANTHROPIC_MODEL=fable -- usage --json
.claude/skills/verify-cam/scripts/drive.sh fallback -- auto
```

前の版と出力を丸ごと突き合わせる。7つのシーンと13のコマンドの全部の組み合わせを、同じ偽の HOME と同じ時刻で、前の版と作業ツリーの cam で1回ずつ走らせる。標準出力、標準エラー、終了コード、走った後の偽の HOME のファイル（名前と sha1）、偽の claude の呼ばれ方を比べる。挙動を変えないはずの変更（速くする、整理する）の確かめに使う。負荷平均が高いと1組に1分近くかかる。

```bash
.claude/skills/verify-cam/scripts/compare_old_new.sh [比べる版=origin/main] [証拠のディレクトリ]
```

#51 で `cam usage --json` に `from_cache` を足したので、#51 より前の版と比べると、`--json` を含む4コマンド×7シーンの28組が標準出力だけ違う（`from_cache` の項目だけ）。`jq -c 'del(.accounts[]?.from_cache)'` で両方を読んで同じなら、挙動は変わっていない。`fresh` のシーンは前の版と出力が違うのが正しいので、突き合わせの既定のシーンに入れていない。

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
- `scripts/drive.sh`: 1回走らせて証拠を残す
- `scripts/compare_old_new.sh`: 前の版との突き合わせ
- 速さを測るのは `bench/usage_local.sh`（usage、usage --json、auto）と `bench/launch_prefix.sh`（起動用コマンドの前段）、`bench/floors.sh`（速くしても縮まない部分）。こちらは本物の `.claude.json` の写しで測る。試験や突き合わせと同時に走らせない
- 2回続けて呼んだときの2回目の時間（60秒以内の控え）は `bench/usage_second.sh` で測る
- 回帰テストは `tests/*.sh`（15本）。`for t in tests/*.sh; do bash "$t" || echo "FAIL $t"; done`
