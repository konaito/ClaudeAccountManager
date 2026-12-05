------------------------------ MODULE Refresh ------------------------------
\* 同じコマンドに対して refresh_one が並行に走るとき（cam refresh、cam auto、cam usage --json --refresh の
\* どれからでも同じ関数）。対象は 00d59a1 の cam の refresh_one（1425〜1529行）。
\* モデルの中では時間は進まない（全部が10分の窓の中）。逐次の10分の決まりは別の検査（formal/sync か runtime）で見る。
\* 行との対応:
\*   CheckAt  1449〜1453行  ~/.cam/refresh-at/<名前> を読み、10分以内なら飛ばす
\*   CheckLock 1471〜1476行 <dir>/.oauth_refresh.lock と <dir>.lock があれば飛ばす（claude 本体のロック。ここでは
\*            claude の走行中に本体がロックを持つかを非決定的にする）
\*   WriteAt  1490行        mkdir -p "$REFRESH_AT" "$log" && echo "$now" >"$REFRESH_AT/$name"
\*   Run      1512行        claude -p /usage を走らせる（走らせた回数を runs に数える）
\*   Finish   claude が終わる
\* 1453〜1490行の間の running_pids_of（ps）、command -v claude は、時刻ファイルを読み書きしないので1歩にまとめた。
EXTENDS Naturals, FiniteSets

CONSTANTS Cams

VARIABLES atRecent, bodyLock, pc, runs, alive
vars == <<atRecent, bodyLock, pc, runs, alive>>

Init ==
    /\ atRecent = FALSE        \* 10分以内に試した記録が無い（期限切れで、対象になる状態）
    /\ bodyLock = FALSE
    /\ pc = [c \in Cams |-> "checkAt"]
    /\ runs = 0
    /\ alive = {}

CheckAt(c) ==
    /\ pc[c] = "checkAt"
    /\ pc' = [pc EXCEPT ![c] = IF atRecent THEN "skipped" ELSE "checkLock"]
    /\ UNCHANGED <<atRecent, bodyLock, runs, alive>>

CheckLock(c) ==
    /\ pc[c] = "checkLock"
    /\ pc' = [pc EXCEPT ![c] = IF bodyLock THEN "skipped" ELSE "writeAt"]
    /\ UNCHANGED <<atRecent, bodyLock, runs, alive>>

WriteAt(c) ==
    /\ pc[c] = "writeAt"
    /\ atRecent' = TRUE
    /\ pc' = [pc EXCEPT ![c] = "run"]
    /\ UNCHANGED <<bodyLock, runs, alive>>

Run(c) ==
    /\ pc[c] = "run"
    /\ runs' = runs + 1
    /\ alive' = alive \cup {c}
    /\ pc' = [pc EXCEPT ![c] = "running"]
    /\ UNCHANGED <<atRecent, bodyLock>>

\* 走っている claude 本体が、自分の更新のロックを取る・外す
BodyLock(c) ==
    /\ c \in alive
    /\ bodyLock' = ~bodyLock
    /\ UNCHANGED <<atRecent, pc, runs, alive>>

Finish(c) ==
    /\ pc[c] = "running"
    /\ alive' = alive \ {c}
    /\ bodyLock' = FALSE
    /\ pc' = [pc EXCEPT ![c] = "done"]
    /\ UNCHANGED <<atRecent, runs>>

Next == \E c \in Cams : CheckAt(c) \/ CheckLock(c) \/ WriteAt(c) \/ Run(c) \/ BodyLock(c) \/ Finish(c)

Spec == Init /\ [][Next]_vars

\* R4（並行）: 10分の窓の中で、同じコマンドの claude を走らせるのは1回まで
AtMostOneRun == runs <= 1
\* 弱い形: 同じコマンドの claude が同時に2つ走らない
NoOverlap == Cardinality(alive) <= 1
=============================================================================
