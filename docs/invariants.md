# cam と CamBar の暗黙の不変条件（issue #49）

対象は 00d59a1 時点の `cam`（1903行）と `menubar/Sources/CamBar/`。根拠は関数名と行番号で示す。#47 と #50 が cam を書き換えると行番号はずれるので、関数名で引く。

## 洗い出しの方法

次の4つから拾った。この範囲で見つけたものを並べており、これで全部だとは言わない。

1. cam の関数ごとに、入力と出力、書くファイル、呼ぶ外部コマンドを読み、関数が前提にしている条件を書き出した
2. コメントの「〜ので」「〜しない」「〜だけ」の約束を拾った
3. README の約束（「消えない」「書かない」「1つずつ」「同じ」）を拾った
4. tests/*.sh の期待値が、どの性質の一例になっているかを見た

## 判定の言葉

| 判定 | 意味 |
|---|---|
| 証明 | 道具（z3、TLC）が、書いた範囲の全部の入力で性質を通した。モデルとコードの対応は前提として書く |
| 有界検査 | 本物の cam を、範囲を明記して全部の組み合わせで走らせ、性質を確かめた |
| 論証 | 手で論じただけ。道具は通していない |
| 反例 | 性質が成り立たない入力か順序を見つけ、本物の cam で落ちるのを見た |

## 一覧

種類は、安全（悪いことが起きない）、収束（同期の後にそろう）、保存（値が消えない）、排他、停止、対応（二つの実装の値が一致する）、原子性で分けた。

### A. cam auto の選び方（choose_of 972〜1018行、fallback_of 940〜955行、mask_fable 1315〜1318行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| A1 | normal と fallback で選ぶコマンドは、値が分かり（ok か5時間以内の cached）、5時間枠・全モデルの週枠・（見るなら）Fable の週枠がどれも100%未満 | choose_of、README「cam auto の選び方」 | 安全 | z3 | 未 |
| A2 | normal で選ぶコマンドは H ≥ ΔH かつ W − ΔW ≥ R を満たす（保護枠を残す） | choose_of 997行 | 安全 | z3 | 未 |
| A3 | 通常候補が1つでもあれば normal になる | choose_of END | 安全 | z3 | 未 |
| A4 | normal の選択はスコア最小で、同点ならコマンド順で先 | choose_of 1000行 | 対応 | z3 | 未 |
| A5 | fallback の選択は（優先度 k、スコア）の辞書式で最小で、同点ならコマンド順で先 | choose_of 1006〜1008行 | 対応 | z3 | 未 |
| A6 | none と unknown のときは、値の分かる使えるコマンドが無い。none のときは値の分からないコマンドも無い | choose_of END | 安全 | z3 | 未 |
| A7 | none の時刻は、上限の枠のリセットの遅いほうを行ごとに取った値の最小。リセット時刻の分からない枠を持つ行は数えない | choose_of 979〜987行 | 対応 | z3 | 未 |
| A8 | スコアの計算でゼロや負の数で割らない | choose_of 989〜1007行 | 安全 | z3 | 未 |
| A9 | choose_of が unknown のとき、fallback_of は空でない名前を返し、それは値の分からないコマンド | fallback_of、issue #18 | 安全 | z3 | 未 |
| A10 | mask_fable は、Fable を見ないコマンドを候補から外さない（候補の集合を広げるだけ） | mask_fable、issue #43 | 安全 | z3 | 未 |
| A11 | auto_refresh_targets の名前は、どれも choose_of が値を使えないコマンド | auto_refresh_targets 1531行 | 対応 | z3 | 未 |
| A12 | トークンの期限切れの判定が usage_of・token_valid・refresh_one で一致する | usage_of 837行、token_valid 1540行、refresh_one 1441・1466行 | 対応 | z3 | 未 |

### U. 使用率と控え（usage_of 831行、usage_row 882行、collect_usage 915行、auto_refresh 1548行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| U1 | 控えのリセット時刻を過ぎた枠は、使用率 0 とリセット時刻 0 で出す | usage_row 898〜900行 | 対応 | 有界検査 | 未 |
| U2 | トークンの期限が切れていれば、使用率の API を呼ばない | usage_of 837行、issue #17 | 安全 | 有界検査 | 未 |
| U3 | collect_usage は1コマンド1行を、コマンド順で出す | collect_usage | 対応 | 有界検査 | 未 |
| U4 | auto_refresh は行の数と並びを変えず、トークンが期限内になったコマンドの行だけを取り直す | auto_refresh | 対応 | 有界検査 | 未 |

### R. cam refresh（refresh_one 1425〜1524行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| R1 | 期限の5分前より前は claude を走らせない | refresh_one 1441行 | 安全 | 有界検査 | 未 |
| R2 | 期限の前に、同じ設定ディレクトリの claude が動いていれば走らせない | refresh_one 1464〜1470行、issue #37 | 安全 | 有界検査 | 未 |
| R3 | ロック（.oauth_refresh.lock、<dir>.lock）があれば走らせない | refresh_one 1474行 | 安全 | 有界検査 | 未 |
| R4 | 同じコマンドの claude は10分に1回まで | refresh_one 1449〜1453・1490行 | 排他 | 有界検査、TLA+ | 未 |
| R5 | refresh token の期限切れか期限不明なら走らせない | refresh_one 1445行 | 安全 | 有界検査 | 未 |
| R6 | claude は空の一時フォルダで、セッションから継いだ変数を消して走らせる | refresh_one 1495〜1509行 | 安全 | 有界検査 | 未 |

### S. 同期（sync_profile 180行〜sync_claude_json 598行、trust_cwd 607行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| S1 | ロックを取れた同期の後、ログイン済みの全プロファイルの mcpServers は大元と同じ | sync_all_claude_json、README 8行〜 | 収束 | 有界検査 | 未 |
| S2 | プロファイルで足した MCP（大元にも台帳にも無い名前）は消えない | SYNC_PLAN 256〜259行、adopt_profile_mcp、tests/mcp_sync_test.sh 2 | 保存 | 有界検査 | 未 |
| S3 | 大元から消した MCP（台帳にある名前）は大元に戻ってこない | SYNC_PLAN 258行 | 安全 | 有界検査 | 未 |
| S4 | 信頼済みのフォルダは減らず、同期の後は全ログイン済みプロファイルに全部の和が入る | SYNC_PLAN 260行、sync_claude_json 591行 | 保存、収束 | 有界検査 | 未 |
| S5 | 何も変わっていなければ、2回目の同期はどのファイルも書かない | apply_sync_plan の説明、issue #26 | 冪等 | 有界検査 | 未 |
| S6 | SYNC_PLAN の書くファイルの一覧と、sync_claude_json が中身を変えるファイルが一致する | SYNC_PLAN の説明 244〜245行 | 対応 | 有界検査 | 未 |
| S7 | ロックを取れた同期の後、大元と全プロファイルで共通の項目（/config の項目、ローカル MCP、githubRepoPaths、外部 include の承認）がそろう | SHARE_PLAN、issue #45 | 収束 | 有界検査 | 未 |
| S8 | 1つのファイルだけで変えた共通の項目は、そのファイルの値が全部に写る（前の値に戻されない） | SHARE_PLAN 283〜286行 | 保存 | 有界検査 | 未 |
| S9 | 同期は、管理しない値（oauthAccount など、共通の項目・MCP・信頼済みフォルダ以外）を変えない | sync_claude_json、apply_share | 保存 | 有界検査 | 未 |
| S10 | 同期のロック（~/.cam/.sync.lock）は、同時に2つの cam が持たない | sync_all_claude_json 210〜227行、README 46行 | 排他 | TLA+、再現 | 未 |
| S11 | 古いロックがあっても、同期は止まらずに進む | sync_all_claude_json 212行 | 停止 | 再現 | 未 |
| S12 | cam と Claude Code の .claude.json の書き込みが重なっても、値は消えない | sync_claude_json、trust_cwd、README 76行 | 保存 | 再現 | 未 |
| S13 | プロファイルにあった実体は捨てず、~/.claude か .cam-replaced に移す | adopt 156〜177行 | 保存 | 有界検査 | 未 |
| S14 | アカウントごとの名前（PER_ACCOUNT）は ~/.claude へのリンクにならず、それ以外の名前は ~/.claude へのリンクになる | sync_profile、unlink_per_account、PER_ACCOUNT 74行 | 安全 | 有界検査 | 未 |
| S15 | cam が書く .claude.json は、一時ファイルから mv で置き換え（読み手は書きかけを見ない）、権限は 600 | sync_claude_json、trust_cwd、adopt_write_master | 原子性 | 論証、有界検査 | 未 |
| S16 | settings.json の model に本人が選んだモデルは、cam が書き換えない | model_plan 354〜365行、apply_model_plan | 保存 | 有界検査、再現 | 未 |
| S17 | trust_cwd の後、全ファイルで、起動したフォルダから Claude Code がたどる範囲のどこかが信頼済み。ホームフォルダは書かない | trust_cwd 600〜647行、issue #24 | 安全 | 有界検査 | 未 |

### L. コマンドの管理と起動（cmd_add 713行、cmd_remove 779行、upgrade_launchers 678行、cmd_auto 1345行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| L1 | cam remove は cam 本体を消さない | cmd_remove。cmd_add 725行と cmd_refresh 1574行は cam を断る | 安全 | 再現 | 未 |
| L2 | cam remove はプロファイルの外を消さない（名前の正規表現が / と .. を通さない） | valid_name 96行、cmd_remove 787行 | 安全 | z3 | 未 |
| L3 | upgrade_launchers は cam が作った起動用コマンドだけを書き換える | upgrade_launchers 686〜690行 | 安全 | 有界検査 | 未 |
| L4 | cam auto と cam usage は、どの環境変数の組でも終わる | watches_fable 1286〜1298行 | 停止 | 再現 | 未 |
| L5 | Fable の名前を含むモデルでは、Fable の週枠を必ず見る | watches_fable、issue #43 | 安全 | 有界検査 | 未 |

### E. cam re（perm_of_args 1630行、re_record 1677行、cmd_re 1804行）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| E1 | cam re が足す権限の指定は、元のセッションが付けていたものに含まれる（前より強い権限にならない） | perm_of_args の説明 1629行 | 安全 | 有界検査 | 未 |
| E2 | 記録から claude に渡す語は RE_PERM_WORDS に合うものだけ | cmd_re 1842〜1844行 | 安全 | z3 | 未 |
| E3 | cam re は、動いているセッションと、別のシェルが同じ tty を使い回した記録を開かない | cmd_re 1826〜1830・1854行 | 安全 | 有界検査 | 未 |

### B. CamBar（menubar/Sources/CamBar/main.swift、Poll.swift）

| ID | 不変条件 | 根拠 | 種類 | 道具 | 判定 |
|---|---|---|---|---|---|
| B1 | --refresh を付けた cam は同時に1つまで | main.swift refresh()・finished() | 排他 | TLA+ | 未 |
| B2 | 更新中の表示（refreshingNow が空でない）は、--refresh の cam が動いている間だけ | main.swift received()・finished() | 対応 | TLA+ | 未 |
| B3 | 前の回の JSON や終了で、次の回の「読み取り中」を消さない。cam が終われば「読み取り中」は必ず消える | main.swift pollCount | 安全、活性 | TLA+ | 未 |
| B4 | 画面が消えているか、スリープの通知の後は --refresh を付けない | Poll.swift DisplayState、Cam.poll | 安全 | 有界検査 | 未 |
| B5 | cam usage --json の出力は、どれも CamBar の Usage として読める | usage_json 1075行、main.swift Usage | 対応 | 有界検査 | 未 |
| B6 | CamBar の staleSeconds は cam の STALE_SECONDS と同じ値 | main.swift staleSeconds、cam 91行 | 対応 | grep | 未 |
| B7 | CamBar が「古い控え」として5時間枠を「不明」と出すコマンドは、cam が値の分からないコマンドとして扱ったものと一致する | main.swift isStale、choose_of 976行、usage_json 1100行 | 対応 | 再現 | 未 |
| B8 | CamBar のタイトルは、JSON の best とその five_hour。best は choice が normal か fallback のときの choose_of の結果 | menuTitle、usage_json 1102行 | 対応 | 有界検査 | 未 |
