# cam の確かめ方の地図

cam の利用者が触る入口ごとに、走らせ方と、動いた証拠になる状態を書く。走らせる前に `../SKILL.md` の Doctor を通す。

## 前提

- 走らせるのは作業ツリーの `cam`。本物の `~/.cam/bin/cam` と本物の HOME では走らせない
- 偽の HOME は `scripts/fixture.sh` の `scene <名前>` で毎回作り直す。シーンの一覧は `../SKILL.md` の Launch にある
- 時刻は 1796221920（2026-12-02 23:32 JST）に固定され、TZ は Asia/Tokyo
- 走らせ方は `scripts/drive.sh <シーン> [環境変数=値 ...] -- <cam の引数...>`。証拠は本体の checkout の `artifacts/verify-cam/` に残る

## 証拠の決まり

- 終了コード、標準出力、標準エラー、走った後の偽の HOME のファイルを残す（drive.sh が残す）
- 判定は `--json` の値、`cam auto:` の行、起動用コマンドが出す `launched <名前>`、書かれたファイルで見る
- 挙動を変えないはずの変更は、`scripts/compare_old_new.sh` で前の版と全部の組み合わせを突き合わせる。1つの入口だけで確かめたことにしない

## 機能

- [cam usage](./usage.md): 表で使用率、モデル、cam auto が選ぶコマンドを出す
- [cam usage --json](./usage-json.md): CamBar が5分ごとに読む JSON。`--refresh` で期限切れのトークンの更新も走らせる
- [cam auto](./auto.md): 使用率とモデルからコマンドを選んで起動する
- [cam list](./list.md): コマンドとログインしているメールの一覧
- [setup-token のコマンド](./token.md): `cam token` で入れた setup-token のトークンで起動するコマンドの、usage、list、refresh、auto、外し方
- [起動用コマンドの前段](./prefix.md): `cam trust` と `cam sync <名前>`。信頼済みフォルダ、MCP、共通の値、settings.json の model をそろえ、前の版の起動用コマンドを作り直す
