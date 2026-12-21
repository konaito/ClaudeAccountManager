# Claude Account Manager (cam)

cam は、1台の Mac で Claude Code をアカウントごとのコマンドで起動するための bash スクリプトです。`ceo` と打つと ceo@fybe.jp で、`claude` と打つと既定のアカウントで起動し、2つは別のターミナルで同時に動かせます。

仕組みは公式ドキュメントの「Log in with multiple accounts」にある `CLAUDE_CONFIG_DIR` です。アカウントの自動切り替えはしません。
https://code.claude.com/docs/en/authentication

## 何が分かれて何が共通か

cam は、どのアカウントのトークンを使うか（ログインと使用量の枠）以外を、全プロファイルと既定の `claude`（`~/.claude.json`）で共通にします（#45）。

アカウントごとに分かれるもの:

- ログイン（macOS の Keychain の項目は `CLAUDE_CONFIG_DIR` ごとに別になる）と使用量の枠
- MCP サーバーの OAuth のログイン（下の「MCP のログインを分けたままにする理由」）と、その認証状態（`mcp-needs-auth-cache.json`）
- `.claude.json` のうち、下の「共通にする `.claude.json` の項目」に無いもの。ログイン中のアカウント情報（`oauthAccount`）、`userID`、`machineID`、利用の記録（`numStartups`、`skillUsage`、`tipsHistory` などの tips 系、`cached*` など）がここに入ります
- `.claude.json` の控えの `backups`
- 組織ごとの値（`policy-limits.json`、`remote-settings.json`）
- Claude Code が設定ディレクトリに作る lock（`*.lock` と `*.lock.*`。`.oauth_refresh.lock` とその `.owner`、`mcp-refresh-*.lock`、`computer-use.lock`、`server.lock` など）
- cam がプロファイルの実体を `~/.claude` へ移すときの残し場所（`.cam-replaced`）。`~/.claude` に `.cam-replaced` があっても、取り込まず、リンクも張りません

lock は Claude Code が作っては消すので、リンクで共有できません。`.oauth_refresh.lock` がリンクだと、Claude Code はトークン更新の lock を外せず（`ENOTDIR`）、約8時間でアクセストークンが切れて `/login` を求めます。`cam sync` は、前の版の cam がこれらの名前で張ったリンク（`~/.claude` を指すもの）を消します。相対パスで `~/.claude` を指すリンクも消します。実体のファイルやフォルダは消しません。

それ以外の `~/.claude` の中身は、全部シンボリックリンクで共通にします。設定、スキル、会話履歴に加えて、`sessions` も共通です。そのため、どのアカウントで起動したセッションからも、`ListAgents` と `SendMessage` でほかのセッションが見えます。

プロファイルに自分で張ったリンク（例: `settings.json` から dotfiles へのリンク）は、`~/.claude` の外を指していても張り替えません。そのアカウントだけ、その名前は共通になりません。共通に戻すときは、プロファイルのリンクを消します。次の `cam sync` で `~/.claude` へのリンクを張ります。

Claude Code が起動後に作るフォルダ（`sessions`、`session-env`、`teams`、`tasks` など）と、テーマの `themes`、出力スタイルの `output-styles` は、`~/.claude` に無くても先に作ってからリンクを張ります。どれか1つのプロファイルに書いたテーマも、全部のアカウントから読めます。プロファイルにすでに実体があるときは、中身を `~/.claude` に移してからリンクにします。`~/.claude` に同じ名前のものがあれば、捨てずにプロファイルの `.cam-replaced/<時刻>/` に残します。

ユーザーの MCP サーバーの正本は `~/.claude.json` の `mcpServers` です。cam は起動のたびに、次の順で同期します。

1. どれかのプロファイルの中で足された MCP（`claude mcp add --scope user` はプロファイルの `.claude.json` に書きます）を、`~/.claude.json` に取り込みます。同じ名前で中身が違うときは `~/.claude.json` を残します
2. `~/.claude.json` の `mcpServers` を、ログイン済みの全プロファイルへ写します。起動するプロファイルだけでなく、ほかのプロファイルにも写します

MCP を消すときは `~/.claude.json` から消します（`env -u CLAUDE_CONFIG_DIR claude mcp remove -s user <名前>`）。次の同期で全プロファイルから消えます。プロファイルの中だけで消しても、`~/.claude.json` から戻ってきます。前の同期で配った名前は `~/.cam/mcp-distributed.json` に控えます。プロファイルにだけある名前は、控えにあれば「消されたもの」として捨て、控えに無ければ「足されたもの」として取り込みます。

フォルダを開いたときの「Yes, I trust this folder」の記録は `.claude.json` に入るので、そのままではアカウントごとに聞かれます。cam は起動のたびに、`~/.claude.json` と全プロファイルの `.claude.json` から信頼済みのフォルダを集め、ログイン済みの全プロファイルの `.claude.json` に写します。どれか1つのアカウントで信頼したフォルダは、次に cam でどれかのアカウントを起動したあと、どのアカウントでも聞かれません。この同期では、集めた信頼済みのフォルダを `--default` で作ったコマンド（`~/.claude`）の `~/.claude.json` には書き込みません。起動したフォルダだけは、下の `cam trust` が `~/.claude.json` にも書きます。

起動用コマンドは、claude を起動する前に、起動したフォルダを信頼済みにします。初めて開く git リポジトリでも、確認画面は出ません。書く先は `~/.claude.json` とログイン済みの全プロファイルの `.claude.json` で、`--default` のコマンドでも同じです。`--default` のコマンドは `cam trust` を呼びます。プロファイルのコマンドは `cam sync <名前> --trust` を1回だけ呼び、`cam trust` と同じ書き込みを同期と同じ1回の読み込みで済ませます（#84）。書いた結果は、`cam trust` の後に `cam sync <名前>` を呼んだときと同じです。例外は、共通の項目が2つのファイルで別々に変わっていたときです。前は `cam trust` の書き込みで変更時刻が新しくなり、`cam trust` が最後に書いたファイルの値が勝っていました。今は書く前の変更時刻で決めるので、後から変えた値が勝ちます。

プロファイルのコマンドは、起動するプロファイルの `.claude.json` を書いた時点で claude を起動します（#101）。ほかのプロファイルの `.claude.json` と `~/.claude.json` は、claude の起動の後に cam が裏で書きます。新しいフォルダで起動したときと、ほかのセッションが共通の項目を変えた後に、全部を書き終えるまで起動を待たせないためです。裏の cam は同期のロックを持ったまま書き、書き終えたらロックを手放します。続けて起動したコマンドは、前と同じくロックが空くのを待ちます。settings.json の model は、起動する claude が読むので、起動の前に書きます。プロファイルで足した MCP を `~/.claude.json` に取り込む回と、読めない `.claude.json` がある回は、前と同じく全部を書いてから起動します。直接打つ `cam sync <名前> [--trust]` も、全部を書いてから終わります。

裏の cam は端末に何も出さず、`~/.cam/sync-bg.log` に書きます。ログは 256KB を超えると、次の裏の同期の始めに末尾の 64KB だけを残します。終わり方は `~/.cam/sync-bg.state` に残ります。`status` は running、ok、failed のどれかで、`failures` は続けて失敗した回数、`last_error` と `last_error_at` は最後のエラーです。前回の裏の同期が失敗で終わったか途中で止まったときは、次に起動したときに claude の画面が出る前に `cam: 前回の裏の同期が失敗しました（~/.cam/sync-bg.log）` を1行出します。同じ失敗では1回だけ出します。

- Claude Code（2.1.332 と 2.1.340 で確認）は、起動したフォルダの実体のパスから上へたどって信頼済みのフォルダを探します。git リポジトリの中では、`.git`（フォルダかファイル）があるいちばん近いフォルダでたどるのを止めます。そのため `~/Documents` を信頼済みにしても、その下の git リポジトリには効きません
- `cam trust` は、git リポジトリの中ならそのいちばん上を、外なら起動したフォルダを書きます。worktree とサブモジュールでは、それぞれのフォルダをいちばん上とみなします
- Claude Code がたどる範囲のどれかがすでに信頼済みのファイルには、何も書きません
- ホームフォルダは書きません。ホームで起動したときは何も書きません。Claude Code も、ホームで起動したときの信頼は記録しないためです
- ホームに `.git` がある（dotfiles を `~/.git` で管理する）と、ホームの下の git でないフォルダでは、いちばん上がホームになります。このときは起動したフォルダを書きます（#70）。Claude Code 本体は、確認画面で信頼するとホームを記録します。`cam trust` は確認画面を出さずに書くので、起動したフォルダより広くは書きません
- 読めないファイルには書きません。書くときは一時ファイルに書いてから置き換えます

起動用コマンドは `cam sync` を呼ぶので、どれかのプロファイルを起動すると、前の版の cam が作った起動用コマンドを今の形に作り直します。作り直すのは、2行目の説明が cam の形のものだけです。作り直すときはファイルを丸ごと書き直すので、起動用コマンドに手で足した行は消えます。`~/.cam/bin` の起動用コマンドには、手で行を足さないでください。2行目を cam の形にした自作のスクリプトも、同じように作り直します。

動いているセッションは、起動したときに読んだ設定のままです。同期した内容は、そのアカウントを次に起動したときに使われます。同時に起動した cam が `~/.claude.json` を書き合わないよう、同期は `~/.cam/.sync.lock` で1つずつにします。ロックを取った cam は、ロックの中に自分の pid を書きます。ロックを消すのは、止まった cam の残りと分かったときだけです。

- pid のプロセスが無いロックは、すぐに消します。消す前に pid を読み直し、読んだ後に別の cam が取り直していたら消しません
- pid のプロセスが生きているロックは、何分たっていても消しません
- pid の無いロック（前の版の cam のもの、作った直後に止まった cam のもの）は、1分より古ければ消します
- 消すときは、別の排他（`~/.cam/.sync.break`）を取ってから、まだ止まった cam の残りかを確かめ直します。2つの cam が同じ古いロックを見ても、先に取り直した cam のロックは消しません
- pid が別のプロセスに使い回されると、止まった cam のロックを生きているとみなし、そのプロセスが終わるまで消しません
- 手放すときは、pid を入れたまま `~/.cam/.sync.lock.rel.<pid>` へ名前を変えてから消します。手放す途中のロックを、ほかの cam が消すことはありません（#77）
- 既知の制限: 確かめ直す役（`.sync.break`）を持ったまま止まった cam の残りがあり、cam が4つ以上同時に走ると、2つが同時にロックを持つ並びがモデル検査で見つかっています（#79）

約5秒待ってもロックを取れないときは、プロファイルで足した MCP の取り込みと共通の項目を飛ばし、大元の MCP と信頼済みフォルダを写すだけにします。このときも、プロファイルで足した MCP（大元にも台帳 `~/.cam/mcp-distributed.json` にも無い名前）は消さずに残し、次にロックを取れた同期で大元へ取り込みます。

`cam sync` は、大元と全プロファイルの `.claude.json` を jq で1回だけ読み、写す必要があるファイルだけを書きます。何も変わっていなければ、どのファイルも書きません。読めないファイルがあるときは、1つずつ読んで同期します。

### 共通にする `.claude.json` の項目

次のものは、`cam sync` のたびに `~/.claude.json` と、ログイン済みの全プロファイルの `.claude.json` でそろえます（#45）。

- `/config` の項目のうち、下の許可リストにあるもの
- フォルダごとのローカル MCP（`projects[パス].mcpServers`。`claude mcp add` の既定の `--scope local` が書く先）
- `githubRepoPaths`
- フォルダごとの CLAUDE.md の外部 include の承認（`projects[パス].hasClaudeMdExternalIncludesApproved`）

`/config` の項目の許可リストは、Claude Code 2.1.334 のバイナリにある、グローバル設定のキーの一覧から作りました。一覧から、利用の記録（`tipsHistory`、`hasUsedBackslashReturn`、`remoteDialogSeen`、`lspRecommendationIgnoredCount`、`hasCompletedClaudeInChromeOnboarding`、`shiftEnterKeyBindingInstalled`）、入れ方の記録（`installMethod`、`autoUpdatesProtectedForNative`）、認証にかかわるもの（`apiKeyHelper`、`env`）を除いています。許可リストに無いキーは写しません。

`autoUpdates`、`theme`、`verbose`、`preferredNotifChannel`、`editorMode`、`autoCompactEnabled`、`autoScrollEnabled`、`showTurnDuration`、`externalEditorContext`、`showMessageTimestamps`、`diffTool`、`todoFeatureEnabled`、`showExpandedTodos`、`briefTranscript`、`diffSidebarOpen`、`messageIdleNotifThresholdMs`、`autoConnectIde`、`autoInstallIdeExtension`、`fileCheckpointingEnabled`、`terminalProgressBarEnabled`、`showStatusInTerminalTab`、`taskCompleteNotifEnabled`、`inputNeededNotifEnabled`、`agentPushNotifEnabled`、`respectGitignore`、`claudeInChromeDefaultEnabled`、`lspRecommendationDisabled`、`lspRecommendationNeverPlugins`、`copyFullResponse`、`copyOnSelect`、`leftArrowOpensAgents`、`defaultToAgentsView`、`prStatusFooterEnabled`、`remoteControlAtStartup`、`autoUploadSessions`、`autoAddRemoteControlDaemonWorker`、`workflowSizeGuideline`

2.1.334 の `/config` は、`theme`、`preferredNotifChannel` などの多くの項目を `settings.json` に書きます。`settings.json` はリンクで共通なので、そちらはもともと全アカウントに効きます。`.claude.json` の同じ項目は、`settings.json` に無いときの代わりに読まれる古い置き場所です。cam は両方をそろえます。

どのファイルで変えても全部に効くように、前の同期でそろえた値を `~/.cam/shared-config.json` に控えます。決め方は次のとおりです。

- 控えにあるファイルのうち、項目の値が控えと違うものを「その項目を変えたファイル」とみなし、その値を全部に写します。既定に戻した項目（Claude Code は既定と同じ値をファイルから消します）も、消した状態を全部に写します
- 2つ以上のファイルで同じ項目が別々の値に変わっていたら、変更時刻が新しいファイルの値を使います
- 控えに無いファイル（新しく加わったプロファイル）の値は「変えたもの」とみなさず、共通の値で上書きします
- 控えが無い初回は、どこかのファイルにある値を全部に入れます
- `githubRepoPaths` も、リポジトリごとに同じ決め方で写します。Claude Code は、起動したパスを先頭へ移し、無くなったパスを消すので、その並びと削除も全部に効きます。控えが無い初回だけは、全ファイルの和にします
- 外部 include の承認は、どこかで承認したフォルダを全部で承認済みにします。承認を外したことは写しません
- 書くときは一時ファイルに書いてから置き換えます。書く直前にファイルを読み直し、足りない差分だけを当てます
- 共通の項目は、同期のロック（`~/.cam/.sync.lock`）を取れたときだけ書きます。読めない `.claude.json` があるときは、共通の項目の同期を飛ばします

動いているセッションの Claude Code も `.claude.json` を書きます。Claude Code は自分のロックの中でファイルを読み直してから書くので、ふだんは cam の書いた値を古い値で戻しません。cam の書き込みと Claude Code の書き込みがちょうど重なると、cam の書いた値が古い値に戻ることがあります。MCP の同期では大元が勝つので、こうして古い値に戻ったファイルは次の同期で直ります。共通の項目では、控えと違う値を「変えたもの」とみなすので、古い値に戻ったファイルがあると、その古い値が全部に写ります。

逆に、cam がファイルを読んでから置き換えるまでの間に Claude Code が書いた値を、cam の置き換えで消さないようにしています（#56）。`cam sync`、`cam trust`、取り込んだ MCP を `~/.claude.json` に書くときのどれも、一時ファイルを作った後、置き換える直前にファイルを読み直します。読んだときと中身が違えば置き換えず、読み直した中身に MCP と信頼済みフォルダを当て直します。3回続けて書き換わっていたら、そのファイルは今回は書きません。共通の項目は、読み直した後は当てずに次の同期に回します。このときは控え（`~/.cam/shared-config.json`）も前のままにし、次の同期で、変えたファイルの値を全部に写します。

次の重なりは防げず、消えた値は次の同期でも戻りません。

- 読み直してから置き換えるまでの間（ミリ秒ほど）に Claude Code が書いた値。cam は Claude Code のロック（`<設定ファイル>.lock`）を取らないためです
- 共通の項目で、同期の始めに全ファイルを読んでから書くまでの間に、そのファイルで変えた値。始めに読んだ値で上書きし、控えもその値にするためです

### /model と effort

`/model` で選んだモデルは `settings.json` の `model` に入るので、`settings.json` のリンクで全アカウントに効きます。ただし `/model` で既定を選ぶと、Claude Code は `model` を消し、そのとき動いているアカウントの側の保存（`/model` の保存）も消します。ほかのアカウントの保存は残るので、ほかのアカウントでは、それぞれの `/model` の保存が効いてしまいます（下の「起動するモデルの決め方」の5）。

そのため `cam sync` は、`settings.json` に `model` が無ければ、Claude Code の既定のモデルを `model` に書きます。既定のモデルは、Claude Code の公開カタログの控え（`cache/model-catalog/published-*.json`）の `global_default` の値です。書いた値は `~/.cam/model-pin` に控えます。

- `model` が控えと同じなら cam が書いたものとして扱い、既定のモデルが変わったら新しい値に書き換えます
- `model` が控えと違えば本人が選んだものなので、控えを消して、それからは触りません
- 既定のモデルが分からないとき（カタログの控えが無い、読めない）は書きません
- 本人が `/model` で、cam の控えと同じモデルをはっきり選んだときは、cam が書いたものと見分けられません。そのモデルは、既定のモデルが変わると一緒に変わります
- `settings.json` がリンク（dotfiles など）でも、リンクは残して指す先の実体を書きます

`settings.json` の `model` に `"default"` を書く方法はとりませんでした。2.1.334 で、偽の API キーと空の設定ディレクトリで起動して試すと、起動の行（init）のモデルが `default` のままでした。どのモデルとして扱われるかは確かめられていません。

effort は、Claude Code 2.1.334 のバイナリで次の順に決まります（バイナリを読んだ範囲）。先に当たったものを使います。

1. 環境変数 `CLAUDE_CODE_EFFORT_LEVEL`
2. そのセッションの `/effort` と `--effort`
3. settings の `modelSettings.<モデル>.effortLevel`
4. ユーザー以外の settings（managed、プロジェクトなど）の `effortLevel`
5. ユーザーの `settings.json` の `effortLevel`。2.1.334 では、古いモデル（`claude-opus-5`、`claude-fable-5-1` まで）にだけ効きます。`claude-opus-5-5` と `claude-fable-5-2` には効きません
6. 組織の既定、モデルの既定（カタログの `default_effort`）、無ければ `high`

`/effort` は、選んだ値を `settings.json` の `modelSettings.<モデル>.effortLevel` に書きます。`settings.json` はリンクで共通なので、effort はもともと全アカウントに効きます。アカウントの側の保存（`cache/model-catalog/*-cc.json` の `thinking_by_model`）は、2.1.334 のバイナリではスキーマに出てくるだけで、読むコードが見つかりませんでした。2026-12-03 に手元の会話の記録（`api-request` の `output_config.effort`）を数えました。直近10時間の Fable 5.2 の要求 2705 件は、すべて `xhigh` でした。`settings.json` は `modelSettings.claude-fable-5-2.effortLevel` が `xhigh`、全体の `effortLevel` が `high` で、どのアカウントの側の保存も `medium` です。記録と同じなのは `modelSettings` だけです。Opus 5.5 の要求 1702 件のうち 1701 件は `high` で、`modelSettings.claude-opus-5-5.effortLevel` と同じでした。残りの1件（`xhigh`）は、ほぼ Fable 5.2 で動いていたセッションで、会話の要約の直後に1回だけ Opus 5.5 になった要求です。Fable 5.2 の effort を引き継いだものと見ていますが、確かめていません。

### MCP のログインを分けたままにする理由

MCP サーバーの OAuth のログイン（Keychain の `Claude Code-credentials[-<設定ディレクトリの sha256 の先頭8字>]` の `mcpOAuth`）は、そろえません。

- `mcpOAuth` は、アカウントのログイン（`claudeAiOauth`）と同じ Keychain の項目に入っています。cam が読んで直して書くあいだに Claude Code がログインのトークンを更新すると、更新後のトークンを古い値で上書きしてログインが切れます
- 1つの MCP のトークンを複数のプロファイルで同時に使うと、プロファイルごとに別々に更新します。リフレッシュトークンを使うたびに入れ替え、使い回しを見つけると失効させるサーバーでは、トークンごと失効します

そのため、MCP サーバーのログインは、プロファイルごとに1回ずつ要ります。

### 同期されない起動のしかた

- `--default` で作ったコマンドと、cam を通さない `claude` は `cam sync` を走らせません。`~/.claude.json` には、どれかのプロファイルを起動したときの同期で書きます
- Specter の子は `cam auto` で起動するので、起動用コマンドの `cam sync` を通ります
- ccn の子は、cam のプロファイルを選んだときに起動の前に `cam sync <名前>` を呼びます（5秒で打ち切り）。`--default` のコマンドを選んだときは呼びません

## 置き場所

- このリポジトリ: `cam` 本体
- `~/.cam/bin/`: `cam` 本体へのリンクと、`cam add` で作った起動用コマンド（PATH に入れる）
- `~/.cam/profiles/<名前>/`: 各アカウントの `CLAUDE_CONFIG_DIR`。ログイン情報が入るので git には入れない

## 入れ方

```bash
mkdir -p ~/.cam/bin
ln -s ~/Documents/cam/cam ~/.cam/bin/cam
echo 'export PATH="$HOME/.cam/bin:$PATH"' >> ~/.zshrc
```

## 使い方

```bash
cam add ceo            # ~/.cam/profiles/ceo と ceo コマンドを作り、ログインして起動する
cam add cto --no-login # 作るだけで、ログインと起動はしない
cam add cto            # 既にあるコマンドなら、そのアカウントでログインし直して起動する
ceo                    # 2回目からはコマンドだけで起動する
cam add coo --default  # ~/.claude のログインで起動する coo コマンドを作る
cam list               # コマンドとログイン中のアカウント
cam auto               # 7日枠の保護枠を残せるコマンドから選んで起動する
cam re                 # この端末で最後に閉じたセッションを、cam auto が選んだコマンドで再開する
cam usage              # 各コマンドの使用率と、cam auto が選ぶコマンド（--json でメニューバー用）
cam usage --json --refresh  # メニューバー用。期限切れで値の分からないコマンドを更新してから出す
cam others             # Codex・agy・Grok のプランの使用枠（--json でメニューバー用。cam auto は見ない）
cam refresh            # 期限切れのトークンを Claude Code 本体に更新させる（名前を付けるとそのコマンドだけ）
cam sync ceo           # 共有リンクと MCP を同期する（起動時にも自動で行う）
cam sync ceo --trust   # 同期と cam trust を1回の読み込みで行う（起動用コマンドが使う）
cam trust              # 今のフォルダを全アカウントで信頼済みにする（起動時にも自動で行う）
cam token ceo          # claude setup-token のトークンを標準入力から入れ、ceo をそのトークンで起動する（「setup-token で起動する」）
cam remove ceo         # コマンドとプロファイルを消す
```

既存のコマンドと同じ名前（`ls` など）は作れません。

`cam add` は `claude auth login` でブラウザのログインを開き、通ったらそのまま Claude Code を起動します。端末から実行していないときはログインせず、手順だけを表示します。

## cam auto の選び方

`cam auto` は各コマンドの使用率を調べ、7日枠（Weekly）を使い切るコマンドを出さないように選んで起動します。引数はそのまま `claude` に渡します。5時間枠はすぐ戻りますが、7日枠を使い切ったコマンドは長いあいだ使えません。そのため、7日枠に一定の残り（保護枠）を残せるコマンドを優先します。

7日枠には、全モデルの週枠とは別に Fable の週枠があります（#41）。Fable で動くセッションは、Fable の週枠が100%のコマンドで起動すると、最初のメッセージで「You've hit your Fable limit」と出て止まります。そのため `cam auto` は、起動するモデルが Fable のコマンドでは Fable の週枠も7日枠として扱います。Fable 以外のモデルで起動するコマンドでは、Fable の週枠を見ません（#43）。決め方は「起動するモデルの決め方」に書きました。

使用率は全コマンドぶんを同時に調べます。選んだコマンドを起動する前に、起動するモデルとその出所を「cam: モデル: claude-opus-5-5（/model の保存）。Fable の週枠は見ない」のように1行だけ表示します。保護枠を使うとき、使えるコマンドが無いとき、使用率を判定できないときは、そのことも表示します。

選び方は次のとおりです。H は5時間枠の残り、W は7日枠の残りで、どちらも `1 − 使用率` です。7日枠は全モデルの週枠で、Fable の週枠を見るコマンドでは Fable の週枠も7日枠に入れます。Fable で使った量は全モデルの週枠にも数えられるので、`cam auto` は見ている7日枠のどれでも保護枠を残します（#61）。使用率の API の `weekly_scoped_shares` には、Fable で使った量が全モデルの週枠の何%にあたるかが出ます。

1. 保護枠 R を、7日枠ごとに `0.15 × min(1, その枠のリセットまでの時間 / 24時間)` で決めます。リセットまで24時間以上あれば15%を残し、リセットが近づくほど小さくします。リセット時刻が分からない枠は15%にします
2. 次の作業で使う量を ΔH・ΔW として、`H ≥ ΔH` で、見ている7日枠のどれでも `W − ΔW ≥ R` のコマンドを通常候補にします。通常候補の中から、`3 × ΔW / (W − R) + ΔH / H` がいちばん小さいコマンドを選びます。この式の W と R は、残りの少ないほうの7日枠のものです。7日枠の余裕が少ないコマンドほど値が大きくなります
3. 通常候補が無いときは、5時間枠、全モデルの週枠、Fable の週枠がどれも100%未満のコマンドから保護枠を使って選びます。`W − R` が0以下になりうるので、`3 × ΔW / W + ΔH / H` で比べます。この式の W も、残りの少ないほうの7日枠のものです。その前に、次の作業ぶんが残っているコマンドを優先し、次に、使ってもどの7日枠でも新しく保護枠を割らないコマンドを優先します。保護枠を残しているコマンドの数を減らさないためです
4. 5時間枠、全モデルの週枠、Fable の週枠のどれかが100%のコマンドしか無いときは起動せず、いちばん早く戻るコマンドとその時刻を表示します

ΔH と ΔW は仮置きの値で、全コマンド共通の `ΔH = 0.10`（5時間枠の10%）、`ΔW = 0.02`（7日枠の2%）です。実際の消費量はまだ測っていません。0.15、24時間、3 と合わせて `cam` の冒頭の定数にまとめてあります。

- 使用率が取れないコマンドは、前回取れた値（控え）で比べます。ただし5時間より前に取った控えは使わず、使用率の分からないコマンドとして扱います。5時間枠がまるごと入れ替わり、控えの値と今の値が大きく違うことがあるためです
- 使用率が取れず控えも無いコマンドは候補から外します。使えるコマンドが無く、使用率の分からないコマンドが1つでもあるときは、使用率の分からないコマンドから選んで起動し、各コマンドが取れなかった理由を表示します。上限と分かっているコマンドは選びません。5時間より前の控えがあり、その5時間枠のリセット時刻を過ぎていて、7日枠が100%でないコマンドを先に選びます。その中では `--default` のコマンド、無ければ `cam list` の順で先のコマンドを選びます
- スコアが同じときは、`cam list` の順で先のコマンドを選びます
- Fable の週枠が分からないコマンド（Fable の週枠の無いプラン、前の版の cam が書いた控え）は、5時間枠と全モデルの週枠だけで比べます
- `cam usage` の「cam auto:」の行と `cam usage --json` の `best` は、今のフォルダで引数を付けずに `cam auto` を打ったときの選び方です

### 起動するモデルの決め方

`cam auto` は、claude を起動する前に、Claude Code が使うモデルをコマンドごとに決めます。決まりは Claude Code 2.1.334 のバイナリと公式の文書（[model-config](https://code.claude.com/docs/en/model-config)、[settings](https://code.claude.com/docs/en/settings)）で確かめました。先に当たったものを使います。

1. 引数の `--model`。`default` のときは 5 から見ます
2. `--resume <ID>` で、`--model` も `ANTHROPIC_MODEL`・`ANTHROPIC_DEFAULT_*_MODEL` も無いときは、その会話の最後の応答のモデルです。Claude Code は再開した会話のモデルに戻します。`cam re` もこの形で起動します
3. 環境変数 `ANTHROPIC_MODEL`
4. settings の `model`。managed、組織の設定、今のフォルダの `.claude/settings.local.json`、`.claude/settings.json`、ユーザーの `settings.json` の順に見ます。settings の `env.ANTHROPIC_MODEL` は `model` より先です
5. `/model` の保存。`/model` は選んだモデルを `settings.json` の `model` に書き、アカウントの側にも保存します（文書は Enterprise の場合として書いています。手元の5アカウントでは、どれもアカウントの側の控えがありました）。既定（Opus 5.5 (default)）を選ぶと `settings.json` の `model` は消え、アカウントの側だけに残ります。cam は手元の控え `cache/model-catalog/<組織の UUID>-<アカウントの UUID の sha256 の先頭12字>-cc.json` の `.catalog.state` から、`selection_source` が `user_setting` のときの `model` を読みます。控えは Claude Code が起動したときに更新されるので、別の機械で `/model` を変えた直後は古いことがあります。`cam sync` は、`settings.json` に `model` が無いと既定のモデルを書くので（「/model と effort」）、cam で起動していればここまで来ません
6. 環境変数 `ANTHROPIC_DEFAULT_MODEL`、無ければ Claude Code の既定です。文書に「No Fable model is the account-type default on any plan or provider」とあるので、既定は Fable として扱いません

決まったモデルの名前に fable が入るときと、知らない名前（`best` など）のときは、Fable の週枠を見ます。opus・sonnet・haiku・opusplan・default のときは見ません。`opus` などの別名は、`ANTHROPIC_DEFAULT_OPUS_MODEL` などがあればその値で判断します。

次のときはモデルを決めず、前と同じように Fable の週枠も見ます。

- `--agent`、`--settings`、`--setting-sources` を付けたとき。settings に `agent` があるとき
- 再開する会話が決まらないとき（`-c`、ID の無い `--resume`、会話の記録が見つからない）
- 組織の既定モデルがあるとき
- `/model` の保存の控えが無いとき、読めないとき

`cam usage` には「モデル: ceo・coo は claude-opus-5-5（/model の保存）、shared は claude-fable-5-2（/model の保存）。Fable の週枠を見るのは shared」のように1行出します。`cam usage --json` には、アカウントごとに `model`（決まらなければ null）、`model_source`（出所か、決まらないわけ）、`watches_fable`（Fable の週枠を見るか）を出します。

使用率は、Claude Code が Keychain に保存したログインのトークンで `https://api.anthropic.com/api/oauth/usage` を呼んで取ります。この API は公開されていないので、仕様が変わると `cam auto` だけ動かなくなります。Fable の週枠は、応答の `limits` のうち `kind` が `weekly_scoped` で `scope.model.display_name` が `Fable` の行の `percent_precise`（無ければ `percent`）と `resets_at` から取ります（2026-12-02 に5アカウントの応答で確認）。`limits` が無いときや形が違うときは、Fable の週枠だけを「分からない」とし、5時間枠と全モデルの週枠はそのまま使います。トークンの期限が切れているコマンドは、一度そのコマンドを起動するか、`cam refresh <名前>` を実行すると Claude Code が更新します。期限切れのトークンでも API は 429 を返すことがあるので、Keychain の expiresAt で期限を確かめ、切れていれば API を呼ばずに「トークンの期限切れ」と出します。このときも控えがあれば控えの値を使い、期限切れの理由を一緒に出します。期限切れのコマンドも、起動すれば Claude Code がトークンを更新するので、5時間以内の控えなら `cam auto` の候補にします。Keychain には同じ項目名で acct の違う項目ができることがあるので、先に acct がログインユーザー名の項目を読み、トークンが無ければ acct を指定せずに読みます。

この API は、低い頻度で呼んでも 429（Rate limited）を返すことがあります。そのため、取れた値はコマンドごとに `~/.cam/usage-cache/<名前>` に控えておき、取れないときは控えを使います。控えは1行で「5時間枠 7日枠 5時間枠のリセット 7日枠のリセット 取った時刻 Fable の週枠 Fable の週枠のリセット」です。前の版が書いた5列の控えも読み、Fable の週枠は分からないものとして扱います。`cam usage` では、控えの値に「◯時◯分時点の値」と付け、5時間より前の控えには「cam auto では使わない」と付けます。控えのリセット時刻を過ぎた枠は、使用率を 0% として扱います。

`cam auto` と `cam usage` は、60秒以内に取った控えがあれば、そのコマンドの Keychain も API も読まずに控えの値を返します（#51）。子のセッションを続けて立てるときのように、続けて呼ぶ間の待ちを省くためです。

- 控えの値は、今取った値と同じに扱い、`cam auto` の選び方にもそのまま使います
- `cam usage` では、控えから返した行に「※ 12秒前に取った値」のように付けます。`cam usage --json` では `status` は `ok` のままで、`as_of` が控えを取った時刻になり、`from_cache` が `true` になります。`from_cache` は、API が取れずに控えを出した `cached` の行でも `true` です
- 時間は環境変数 `CAM_USAGE_FRESH_SECONDS`（秒）で変えられます。`0` なら控えを使わず毎回 API を呼びます。数字でない値は無視して60秒にします
- `cam usage --json --refresh`（CamBar が使う）と、`cam auto` がトークンを更新した後の取り直しは、控えを使わず API を呼び、取れた値で控えを書きます
- 次の控えは使わずに API を呼びます。取った時刻が今より先のもの（時計が戻ったとき）、列の数が7でないものや数でない欄があるもの（壊れた控え、前の版の5列の控え）、リセット時刻を過ぎた枠があるものです。どれも API を1回呼べば控えが書き直されます
- 控えから返したときは控えを書き直しません。書き直すと取った時刻が延び、API を呼ばないまま古い値を返し続けるためです
- `cam refresh` はトークンを更新するだけで使用率を読まないので、この控えとはかかわりません。更新の直後も、60秒以内の控えは更新前のトークンで取った正しい値です

## cam refresh

`cam refresh` は、トークンの期限が切れたコマンドで Claude Code を1回走らせ、Claude Code 本体にトークンを更新させます。cam は refresh のエンドポイントを呼ばず、Keychain にも書きません。

```bash
cam refresh            # 期限切れか期限5分以内のコマンドを全部、1つずつ順に更新する
cam refresh shared     # shared だけを更新する
```

走らせるのは次のコマンドです。作業フォルダは空の一時フォルダにし、標準入力は渡しません。

```bash
env -u <消す変数...> CLAUDE_CONFIG_DIR=<プロファイル> claude -p /usage --output-format json --tools "" \
  --strict-mcp-config --setting-sources "" --no-session-persistence --debug-file ~/.cam/refresh-log/<名前>/debug.log
```

- `--default` のコマンドは、`CLAUDE_CONFIG_DIR` を付けずに走らせます。ロックと動いている claude は `~/.claude` で見ます
- 消す変数は、`ANTHROPIC_` と `CLAUDE_CODE_` と `CLAUDE_PLUGIN_` で始まる変数、`CLAUDECODE`、`CLAUDE_PID`、`CLAUDE_EFFORT`、`CLAUDE_CONFIG_DIR`、`CLAUDE_ENV_FILE` です。Claude Code のセッションの中から呼んだときに、セッションのトークンや設定を引き継がないためです
- 外から打ち切りません。打ち切ると、更新を送ったのに保存しないまま終わることがあるためです。走っている途中に Ctrl-C で止めないでください

走らせると次のことが起きます。2026-11-28 に Claude Code 2.1.332 の shared で1回試した結果です（#23）。版や機能フラグが変わると変わることがあります。

- 推論は呼びません。`/usage` は `-p` ではモデルに聞かずに答えるコマンドで、出力は `num_turns: 0`、`total_cost_usd: 0` でした。5時間の枠は、この実行では始まっていないと読めました（1回の観察からの読みです）
- アクセストークンは更新した時刻の8時間後まで延びました
- refresh token はサーバーで差し替わりました。前の refresh token は使えなくなったと考えてください。`refreshTokenExpiresAt` は延びませんでした
- 1回あたり数秒かかります。初めて走らせるプロファイルでは、プラグインのマーケットプレイスの取得で長くなることがあります

次のときは走らせず、飛ばした理由を出します。

- 期限まで5分より先のとき。本体は期限の5分前まで更新しないので、走らせても延びません
- トークンが無いとき、期限（`expiresAt`）が分からないとき
- `refreshTokenExpiresAt` を過ぎているか分からないとき。そのコマンドを起動して `/login` してください
- 同じコマンドを10分以内に試したとき。試した時刻は `~/.cam/refresh-at/<名前>` に残します。失敗も数えます
- 期限の前（期限の5分前から期限まで）で、そのコマンドの claude が動いているとき。`ps eww` で、実行ファイルの名前が `claude` で `CLAUDE_CONFIG_DIR` がそのプロファイルのプロセスを探します。期限までは、動いている claude が自分でトークンを更新することがあります
- ロック（`<プロファイル>/.oauth_refresh.lock` か `<プロファイル>.lock`）があるとき

期限を過ぎたコマンドは、そのコマンドの claude が動いていても走らせます（#37）。開いたまま何も送っていない claude は、トークンを更新しません。期限が切れて控えが5時間より古くなったコマンドは、`cam auto` の候補から外れます。候補に出ないコマンドでは何も送らないので、待っても更新されません。10分に1回まで、ロックがあれば飛ばす、という決まりは、claude が動いているときも同じです。走らせたときは、結果の行に動いていた claude の数を残します。更新されなかったときと、資格情報が空になったときの行にも同じ形で残します。

```
shared     更新した（期限 12/3 04:40 まで。claude が 3 個動いていた）
```

claude が動いている状態での更新は、本物ではまだ試していません。Claude Code 2.1.332 のコードを読んだ範囲では、更新は本体が自分のロックの下で行い、開いているセッションは次に使うときに Keychain を読み直して新しい組を使います（#19）。この読みが外れると、そのコマンドの資格情報が空になり、開いている全部のセッションで `/login` が要ります。元の動きに戻すには、#37 のコミットを revert して `~/Documents/cam` で `git pull` します。

`claude` が PATH に見つからないときは、走らせずに「走らせなかった: claude が見つからない」と出し、更新されなかったものとして数えます。このときは試した時刻を残しません。残すと、走らせていないのに次の10分は試せなくなるためです（#32）。

成否は、走らせた後に Keychain の `expiresAt` を読み直し、延びたかで決めます。終了コードは使いません。結果はコマンドごとに1行ずつ出し、1つでも更新されなかったら終了コード 1 で終わります。最後に走らせたときの debug ログと出力は `~/.cam/refresh-log/<名前>/` に残します。資格情報が空になったときは、そのコマンドを起動して `/login` してください。

`cam auto` とメニューバーの CamBar も、同じ手順で更新します。更新する条件は、次の2つの節のとおりです。

### cam auto での更新

`cam auto` は、使用率を集めて選んだ結果が「通常候補が無い」ときだけ、トークンの期限が切れたコマンドを `cam refresh` と同じ手順で更新してから選び直します（#29）。

更新を走らせるのは、次の2つがそろったときです。

- 選んだ結果が、保護枠を使う候補（`cam usage --json` の `choice` が `fallback`）か、判定できない（`unknown`）
- 期限切れのコマンドのうち、選ぶときに値を使えないものがある。値を使えないのは、使用率が取れず控えも無いときと、控えが5時間より前のときです

次のときは走らせません。

- 通常候補がある（`normal`）とき。期限切れのコマンドを更新しても、すでに保護枠を残せるコマンドを選べるためです
- 全部が上限と分かっている（`none`）とき。このときは値の分からないコマンドが無いので、期限切れで対象になるコマンドもありません
- 期限切れでも5時間以内の控えがあるとき。`cam auto` は控えの値で選ぶので、更新しても選ぶ結果は変わりません。このコマンドは CamBar が更新します（次の節）
- ログインの期限（`refreshTokenExpiresAt`）を過ぎたとき。更新できないので、`/login` が要ると表示します
- `cam usage` と `cam usage --json`。どちらも読むだけです。メニューバーからの更新は `cam usage --json --refresh` で行います（次の節）

対象のコマンドは、コマンド順に1つずつ更新します。10分に1回まで、ロックがあれば飛ばす、外から打ち切らない、成否は `expiresAt` で見る、という決まりは `cam refresh` と同じです。対象は期限を過ぎたコマンドだけなので、そのコマンドの claude が動いていても更新します（#37）。更新している間は、コマンドごとに次の1行を標準エラーに出します。

```
cam: shared のトークンが期限切れなので更新します（cam refresh shared、1つ数秒）… 更新した（期限 11/28 20:00 まで）
```

`cam usage` の「cam auto:」の行と `cam usage --json` の `best` は、更新する前の選び方です。上の条件で更新が走る場面では、実際の `cam auto` が選ぶコマンドと違うことがあります。

更新の後でトークンが期限内になったコマンドだけ、使用率を取り直して選び直します。飛ばしたときと更新されなかったときも `cam auto` は止めず、更新しなかったときと同じ選び方で起動します。

更新を走らせる場面では、`cam auto` の起動が1コマンドあたり数秒遅くなります。#23 の shared の実測では約7秒でした。期限切れのコマンドが3つあれば、約20秒待つことになります。`cam auto` を2つほぼ同時に走らせると、同じコマンドの更新が2回走ることがあります。試した時刻（`~/.cam/refresh-at/<名前>`）は claude を走らせる前に書くので、数秒ずれていれば後のほうは飛ばします。cam はこのためのロックを作りません。

### メニューバーからの更新

メニューバーの CamBar は、画面がついている間、`cam usage --json --refresh` を5分ごとに呼びます（#32）。この入口は、トークンの期限切れのコマンドを `cam refresh` と同じ手順で更新します。

対象は、トークンの期限（`expiresAt`）を過ぎ、ログインの期限（`refreshTokenExpiresAt`）は過ぎていないコマンド全部です（#94）。控えの古さは見ません。前は `cam auto` と同じく5時間以内の控えがあるコマンドを外していたので、CamBar は最大5時間「期限切れ」と古い値を出し続け、手で `cam refresh` を打つことになっていました。開いている claude の無いアカウントは、ほかに更新する経路がありません。`cam auto` の対象は前のままです。選んだ結果（`choice`）は条件にしません。

ログインの期限を過ぎたコマンドは、Claude Code が更新しません（2.1.351 は「this login reached its time limit and cannot be renewed」と出し、Keychain に `loginEnded` を書いてトークンを空にします）。cam はこのコマンドを対象にせず、理由に「ログインの期限切れで、更新できない。<名前> を起動して /login する」と出します。

`cam usage --json --refresh` は、JSON を1行に1件ずつ出します。

- 対象が無いときは、1件だけ出して終わります。使用率の API を呼ぶ回数は `cam usage --json` と同じです
- 対象があるときは、先に今の値を1件出します。この JSON の `refreshing` に、これから更新するコマンドの名前が入ります。続けて対象をコマンド順に1つずつ更新し、トークンが期限内になったコマンドだけ使用率を取り直して、もう1件出します。対象でないコマンドの API は呼び直しません
- 進み具合は、`cam auto` での更新と同じ行を標準エラーに出します。飛ばしたときと更新されなかったときも止めず、終了コード 0 で終わります

10分に1回まで、ロックがあれば飛ばす、外から打ち切らない、成否は `expiresAt` で見る、という決まりは `cam refresh` と同じです。対象は期限を過ぎたコマンドだけなので、そのコマンドの claude を開いたままにしていても更新します（#37）。

`cam usage --json` の JSON にも、対象のコマンドの名前が `refresh_targets` に入ります。`cam usage` と `cam usage --json` は読むだけで、更新はしません。`--refresh` は `--json` と一緒のときだけ使えます。

## setup-token で起動する

Claude Code 2.1.351 から、/login の資格情報に更新の期限（`refreshTokenExpiresAt`）ができました。期限を過ぎると更新できず、`claude auth login` でログインし直すことになります。`claude setup-token` で作るトークンは1年使えるので、これを入れたコマンドはログインし直さずに動きます（#95）。

### 入れ方と外し方

```bash
claude setup-token        # ブラウザで ceo のアカウントを選ぶ。出たトークン（sk-ant-oat01-…）を写す
cam token ceo             # 貼り付けて Enter。画面には出ない
pbpaste | cam token ceo   # クリップボードから入れる
cam token ceo --issued 2026-12-17   # 前に作ったトークンは、作った日を付ける（期限の見込みに使う）
cam token ceo --remove    # 外す。次の起動から /login の資格情報で動く
```

- 入れられるのは、プロファイルのコマンドだけです。`--default` のコマンドには入れられません
- トークンは標準入力から読みます。引数には書けません（引数は `ps` で見えるため）
- トークンは Keychain の cam 専用の項目（サービス `cam-setup-token`、アカウントはコマンドの名前）に置きます。Claude Code の資格情報の項目（`Claude Code-credentials*`）には書きません。Keychain へは `security -i` に標準入力でコマンドを渡して書くので、トークンは `security` の引数にも載りません
- 目印として `~/.cam/setup-token/<名前>` に「発行日 登録日 アカウントの UUID」の1行を置きます。トークンそのものは入れません
- 入れる前に、トークンの持ち主を確かめます。空の一時フォルダでトークンを付けて `claude -p /usage` を1回走らせ、Claude Code が控える組織の制限のファイル（`policy-limits.json.signature.json`）の `sub` を、プロファイルの `.claude.json` の `oauthAccount.accountUuid` と比べます。違うアカウントのトークンなら入れません。`/usage` は `-p` では推論をしません（2026-12-17 に5アカウントで、`num_turns` 0、費用 0）。この照合は公開の仕様ではないので、確かめられなかったときは入れずに止まります。ネットにつながらないときなどは `--no-check` を付けると、確かめずに入れます
- 動いているセッションは、入れる前の資格情報のまま動きます

### 起動

起動用コマンドは、claude を起動する前に `CLAUDE_CODE_OAUTH_TOKEN`、`CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR`、`CLAUDE_CODE_OAUTH_REFRESH_TOKEN` を外します。トークンを入れたコマンドだけ、Keychain から読んだトークンを `CLAUDE_CODE_OAUTH_TOKEN` で claude に渡します。

外すのは、継いだトークンで別のアカウントが動くのを防ぐためです。Claude Code は、`CLAUDE_CODE_SUBPROCESS_ENV_SCRUB` が無ければ Bash、hook、MCP の子の環境を消しません。`CLAUDE_CODE_OAUTH_TOKEN` は /login の資格情報より先に使われます（公式の文書の Authentication precedence）。そのため、setup-token のセッションの中で `cto` や `cam auto` を起動すると、外さなければ setup-token のアカウントで動きます。

`--default` のコマンドは、継いだ `CLAUDE_CONFIG_DIR` も外します。前の版は外していなかったので、プロファイルのセッションの中で `--default` のコマンドを起動すると、そのプロファイルで動いていました。

`ANTHROPIC_API_KEY`、`ANTHROPIC_AUTH_TOKEN`、`apiKeyHelper` は外しません。どれも本人が自分で設定するもので、Claude Code が子に渡すものではないためです。設定してあると、どのコマンドもそちらで動きます。

前の版の cam から更新したときは、起動用コマンドを今の形に作り直すまで、トークンを入れたコマンドも /login の資格情報で動きます。作り直しは `cam sync <名前>` で行います（どれか1つのプロファイルで走らせれば、全部の起動用コマンドを作り直します）。作り直す前に起動すると、その1回は前の形のまま /login の資格情報で起動し、継いだ `CLAUDE_CODE_OAUTH_TOKEN` も外しません。起動用コマンドの中の `cam sync` が作り直すので、次の起動から今の形で動きます。更新したら、起動する前に一度 `cam sync <名前>` を走らせてください。

目印があるのに Keychain からトークンを読めないときは、起動せずに止まります。/login の資格情報に黙って戻すと、期限の切れたログインで動き出すためです。`cam token <名前>` で入れ直すか、`cam token <名前> --remove` で外します。

どちらの資格情報で動くかは、`cam list`、`cam usage`、`cam usage --json` の `auth`（`setup-token` か `login`）に出ます。メニューバーには出しません。`cam auto` も、選んだコマンドが setup-token なら1行知らせます。動いているセッションでは `claude auth status` の `authMethod` が `oauth_token` になります。

### 期限

公式の文書では、トークンは1年使えます。発行の時刻は分からないので、cam は発行日の365日後を期限の見込みとして「ごろ」を付けて出します。Claude Code は期限が近づいても知らせません。

- 期限の30日前から、`cam usage` に「期限が近い」と出します。メニューバーには、期限が近いことも過ぎたことも出しません
- 見込みの期限を過ぎたコマンドは、`cam usage` で状態が `notoken` になり、作り直しを促します。`cam auto` の候補にもなりません
- 作り直すときは、`claude setup-token` でトークンを作り、`cam token <名前>` で入れ直します

### cam refresh

setup-token のコマンドは、`cam refresh`、`cam auto` での更新、メニューバーからの更新のどれでも飛ばします。setup-token には更新の手順がありません。`cam refresh` は「飛ばした: setup-token で起動するコマンド」と出します。

### 使用率

setup-token のトークンでは、cam が使う `/api/oauth/usage` が 403（`oauth_scope_insufficient`、`user:profile` の scope が要る）を返します。setup-token のトークンは `user:inference` の scope しか持たないためです。cam は setup-token のコマンドではこの API を呼ばず、Claude Code が statusline に渡す JSON の `rate_limits`（5時間枠と7日枠）を読みます。Claude Code は推論の応答で知った使用率をここに入れます。setup-token のセッションでも入ることを、2026-12-17 に1回のやり取りで確かめました。

statusline の JSON を読めるようにするには、`settings.json` の `statusLine` に `cam-statusline` を置きます。`cam-statusline` は受け取った JSON を `~/.cam/statusline/<セッションID>.json` に写し、引数があればそのコマンドに同じ JSON を渡して、その出力を statusline に出します。今の statusline の表示はそのまま残ります。cam 本体は呼びません。

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/Documents/cam/cam-statusline ~/.claude/statusline-command.sh"
  }
}
```

今の statusline が無ければ、引数を付けずに置きます（statusline には何も出ません）。自分の statusline の台本で、同じ JSON を1行のまま `<セッションID>.json` に保存しているなら、その置き場を `CAM_STATUSLINE_DIRS`（`:` 区切り）で渡します。既定では `~/.cam/statusline` と `~/.claude/state/statusline` を読みます。

cam は次の決まりで読みます。

- どのコマンドの値かは、JSON の `transcript_path`（`~/.cam/profiles/<名前>/projects/…`）で見分けます。`transcript_path` の会話の記録が無い写しと、5時間枠か7日枠の欠けた写しは使いません
- 値を見た時刻は、会話の記録の更新時刻にします。写しのファイルは、使っていないセッションでも statusline の更新のたびに書き直されるので、その更新時刻は使いません。会話の記録も最後の応答の後に更新されることがあるので、どの写しが新しいかを決めるのには使いません
- statusline の値は整数で、同じ時刻の API の値より1小さいことが多いです（2026-12-17 の5アカウントで、36 と 37.0 など）。使えないアカウントを使えると判定しないよう、1を足して読みます。100 は超えません。リセット前の窓の 0 は 1 になります
- 7日枠のリセット時刻が同じ写しの中では、いちばん新しい5時間枠（5時間枠のリセット時刻がいちばん先）の写しだけを使い、その中でいちばん大きい値を取ります。週の枠が予定より早くリセットされ、リセット時刻が同じまま使用率だけ 0 に戻ることがあるためです（2026-12-22、#107）
- 7日枠のリセット時刻が違う写しは、別のアカウントの値かもしれないので、枠ごとに、リセット時刻が今より先の値のうち大きいほうを使います。リセット時刻を過ぎた値しか無い枠は、0% でリセット時刻は分からないとします
- 予定より早いリセットの後も、前の値が残る場合があります。そのコマンドをリセットの後にまだ使っていないときは、次に使うまで残ります。5時間枠の途中でリセットされ、5時間枠のリセット時刻が同じままのときは、次の5時間枠で使うまで残ります。7日枠のリセット時刻も変わったときは、前のリセット時刻まで残ります
- API の控えと違い、見てから5時間を過ぎても、値の分かるコマンドとして `cam auto` の選び方に入れます。statusline の値は、待っても取り直せないためです。取り直せるのは、そのコマンドを使ったときだけです
- 見た後にこの Mac の外（別の機械、claude.ai、statusline を出さない `claude -p`）で使った分は入りません。`cam usage` とメニューバーは、値の横に見た時刻を出します
- 写しが無いコマンドは「不明」になります。一度起動して1回やり取りすると出ます
- 7日より前に書かれた写しは読みません。7日枠のリセットを過ぎた値しか入っていないためです。`cam-statusline` は、新しいセッションの最初の1回で7日より前の写しを消します

Fable の週枠は statusline に無いので分かりません。`/login` のときに API から取った控えの Fable の週枠が 100% なら、そのリセット時刻までは上限として扱います。それ以外は分からないとし、`cam auto` は Fable の週枠では候補から外しません。そのため、Fable で起動すると、Fable の週枠が上限のアカウントを選ぶことがあります（2026-12-02 に、`cam auto` が Fable の週枠 100% のアカウントを選んで止まったことがあります）。`cam auto` は、Fable で起動するとき（モデルが決まらないときを含む）に、選んだ setup-token のコマンドの Fable の週枠が分からなければ、その旨を1行出します。Fable の上限で止まったら、`cam auto --model opus` で別のモデルにするか、別のコマンドで起動し直します。

### 使えなくなるもの

setup-token で動くセッションでは、次のものが使えません。

- Remote Control（公式の文書）
- claude.ai のコネクタ（公式の文書。Claude Code のログに `Missing user:mcp_servers scope` と出ます）
- Claude in Chrome（Claude Code のログに、`user:profile` などの scope が要ると出ます）
- `--bare` の起動（`CLAUDE_CODE_OAUTH_TOKEN` を読みません）

手元で設定した MCP サーバーは使えます。

## cam re

`cam re` は、打った端末で最後に閉じたセッションを、`cam auto` が選んだコマンドで再開します。Claude Code が終了時に出す `claude --resume <ID>` の ID を打ち直す必要はありません。

```bash
cam re --install-hook  # 最初に1回。セッションの ID を記録する hook を ~/.claude/settings.json に足す
cam re                 # この端末で最後に閉じたセッションを再開する
cam re --model opus    # 残りの引数は cam auto にそのまま渡す
```

再開するセッションの ID と、足す権限の指定は、起動の前に標準エラーへ1行で出します。Claude Code は再開のときに画面を消すので、この行が見えるのは起動までの短い間です。

### hook の登録

`cam re --install-hook` は、`~/.claude/settings.json` の `hooks.SessionStart` に次の1本を足します。手で足しても同じです。

```json
{"hooks": [{"type": "command", "command": "\"$HOME/.cam/bin/cam\" re --record >/dev/null 2>&1 || true # cam-re", "timeout": 5}]}
```

- 既存の hook と設定は変えません。足した後の中身から足した1本を除くと原本と同じになることを確かめてから、一時ファイルを `mv` で置き換えます
- 原本は `~/.claude/settings.json.bak-cam-<時刻>` に残します
- 既に入っていれば何もしません。`settings.json` がリンクのとき、JSON として読めないとき、確かめている間に書き換わったときは、変えずにやめます
- hook は何も出力せず、失敗しても終了コード 0 で終わります。記録されるのは、hook を入れた後に開いたセッションです

### 記録するものと、端末の見分け方

hook は SessionStart で動き、`~/.cam/re/<tty の名前>` に1行ずつ足します。1行は、セッションの ID、起動したフォルダ、会話のファイルのパス、claude の親であるシェルの pid と開始時刻、権限の指定、時刻です。端末ごとに新しい20件を残します。

- 端末は、tty の名前と、claude を起動したシェルの pid と開始時刻の組で見分けます。tty の名前は閉じた端末のものが別の端末で使い回されるので、シェルが違えば記録が無いものとして扱います
- 記録するのは端末で動く対話のセッションだけです。`~/.claude/sessions/<claude の pid>.json` の `kind` が `interactive` で、`entrypoint` が `cli` のものだけを記録します。`claude -p` もこのファイルを書きますが、`entrypoint` が `sdk-cli` なので記録しません
- 起動時の SessionStart は、Claude Code がこのファイルを書く前に動きます。hook は tty を先に確かめ、ファイルを読めるまで0.1秒おきに最大2秒待ちます。tty の無い起動では待ちません
- hook の所要時間は、Claude Code 2.1.334 で、対話の起動が0.08〜0.21秒（10回）、端末で打った `claude -p` が0.08〜0.18秒（5回）、tty の無い `claude -p` が0.03〜0.05秒（5回）でした
- `/clear` と `/resume` でセッションの ID が変わると、SessionStart が新しい ID で動くので、記録も新しい ID になります
- SessionEnd は使いません。`kill -9` で終わったセッションでは動かないためです

### cam re が開くセッションと、断るとき

`cam re` は、この端末の記録を新しい順に見て、会話が保存されているいちばん新しいセッションを開きます。何も送らずに閉じたセッションと、`/clear` の直後に閉じたセッションは、Claude Code が会話を保存していないので飛ばし、飛ばした ID を表示します。

次のときは起動せず、理由を表示して終了コード 1 で終わります。

- 端末から打っていない（tty が無い）
- この端末のシェルから始めたセッションの記録が無い（hook を入れる前に開いた端末、新しく開いた端末）。一覧から選ぶなら `cam auto --resume` を使います
- 記録のセッションがまだ動いている（この端末で止めているもの、別の端末で再開したもの）。`~/.claude/sessions` に残ったファイルは、pid が生きていて開始時刻が同じときだけ動いていると数えます
- セッションを始めたフォルダが無い
- 引数に `--resume`、`-r`、`-c`、`--continue`、`--session-id`、`--fork-session` がある

セッションを始めたフォルダが今のフォルダと違うときは、そのフォルダに移ってから起動します。別のフォルダから `--resume` すると、Claude Code（2.1.334 で確認）はそのセッションを新しいフォルダのものとして開くためです。

### 権限の指定

`cam re` は、前に起動した時の権限の指定（`--dangerously-skip-permissions`、`--allow-dangerously-skip-permissions`、`--permission-mode <値>`）を引き継ぎます。モデルなど、ほかの引数は引き継ぎません。引数に権限の指定を書いたときは、記録の指定は足しません。

SessionStart の入力には権限の項目が無いので、hook は claude のプロセスの引数（`ps` の表示）から読みます。`ps` の表示では引数の引用が消えるので、引数の頭からオプションとその値が並んでいる間だけ読み、オプションでない語が出たらそこで読むのをやめます。プロンプトの中に同じ文字があっても、権限の指定として拾いません。拾い損ねたときは権限の指定なしで再開し、そのことを起動の前の行に出します。

同じ権限の指定が重なっていれば、記録するときに1つにまとめます。alias の `cam auto --dangerously-skip-permissions` に同じ指定を足して開いたときがこれに当たります。`--permission-mode` は、`--permission-mode plan` と `--permission-mode=plan` のように値が同じなら同じ指定とみなし、先に出たほうを残します。値が違う指定は両方残します（#40）。

試験は `tests/re_test.sh` です。HOME、プロセスの表、起動用コマンドを偽物に替え、起動用コマンドが受けた引数で確かめます。

本物の端末での通し確認は `tests/manual/re_e2e.sh` です。切り離した tmux の中で本物の Claude Code を起動し、再開、`claude -p` で記録が増えないこと、別の端末で断ること、hook が会話に何も差し込まないことの4つを確かめます。モデルに1通送るので既定の試験には入れず、`cam re` を変えたときに手で1回走らせます。起動するアカウントは `cam auto` が選ぶ1つです。hook が書く記録は `~/.cam/bin/cam` の `cam re --record` が書くので、確かめられるのは入っている cam の記録です（#40）。

## メニューバー

`menubar/` の CamBar は、`cam usage --json` の結果をメニューバーに出すアプリです。メニューバーには `cam auto` が選ぶコマンドとその5時間枠の使用率を出し、開くと各コマンドの5時間枠と週次の使用率、リセット時刻を出し、`cam auto` が選ぶコマンドには `*` を付けます。控えの値を出しているコマンドには、名前の下に「◯時◯分時点の値」と出し、前日以前の値なら日付も付けます。トークンの期限切れで控えの値を出しているときは、その行の下に理由を出します。5時間より前に取った控えは、5時間枠の欄を 0% ではなく「不明」と出し、週次の欄だけ値を出します。`cam auto` がその控えを使わないためです。使用率が出せないコマンドには、429・トークン切れなどの理由を出します。使えるコマンドが無いとき、メニューバーには、全部が上限なら「なし」、使用率の分からないコマンドがあって判定できないなら「不明」と出します。アカウントの切り替えはしません。Fable の週枠（`cam usage --json` の `seven_day_fable`）の欄はまだありません。`*` の付くコマンドは、起動するモデルが Fable のコマンドでは Fable の週枠も見て選んだものです。

```bash
menubar/install.sh   # ビルドして ~/Applications/CamBar.app に置き、ログイン時に起動するようにする
```

使用率は5分ごとに取り直します。ログイン時の起動には `~/Library/LaunchAgents/jp.fybe.cam.menubar.plist` を使います。

画面がついている間は `cam usage --json --refresh` を呼び、トークンの期限切れで値の分からないコマンドを更新します（「メニューバーからの更新」の節）。cam が今の値を先に出すので、表示は更新を待ちません。更新中のコマンドには、理由の代わりに「トークンを更新中…」と出します。更新が終わると、取り直した値に替えます。開いたままのメニューの中身は替わらないので、開き直してください。

画面が消えている間は、更新を走らせません。スリープ中にも、Mac は画面を消したまま短い時間だけ起きることがあります（DarkWake）。その間に更新を始めると、更新を送ったまま保存の前に止まり、次の更新でそのコマンドがログアウトする恐れがあります。DarkWake を直接知る公開の API は無いので（[Apple の開発者フォーラムの回答](https://developer.apple.com/forums/thread/770517)）、次の2つがそろったときだけ、画面がついているとみなします。

- オンラインの画面に、`CGDisplayIsActive` が真で `CGDisplayIsAsleep` が偽のものがある
- `NSWorkspace.willSleepNotification` を受けた後なら、`NSWorkspace.didWakeNotification` も受けている

使用率の読み取りは、画面が消えていても続けます。起きた通知を取りこぼすと、CamBar を起動し直すまで更新を走らせません。そのときも読み取りは続きます。

起きた通知を受けてから10秒は、更新を走らせません。10秒たったら、次の5分ごとの読み取りを待たずに読み取りを1回走らせ、期限切れのコマンドを更新します（#34）。その前は、起きてから最初の更新まで25〜134秒かかり、その間は5時間枠が「不明」のままでした。10秒は、Wake から Wi-Fi がつながるまでの実測（0.45〜1.83秒、行の見つかった22回）に余裕を足した値です。早すぎて更新が失敗すると、cam の「10分に1回まで」の決まりで次の更新が遅れるので、長めにしてあります。10秒の間にまたスリープに入ったときは、その回の読み取りは走らせません。

更新している間は、アイドルスリープを止めます（`pmset -g assertions` の `PreventUserIdleSystemSleep`）。蓋を閉じたときなどのスリープは止まりません。`claude` が5分たっても終わらないときは、スリープ止めだけを外し、`claude` は止めません。その間も読み取りは5分ごとに続け、更新は前の回が終わるまで始めません。

CamBar は、cam に渡す PATH の先頭に `~/.local/bin` を足します。launchd から起動したアプリの PATH は `/usr/bin:/bin:/usr/sbin:/sbin` で、`claude` のある `~/.local/bin` が入っていないためです。

更新の記録は、`~/Library/Logs/cam-menubar.err.log` に時刻つきで残します。残すのは次の行です。

- 更新を試したことと、cam が標準エラーに出した結果。cam が飛ばしたコマンド（10分以内に試した、ロックがある、など）は、条件が変わるまで5分ごとにこの2行が残ります。claude が動いている状態で更新を走らせた回は、結果の行に「claude が 3 個動いていた」のように数が残ります。`grep 個動いていた ~/Library/Logs/cam-menubar.err.log` で引けます
- 画面が消えているか、起きた通知から10秒たっていなくて、更新を飛ばしたこと。対象があるときだけ残し、ついている画面の数と通知の状態を添えます
- スリープに入る通知と、起きた通知を受けたこと。起きた通知から10秒たって走らせた読み取り

ログを掃除するアプリがこのファイルを消すと、launchd が開いた標準エラーは消えたファイルを指したままになります。CamBar は1行書くたびに標準エラーのリンク数を見て、0 なら同じ場所に開き直します（#94）。

見た目を確かめるときは `menubar/preview.sh` を走らせます。決まった状況の `cam usage --json` を一時ディレクトリの HOME で作り、メニューの中身を `menubar/.build/preview/` に PNG で書き出し、メニューバーのタイトルを標準出力に出します。本物の設定・Keychain・API には触らず、メニューバーにも何も出しません。`expired.png` と `refreshing.png` は、同じ状況の更新前と更新中の表示です。`short_reason.png` は、5時間枠が「不明」で理由の文が短い行の表示です（#35）。`login_ended.png` は、ログインの期限切れの行と、5時間以内の控えのある期限切れの行の表示です（#94）。`others.png` と `others_fallback.png` は、そのほかが付いたメニューです（#105）。後者は、Codex が控えの値でリセット時刻を過ぎた枠がある状況、agy が時間切れの状況、Grok が知らない JSON を返した状況です。そのほかの JSON も一時 HOME の `cam others --json` で作り、codex・agy・grok は偽物にします。

アプリが cam を呼ぶところを確かめるときは、`CamBar --poll --display on|off|asleep` を使います。メニューバーに何も出さず、アプリと同じ1回ぶんの読み取りを走らせ、受け取った JSON の要約を標準出力に、記録を標準エラーに出します。画面の状態は引数で渡し、本物の画面は見ません。一時 HOME と `CAM_TEST_*` で差し替えた試験（`tests/cambar_poll_test.sh`）からだけ使ってください。本物の HOME で `--display on` を付けると、本物のアカウントの更新が走ります。`CAM_BIN` と `CAM_TEST_KEYCHAIN` が無ければ断ります。`--fresh` を足すと、「今すぐ更新」と同じく cam に60秒以内の控えを使わせません。`CamBar --others [--fresh] [--timeout <秒>]` は、アプリと同じ1回ぶんの `cam others --json` を走らせ、製品ごとの要約を出します。`CAM_BIN` が無ければ断ります。`CamBar --display-state` は、今の画面の判定を出します。

### そのほかの製品の使用枠

メニューを開くと、Claude の表の下の線に続けて、Codex、agy、Grok の順にプランの使用枠を出します（#105）。見出しは付けず、製品名から始めます。各枠には名前、使用率、リセット時刻（日本時間）を出します。Codex のリセットの回数が残っているときは「リセット残り N」と出します。メニューバーのタイトルと Claude の表には使いません。

そのほかを取った時刻は、「今すぐ更新」の上の行に、Claude の更新時刻と並べて「更新: 2:50　そのほか: 2:57」の形で出します。前の日の時刻には日付を付けます。読み込んでいる側は「更新中…」か「そのほか: 取得中…」に替わり、もう一方の時刻は残ります。そのほかがまだ取れていなければ「そのほか: 未取得」と出します。

値は `cam others --json` から取ります。`cam usage` と `cam auto` はこの入口を呼びません。agy の取得に1回4秒ほどかかるためです。CamBar は `cam usage --json` とは別に `cam others --json` を呼び、遅くても失敗しても、タイトルと Claude の表は先に替えます。取れなかった製品は、0% ではなく「不明」と理由を出します。

製品ごとの取り方は次の1つずつです。ログイン、トークンの更新、リセットクレジットの消費、モデルへの推論はしません。`auth.json` と Keychain も読みません。

- Codex: `~/.local/bin/codex -s read-only -a never app-server` に JSON-RPC で `account/rateLimits/read` を送ります。`rateLimitsByLimitId` のバケットを全部出し、無ければ `rateLimits` を1件出します。`accountId` と `rateLimitUpsell` は出しません。`windowDurationMins` が 300 の枠は「5時間」、10080 の枠は「週次」と出します
- agy: `agy usage --json` の `command.data.groups` の枠を全部出します。使用率は 1 − `remaining_fraction` です
- Grok: `grok usage --json` を呼びます。1.0.116 はシェルからは使用枠を出せず、理由を返して終了コード 1 で終わります。メニューにはその理由を短く出します。JSON が返ったときは、形が分からないので枠に分けず、「未解釈の JSON」として出力のまま出します。`grok` の画面（TUI）の `/usage` は、今のセッションとログインのロックを取り合うので使いません

製品ごとに15秒で打ち切ります。CamBar も、`cam others` が20秒で終わらなければ止めます。取れた値は製品ごとに `~/.cam/others-cache/<製品>.json` に控え、60秒以内ならその控えを出します。メニューの「今すぐ更新」は、Claude もそのほかも控えを使わずに取り直します。取れなかったときに控えがあれば、「◯時◯分時点の値」と理由を一緒に出します。控えのリセット時刻を過ぎた枠だけ、使用率を 0% とし、「リセット時刻を過ぎた控え」と出します。

## 注意

- API キーを使わない Claude Console のサインインは、保存先が `CLAUDE_CONFIG_DIR` の外にあるので、アカウントごとに分けられません（公式ドキュメントの記述）
- リモートの MCP サーバーの OAuth のログインは、プロファイルごとに要ります（「MCP のログインを分けたままにする理由」）
- `cam remove` は Claude Code の Keychain の項目を消しません。setup-token の項目（`cam-setup-token`）は消します
- MCP と信頼済みフォルダの同期の回帰テストは `tests/mcp_sync_test.sh` です。HOME を一時ディレクトリに替えて動かします
- 起動時に信頼済みにする試験は `tests/trust_on_launch_test.sh` です。HOME を一時ディレクトリに替え、偽の claude を PATH の先頭に置いて動かします
- `cam refresh` の試験は `tests/refresh_test.sh` です。HOME を一時ディレクトリに替え、Keychain の代わりのファイルの expiresAt を延ばす偽の claude を PATH の先頭に置いて動かします
- `cam auto` が期限切れのコマンドを更新してから選ぶ試験は `tests/auto_refresh_test.sh` です。`tests/refresh_test.sh` と同じ偽の claude に加え、API の応答をコマンドごとのファイル（`CAM_TEST_API` にディレクトリを渡す）で差し替えます
- Fable の週枠の試験は `tests/fable_limit_test.sh` です。HOME を一時ディレクトリに替え、Keychain と API の応答を差し替えて、API の本文から選び方、表示、`--json`、控えまでを確かめます。選び方と `--model` の扱いは `tests/auto_choice_test.sh` にもあります
- 起動するモデルの決め方の試験は `tests/model_resolve_test.sh` です。HOME と作業フォルダを一時ディレクトリに替え、settings.json、`.claude/settings.json`、`/model` の保存の控え、会話の記録、`ANTHROPIC_MODEL` を置いて、`cam auto` が起動するコマンドと表示を確かめます
- `cam usage --json --refresh` の試験は `tests/usage_refresh_test.sh` です。`tests/auto_refresh_test.sh` と同じ差し替えに加え、API を呼んだ回数を `CAM_TEST_API_LOG` で数えます
- `cam others` の試験は `tests/others_test.sh` です。HOME を一時ディレクトリに替え、偽の codex・agy・grok（`tests/fixtures/others/fakes.sh`）を `$HOME/.local/bin` に置き、2026-12-20 の実測の形のフィクスチャで、枠の増減、欠けた値、エラー、時間切れ、控えを確かめます
- CamBar が `cam others` を呼ぶところの試験は `tests/cambar_others_test.sh` です。`CamBar --others` で、時間切れ、`cam others` の無い前の版の cam、`--fresh` の渡し方を確かめます。表示の試験は `tests/property/cambar/run.sh --tree . --filter othersViewShowsEveryWindow` です。この中には、取得に失敗して前の値を出している間にリセット時刻を過ぎた枠を 0% と出す試験と、そのほかの失敗で Claude の表が消えない試験と、見出しを出さずに製品名から始める試験も入っています。「今すぐ更新」の上の行の文と位置の試験は `tests/property/cambar/run.sh --tree . --filter menuFooterShowsBothTimes` です
- CamBar が cam を呼ぶところの試験は `tests/cambar_poll_test.sh` です。偽の claude を一時 HOME の `.local/bin` に置き、CamBar が cam に渡す PATH でその偽物が見つかることを確かめてから、`CamBar --poll` を動かします
- 変わっていない `cam sync` が何も書かないことと、入力が変わったら同期し直すことの試験は `tests/sync_unchanged_test.sh` です
- `/config` の項目、ローカル MCP、`githubRepoPaths`、外部 include の承認、`settings.json` の `model` を共通にする試験は `tests/share_all_test.sh` です。HOME を一時ディレクトリに替え、Keychain を読まないことを、記録するだけの偽の `security` で確かめます
- setup-token のコマンドの試験は `tests/setup_token_test.sh` です。HOME を一時ディレクトリに替え、Keychain の代わりのファイルを読み書きする偽の `security` と、環境変数を書き残す偽の `claude` を PATH の先頭に置いて、登録、持ち主の確かめ、起動の環境、継いだ変数の除去、statusline の写しからの使用率の読み方（1を足すこと、見た時刻、リセット後の値の捨て方、使わない写し）、`cam usage`、`cam auto`、`cam refresh`、`cam-statusline` を確かめます
- `themes` と `output-styles` が、`~/.claude` に無くても全プロファイルで共有される試験は `tests/share_dirs_test.sh` です。HOME を一時ディレクトリに替えて動かします
- 過去に直した不具合は、`tests/property/` で property test にしてあります（issue #48）。一覧は `tests/property/bugs.toml` で、1行が壊れていた性質1つです。cam の試験は hypothesis で入力を作り、一時 HOME と PATH の先頭の偽の `security`・`curl`・`claude`・`launchctl` で動かします。走らせ方は `uv run --project tests/property pytest tests/property` です。CamBar の試験は `tests/property/cambar/run.sh --tree .` です。`HYPOTHESIS_PROFILE=thorough` を付けると、1つの試験で200通りの入力を試します
- 直す前の版で落ちることは、`uv run --project tests/property python tests/property/before_after.py [ID ...]` で確かめます。直したコミットの親を `git archive` で一時ディレクトリに取り出し、同じ試験を走らせます。checkout はしません。ログは本体の checkout の `artifacts/issue-48/` に残ります
- 起動用コマンドの前段（`cam sync <名前> --trust`、#84 より前の版では `cam trust` と `cam sync`）の時間は、`bench/launch_prefix.sh [回数] [比べる版]` で測ります。本物の設定を一時 HOME に写して、2つの版を交互に走らせます。前段の呼び方は、それぞれの版の起動用コマンドに合わせます

共通にするファイルの一覧は [ccd](https://github.com/Nael-Nathanael/ccd)（MIT）を参考にしました。
