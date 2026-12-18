# 起動用コマンドの前段（cam trust と cam sync）

起動用コマンド（`~/.cam/bin/<名前>`）は、claude を起動する前に `cam sync <名前> --trust` を1回呼ぶ（`--default` のコマンドは `cam trust` だけ）。#101 段2 から、起動用コマンドは `cam sync <名前> --trust --bg` を裏で起動し、cam が起動するプロファイルの `.claude.json` を書いて1行を返したら claude を exec する。残りの `.claude.json` は cam が裏で書く（ログは `~/.cam/sync-bg.log`、状態は `~/.cam/sync-bg.state`）。この台本のシーンは `cam sync <名前> --trust` を直接走らせるので、全部を書き終えてから終わる同期の形を見ている。裏で書く形は `tests/sync_bg_test.sh` で見る。#84 より前の版は `cam trust` と `cam sync <名前>` を順に呼んでいた。`--trust` は `cam trust` と同じ書き込みを、同期と同じ1回の読み込みで行う。`cam trust` は起動したフォルダを全部の `.claude.json` で信頼済みにする。`cam sync` は共有リンクを張り直し、MCP・信頼済みフォルダ・共通の値・settings.json の model を全プロファイルと `~/.claude.json` でそろえ、前の版の起動用コマンドを作り直す。どちらも、何も変わっていなければ何も書かず、何も言わない。

## Sub-features

- `prefix-trust` 作業フォルダ（git の中ならいちばん上）を、信頼済みでない全部の `.claude.json` に書く
- `prefix-adopt` プロファイルにだけある MCP を `~/.claude.json` に取り込み、台帳（`.cam/mcp-distributed.json`）を大元の名前にそろえる
- `prefix-ledger` 台帳にある名前は大元から消されたものとして配らない。台帳が cam の書く形でないときも前と同じに読む（空のときは1つずつの同期に回る）
- `prefix-share` 共通の値（/config の項目、ローカル MCP、githubRepoPaths、外部 include の承認）をそろえ、控え（`.cam/shared-config.json`）を書く。2つのファイルで同じ項目が別々に変わったら、変更時刻の新しいほうを使う
- `prefix-fresh` まだ `.claude.json` の無いプロファイルを起動すると作る
- `prefix-badjson` 読めない `.claude.json` があると、1つずつの同期に回り、そのファイルは書かずに知らせる
- `prefix-lock` 同期のロックを別の cam が持っていると、約5秒待ってから、取り込みと共通の値を飛ばして写すだけにする
- `prefix-model` settings.json に model が無ければ、Claude Code の既定のモデルを書いて `.cam/model-pin` に控える
- `prefix-upgrade` 前の版の形の起動用コマンドを今の形に作り直す

## How to get to it (user POV)

- 起動用コマンド（`ceo` など）を打つと、claude の起動の前に自動で走る
- 手で `cam trust`、`cam sync <名前>`、`cam sync <名前> --trust` を打っても走る

## Driving it with drive.sh

Preconditions:

- Doctor が通っている
- 作業フォルダは偽の `$FX/work`（drive.sh と compare_old_new.sh がそこで走らせる）

- **信頼済みにする.** `scripts/drive.sh prefix_first -- trust` を走らせる。終了コード 0、標準出力も標準エラーも空。drive.sh の `home_files.txt` は名前だけなので、中身が変わったことは compare の `<シーン>.+trust.{old,new}.home`（名前と sha1）で見る。`prefix_trusted` の `trust` と sha1 が違えば書いている
- **取り込む.** `scripts/drive.sh prefix_adopt -- sync aa` を走らせる。標準エラーに `プロファイルで足された MCP を ~/.claude.json に取り込みました: p1`。台帳は `["m1","p1"]`
- **ロックを取れない.** `scripts/drive.sh prefix_lock -- sync aa` は約5秒かかり、終了コード 0。共通の値（theme）はプロファイルに写らない
- **前の版との突き合わせ.** `scripts/compare_old_new.sh origin/main <証拠のディレクトリ> prefix_first,prefix_adopt,...` で、prefix_* の12シーンを `trust`、`sync aa`、`trust ; sync aa ; trust ; sync aa ; sync bb`（2回目は何も変わっていない同期）と、前の版の前段（`trust + sync aa`）と作業ツリーの前段（`sync aa --trust`）の組2つの、5通りで比べる。速くする変更の確かめに使う。#84 より前の版と比べると、`prefix_upgrade` は作り直した起動用コマンドの文面（`.cam/bin/bb` の sha1）だけが違う
- **Proof.** 終了コード、標準エラーの文、`home_files.txt`（ファイルの名前）、compare の `.home`（名前と sha1）。台帳と控えは `.cam/mcp-distributed.json`、`.cam/shared-config.json`、`.cam/model-pin`

## Gotchas

- `prefix_conflict` は変更時刻で勝ちが決まるので、シーンが `touch -t` で時刻を決めている。シーンを足すときも、変更時刻が値を決めるなら時刻を固定する
- `prefix_lock` のロックの pid は台本のシェルの `$$`。台本が生きている間だけ「生きている持ち主」になる
- 何も書かない場面（2回目の同期）の確かめは、compare の3つ目のコマンドで見る。bench/launch_prefix.sh の一時 HOME は空走りの後に何も書かない状態になるので、書く経路の確かめにはならない
- 試験は `tests/trust_on_launch_test.sh`、`tests/mcp_sync_test.sh`、`tests/share_all_test.sh`、`tests/share_dirs_test.sh`、`tests/sync_unchanged_test.sh`、`tests/sync_lock_test.sh`、`tests/ledger_read_test.sh` にもある。不変条件は `docs/invariants.md` の S 行と `formal/sync/`
