# cam auto

全コマンドの使用率と、起動するモデルから、使うコマンドを選んで起動する。選んだモデルと出所を標準エラーに1行出す。全部が上限なら起動せず、戻る時刻を出して終了コード 1。保護枠を使う候補しか無く、期限切れのトークンがあれば、更新してから選び直す。

## Sub-features

- `auto-normal` 保護枠を残せるコマンドを起動する
- `auto-fallback` 保護枠を使うときの1行と、期限切れのトークンの更新
- `auto-none` 全部が上限のときに起動しない
- `auto-model` `--model`、`--model default`、`--resume`、`ANTHROPIC_MODEL` でモデルの決め方が変わる

## How to get to it (user POV)

- ターミナルで `cam auto [claude の引数...]` を打つ
- Specter の spawn_child が子を起動するときに呼ぶ

## Driving it with drive.sh

Preconditions:

- Doctor が通っている

- **選んで起動する.** `scripts/drive.sh mixed -- auto` を走らせる。終了コード 0、標準出力が `launched cc`、標準エラーが `cam: モデル: 決まらない（/model の保存の控えが無い）。Fable の週枠も見る`
- **Fable の週枠を見ない.** `scripts/drive.sh settings -- auto --model opus` を走らせる。Fable 100% の aa も候補になり、`launched aa --model opus`
- **上限.** `scripts/drive.sh limit -- auto` を走らせる。終了コード 1、標準出力は空、標準エラーに `cam: 使えるコマンドがありません。`
- **更新してから選ぶ.** `scripts/drive.sh fallback -- auto` を走らせる。標準エラーに `cam: bb のトークンが期限切れなので更新します`、`claude_calls.txt` に bb の `-p /usage`
- **60秒以内の控えで選ぶ.** `scripts/drive.sh fresh -- auto` を走らせる。終了コード 0、標準出力が `launched aa`（控えの 12.5% で選ぶ）。`scripts/drive.sh fresh CAM_USAGE_FRESH_SECONDS=0 -- auto` では aa が API の 80% になり、Keychain の無い cc の控え（30%、`cached`）で選んで `launched cc`
- **Proof.** `stdout.txt` の `launched <名前>` の行、`stderr.txt`、`exit_code.txt`、`claude_calls.txt`

## Gotchas

- 起動用コマンドは偽物で、`launched <名前> <引数>` を出して終わる。本物の claude は起動しない
- `--resume` に ID が無いと、モデルは決まらない（Fable の週枠も見る）
