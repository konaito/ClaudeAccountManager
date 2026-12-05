# cam usage

コマンドごとの5時間枠、7日枠、Fable の週枠の使用率とリセット時刻を表で出し、起動するモデルの1行と、cam auto が選ぶコマンドの行（`cam auto: <名前>`）を出す。

## Sub-features

- `usage-ok` API から取れた値を、小数1桁とリセット時刻で出す
- `usage-cached` 取れなかったときに控えの値を、取った時刻と理由つきで出す。5時間より古い控えには「cam auto では使わない」と付ける
- `usage-unknown` 控えも無いときに「不明（理由）」を出す。limited、notoken、expired、error で理由が違う
- `usage-model` 起動するモデルと出所の1行
- `usage-choice` 最後の `cam auto: <名前>` の行

## How to get to it (user POV)

- ターミナルで `cam usage` を打つ

## Driving it with drive.sh

Preconditions:

- Doctor が通っている

- **全部の状態を出す.** `scripts/drive.sh mixed -- usage` を走らせる。終了コード 0。aa は `12.5%`、bb は `※ 23:22 時点の値（API から取れなかった）`、cc は `トークンの期限切れ`、dd・ee・ff は `不明（…）`、gg は `5時間より前の値なので cam auto では使わない` が付く。最後の行は `cam auto: cc`
- **モデルの行.** `scripts/drive.sh settings -- usage` を走らせる。モデルの行に、コマンドごとのモデルと出所（settings.json、settings.json の env、組織の設定、/model の保存）が並ぶ
- **Proof.** 証拠のディレクトリの `stdout.txt` と `exit_code.txt`、`home_files.txt` に `.cam/usage-cache/aa` があること（取れた値の控えを書いた）

## Gotchas

- 表のリセット時刻は TZ で変わる。fixture は TZ=Asia/Tokyo に固定している
- `settings` シーンの cc（`{"agent":"x"}` だけの settings.json）は、`cc は 決まらない（settings.json に agent がある）` と出て、Fable の週枠を見る。#62 より前の版は、空の列が詰まってモデルを「1」と出していた
- `ANTHROPIC_DEFAULT_OPUS_MODEL=opus` のように別名が自分を指すときも、`cam usage` は終わり、そのコマンドは Fable の週枠を見る（`--json` の `watches_fable` が true）。#59 より前の版は終わらなかった。`scripts/drive.sh settings ANTHROPIC_DEFAULT_OPUS_MODEL=opus -- usage --json` で aa・ee の `watches_fable` を見る
