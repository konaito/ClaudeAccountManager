# setup-token のコマンド（cam token）

`claude setup-token` で作った1年のトークンを、プロファイルのコマンドに入れる（issue #95）。入れたコマンドは、起動用コマンドが Keychain の `cam-setup-token/<名前>` からトークンを読み、`CLAUDE_CODE_OAUTH_TOKEN` で claude に渡す。目印は `~/.cam/setup-token/<名前>`（1行「発行日 登録日 アカウントの UUID」）。

## Sub-features

- `token-usage` cam usage は setup-token のコマンドの使用率の API を呼ばず、statusline の写し（`~/.claude/state/statusline` か `~/.cam/statusline` の `<セッションID>.json`）の `rate_limits` に1を足して出す。値の横に `※ <見た時刻> に statusline で見た値に1を足したもの` と `［setup-token、<期限> ごろまで］`。写しが無ければ `不明（statusline の控えに値が無い…）`
- `token-statusline` `cam-statusline` は statusline の JSON を `~/.cam/statusline` に写し、引数のコマンドに同じ JSON を渡す
- `token-due` 期限（発行日の365日後）の30日前からは `※ setup-token の期限が近い`、過ぎたら状態が notoken で `cam token <名前> で入れ直す`
- `token-json` `cam usage --json` の各コマンドに `auth`（`setup-token` か `login`）と `token_expires_at`
- `token-list` cam list の行に `（setup-token、<期限> ごろまで）`
- `token-refresh` cam refresh は `飛ばした: setup-token で起動するコマンド` と出し、claude を走らせない
- `token-auto` cam auto は setup-token のコマンドを更新しない。選んだのが setup-token のコマンドなら `cam: <名前> は setup-token で起動します` を標準エラーに出す
- `token-remove` `cam token <名前> --remove` は目印と Keychain の項目を消す

## How to get to it (user POV)

- ターミナルで `pbpaste | cam token <名前>` か `cam token <名前>`（貼り付けて Enter）を打つ。外すときは `cam token <名前> --remove`
- 入れた後は `cam usage`、`cam list`、`cam refresh`、`cam auto`、メニューバーで状態を見る

## Driving it with drive.sh

Preconditions:

- Doctor が通っている
- シーンは `setup_token`。aa は10日前に発行（/login の資格情報は期限切れ）で、30分前に statusline で 5h 41%・7d 54% を見た写しがある。bb は /login で 429、cc は350日前に発行で写しが無い、dd は400日前に発行、main は --default

- **usage.** `scripts/drive.sh setup_token -- usage` を走らせる。終了コード 0。aa の行が `5h  42.0%`・`7d  55.0%` で、`12/2 23:02 に statusline で見た値に1を足したもの` と `［setup-token、2027/11/22 ごろまで］`。cc の行に `statusline の控えに値が無い` と `※ setup-token の期限が近い`、dd の行に `cam token dd で入れ直す`。`cam auto: main`
- **json.** `scripts/drive.sh setup_token -- usage --json` を走らせる。`jq -c '.accounts[] | {name, status, auth}'` で aa が `ok`・`setup-token`、cc が `error`・`setup-token`、dd が `notoken`・`setup-token`、bb・main が `login`。aa の `as_of` は 1796220120（会話の記録の mtime）、`from_cache` は true。`refresh_targets` は `[]`（aa の /login の資格情報が期限切れでも対象にしない）
- **list.** `scripts/drive.sh setup_token -- list` を走らせる。aa・cc・dd の行に `setup-token`
- **refresh.** `scripts/drive.sh setup_token -- refresh` を走らせる。aa・cc・dd は `飛ばした: setup-token で起動するコマンド`。`claude_calls.txt` が空
- **remove.** `scripts/drive.sh setup_token -- token aa --remove` を走らせる。終了コード 0、`外した: aa`。`home_files.txt` に `setup-token/aa` が無く、`security_calls.txt` が `delete-generic-password -s cam-setup-token -a aa`
- **Proof.** `stdout.txt`、`exit_code.txt`、`home_files.txt`、`claude_calls.txt`、`security_calls.txt`

## Gotchas

- 登録（標準入力からの読み取り、持ち主の確かめ、`security -i` での書き込み）と、起動用コマンドが継いだ変数を外してトークンを付ける動きは、drive.sh では見ない。fixture の起動用コマンドは偽物で、drive.sh は標準入力を渡さないため。どちらも `tests/setup_token_test.sh` で見る
- 偽の security は find-generic-password と delete-generic-password しか扱わない
- statusline の読み方の境界（1を足すこと、リセット後の値の捨て方、使わない写し、置き場）と `cam-statusline` は `tests/setup_token_test.sh` の 20〜27 で見る
