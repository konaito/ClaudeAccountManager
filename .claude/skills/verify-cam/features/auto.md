# cam auto

全コマンドの使用率と、起動するモデルから、使うコマンドを選んで起動する。選んだモデルと出所を標準エラーに1行出す。新しく始める対話のセッションには `--session-id <UUID> --name <フォルダ名>-<UUID の先頭8桁>` を足し、名前を標準エラーに1行出す。全部が上限なら起動せず、戻る時刻を出して終了コード 1。保護枠を使う候補しか無く、期限切れのトークンがあれば、更新してから選び直す。

## Sub-features

- `auto-normal` 保護枠を残せるコマンドを起動する
- `auto-fallback` 保護枠を使うときの1行と、期限切れのトークンの更新
- `auto-none` 全部が上限のときに起動しない
- `auto-model` `--model`、`--model default`、`--resume`、`ANTHROPIC_MODEL` でモデルの決め方が変わる
- `auto-name` 新しいセッションに `--session-id` と `--name` を足す。名前・再開・セッション ID の指定、`-p`、サブコマンドの語があれば足さない（cam の `session_args`）

## How to get to it (user POV)

- ターミナルで `cam auto [claude の引数...]` を打つ
- Specter の spawn_child が子を起動するときに呼ぶ

## Driving it with drive.sh

Preconditions:

- Doctor が通っている

- **選んで起動する.** `scripts/drive.sh mixed -- auto` を走らせる。終了コード 0、標準出力が `launched cc --session-id 4f1b2c3d-0000-4000-8000-000000000000 --name work-4f1b2c3d`、標準エラーが `cam: モデル: 決まらない（/model の保存の控えが無い）。Fable の週枠も見る` と `cam: セッションの名前: work-4f1b2c3d`
- **Fable の週枠を見ない.** `scripts/drive.sh settings -- auto --model opus` を走らせる。Fable 100% の aa も候補になり、`launched aa --session-id 4f1b2c3d-0000-4000-8000-000000000000 --name work-4f1b2c3d --model opus`
- **上限.** `scripts/drive.sh limit -- auto` を走らせる。終了コード 1、標準出力は空、標準エラーに `cam: 使えるコマンドがありません。`
- **更新してから選ぶ.** `scripts/drive.sh fallback -- auto` を走らせる。標準エラーに `cam: bb のトークンが期限切れなので更新します`、`claude_calls.txt` に bb の `-p /usage`
- **60秒以内の控えで選ぶ.** `scripts/drive.sh fresh -- auto` を走らせる。終了コード 0、標準出力が `launched aa --session-id …`（控えの 12.5% で選ぶ）。`scripts/drive.sh fresh CAM_USAGE_FRESH_SECONDS=0 -- auto` では aa が API の 80% になり、Keychain の無い cc の控え（30%、`cached`）で選んで `launched cc --session-id …`
- **名前を足さない.** `scripts/drive.sh mixed -- auto -p hi`、`... -- auto --resume`、`... -- auto --name x --session-id 11111111-1111-4111-8111-111111111111 --permission-mode bypassPermissions hello`（Specter の子の形）、`... -- auto --dangerously-skip-permissions mcp list` を走らせる。標準出力は `launched cc` のあとに渡した引数がそのまま並び、標準エラーに `cam: セッションの名前:` の行が無い
- **Proof.** `stdout.txt` の `launched <名前>` の行、`stderr.txt`、`exit_code.txt`、`claude_calls.txt`

## Gotchas

- 起動用コマンドは偽物で、`launched <名前> <引数>` を出して終わる。本物の claude は起動しない
- `--resume` に ID が無いと、モデルは決まらない（Fable の週枠も見る）
- `--session-id` の値は偽の uuidgen（`fixture.sh` の `FIXED_UUID`）を小文字にしたもの。名前のフォルダ名は作業フォルダ `$FX/work` の `work`
- サブコマンドの語は位置を問わず見る。`cam auto --model doctor` のように値がサブコマンドの語と同じでも足さない
