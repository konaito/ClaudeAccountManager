# cam list

`~/.cam/bin` のコマンドと、そのコマンドでログインしているメールを1行ずつ出す。`--default` のコマンドには `（~/.claude）` が付く。

## Sub-features

- `list-email` プロファイルの `.claude.json` のメール
- `list-default` `--default` のコマンドは `~/.claude.json` のメール
- `list-bad` `.claude.json` が無ければ `未ログイン`、読めなければ `?`

## How to get to it (user POV)

- ターミナルで `cam list` を打つ

## Driving it with drive.sh

Preconditions:

- Doctor が通っている

- **一覧.** `scripts/drive.sh mixed -- list` を走らせる。終了コード 0、8行。`aa         aa@example.com`、最後の行が `main       main@example.com（~/.claude）`
- **壊れた .claude.json.** `scripts/drive.sh badjson -- list` を走らせる。aa は `?`、cc は `未ログイン`、main は `?（~/.claude）`
- **Proof.** `stdout.txt` と `exit_code.txt`

## Gotchas

- cam list は Keychain も API も読まない。使用率は出さない
