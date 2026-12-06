# cam usage --json

CamBar（メニューバーのアプリ）が5分ごとに読む JSON。全コマンドの使用率、メール、状態、理由、モデル、cam auto が選ぶコマンドを1件の JSON で出す。`--refresh` を付けると1行に1件ずつ出し、期限切れのトークンがあれば更新してから取り直した値をもう1件出す。

## Sub-features

- `json-accounts` `.accounts[]` の name、email、status、reason、使用率、リセット時刻、model、model_source、watches_fable
- `json-choice` `.best`、`.choice`、`.next_available`
- `json-refresh` `--refresh` の1件目の `.refreshing`、偽の claude が `-p /usage` で呼ばれること、2件目
- `json-fresh` 60秒以内の控えから返した行は `.status` が `ok` のまま `.from_cache` が `true`、`.as_of` が控えを取った時刻（issue #51）。`--refresh` は控えを飛ばす
- `json-env` `ANTHROPIC_MODEL` や `ANTHROPIC_DEFAULT_*_MODEL` があるときの `.accounts[].model`

## How to get to it (user POV)

- ターミナルで `cam usage --json` を打つ
- CamBar が `cam usage --json --refresh` を呼ぶ（CamBar 自体の確かめは `tests/cambar_poll_test.sh`）

## Driving it with drive.sh

Preconditions:

- Doctor が通っている

- **値の形.** `scripts/drive.sh mixed -- usage --json` を走らせる。終了コード 0。`jq -r '.best' stdout.txt` が `cc`、`jq -c '[.accounts[].status]'` が `["ok","cached","cached","notoken","notoken","error","cached","ok"]`、aa の `seven_day` が `33.33`
- **壊れた .claude.json.** `scripts/drive.sh badjson -- usage --json` を走らせる。終了コード 0 で JSON が出る。aa のメールは `?`、bb は空、cc は `未ログイン`、ff（値が2つ）は `未ログイン` が2行、gg は改行と US を含むメールがそのまま入る
- **更新.** `scripts/drive.sh mixed -- usage --json --refresh` を走らせる。標準出力の1件目の `.refreshing` が `["dd"]`、`claude_calls.txt` に dd のプロファイルで `-p /usage` が1行
- **60秒以内の控え.** `scripts/drive.sh fresh -- usage --json` を走らせる。`jq -c '[.accounts[] | [.name, .status, .five_hour, .from_cache]]'` が `[["aa","ok",12.5,true],["bb","ok",40,false],["cc","ok",30,true]]`、`.best` が `aa`、aa の `.as_of` が 1796221890。`scripts/drive.sh fresh -- usage --json --refresh` では aa が `["aa","ok",80,false]`（取り直した値）、cc は Keychain が無いので `["cc","cached",30,true]`、`.best` が `cc`
- **環境変数.** `scripts/drive.sh settings ANTHROPIC_MODEL=fable -- usage --json` を走らせる。全コマンドの `.model` が `fable`、`.model_source` が `ANTHROPIC_MODEL`
- **Proof.** `stdout.txt` を `jq` で読んだ値と `exit_code.txt`

## Gotchas

- `--json` だけのときは整形した複数行、`--refresh` のときは1行に1件。CamBar は `--refresh` の形を読む
- `fetched_at` は偽の date で固定される。本物の時刻にはならない
- `CAM_TEST_NOW` を渡すと、`fetched_at` はその値になり、cam auto が控えの古さを決める時刻と同じになる（#60）。`scripts/drive.sh mixed CAM_TEST_NOW=1796221918 -- usage --json` で `jq .fetched_at` が `1796221918`
- 偽の claude はトークンを延ばさないので、`--refresh` の更新は「更新されなかった」で終わる。延ばす偽物は `tests/usage_refresh_test.sh` にある
