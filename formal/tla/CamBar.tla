------------------------------ MODULE CamBar ------------------------------
\* CamBar の AppDelegate（menubar/Sources/CamBar/main.swift、00d59a1）の読み取りと更新。
\* 状態（loading、pollCount、refreshRunning、refreshingNow、usage.refreshing）は main スレッドでだけ変わる。
\* main スレッドの処理（refresh()、received()、finished()）は1歩ずつ原子的に進む。
\* 各回の cam は別のバックグラウンドのスレッドで動き、そのスレッドが main キューへ received と finished を順に積む
\* （Poll.swift usage() 160〜183行。onUsage の後で main.async、cam の終了を待ってから finished を main.async）。
\* main キューは1本の FIFO。違う回のイベントは交ざるが、同じ回の順序は保たれる。
\* 行との対応:
\*   Refresh   main.swift 227〜244行 refresh()。タイマー（300秒）とメニューの「今すぐ更新」から。画面の状態は非決定的
\*   Emit      Poll.swift 164〜166行・178行 JSON が1件届き、main キューに received を積む
\*             --refresh の cam の1件目は refreshing が空でないことがある。2件目は空（cam の cmd_usage 1149〜1157行）
\*             改行で終わらない最後の1件は、cam の終了後に積まれる（178行）ので、終了後の Emit も許す
\*   Exit      cam のプロセスが終わる（1件目の前に止まる、1件目の後に長く動く、失敗する、をすべて含む）
\*   Deliver   Poll.swift 169〜183行の後、main.swift 242行 finished を main キューに積む
\*   Main      main キューの先頭を処理する。received は 247〜255行、finished は 258〜270行
\* Mutant で、ガードを外した変異を選べる（検査が空振りしていないことを確かめるため）:
\*   "none"        コードどおり
\*   "noPollGuard" received と finished の poll == pollCount を外す（248行・259行）
\*   "noRunGuard"  refresh() の allowRefresh = !refreshRunning を外す（233行）
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS MaxPoll, MaxEmit, Mutant

VARIABLES loading, pollCount, refreshRunning, refreshingNow, usageRef, curHeard,
          cam, mq
vars == <<loading, pollCount, refreshRunning, refreshingNow, usageRef, curHeard, cam, mq>>

Polls == 1..MaxPoll
\* cam の状態: idle（まだ起動していない回）、running（プロセスが動いている）、exited（終わったが finished を積む前）、
\* queued（finished を積んだ）、handled（main が finished を処理した）
CamRec == [st : {"idle", "running", "exited", "queued", "handled"}, wr : BOOLEAN, emitted : 0..MaxEmit]
Event == [kind : {"recv", "fin"}, poll : Polls, wr : BOOLEAN, refreshing : BOOLEAN]

Init ==
    /\ loading = FALSE
    /\ pollCount = 0
    /\ refreshRunning = FALSE
    /\ refreshingNow = FALSE      \* refreshingNow が空でない
    /\ usageRef = FALSE           \* 表示している usage の refreshing が空でない
    /\ curHeard = FALSE           \* 今の回（pollCount）のイベントを main が1つでも処理した
    /\ cam = [p \in Polls |-> [st |-> "idle", wr |-> FALSE, emitted |-> 0]]
    /\ mq = <<>>

\* refresh()。loading の間は何もしない（228行）ので、その場合は状態が変わらず、ここでは書かない
Refresh ==
    /\ ~loading
    /\ pollCount < MaxPoll
    /\ \E awake \in BOOLEAN :
         LET allow == IF Mutant = "noRunGuard" THEN TRUE ELSE ~refreshRunning
             wr == awake /\ allow
             p == pollCount + 1
         IN /\ loading' = TRUE
            /\ pollCount' = p
            /\ refreshRunning' = (refreshRunning \/ wr)
            /\ curHeard' = FALSE
            /\ cam' = [cam EXCEPT ![p] = [st |-> "running", wr |-> wr, emitted |-> 0]]
    /\ UNCHANGED <<refreshingNow, usageRef, mq>>

Emit(p) ==
    /\ cam[p].st \in {"running", "exited"}
    /\ cam[p].emitted < MaxEmit
    /\ \E r \in BOOLEAN :
         \* --refresh の cam の1件目だけ refreshing が入りうる。読むだけの cam は入らない
         /\ (r => (cam[p].wr /\ cam[p].emitted = 0))
         /\ mq' = Append(mq, [kind |-> "recv", poll |-> p, wr |-> cam[p].wr, refreshing |-> r])
    /\ cam' = [cam EXCEPT ![p].emitted = @ + 1]
    /\ UNCHANGED <<loading, pollCount, refreshRunning, refreshingNow, usageRef, curHeard>>

Exit(p) ==
    /\ cam[p].st = "running"
    /\ cam' = [cam EXCEPT ![p].st = "exited"]
    /\ UNCHANGED <<loading, pollCount, refreshRunning, refreshingNow, usageRef, curHeard, mq>>

Deliver(p) ==
    /\ cam[p].st = "exited"
    /\ cam' = [cam EXCEPT ![p].st = "queued"]
    /\ mq' = Append(mq, [kind |-> "fin", poll |-> p, wr |-> cam[p].wr, refreshing |-> FALSE])
    /\ UNCHANGED <<loading, pollCount, refreshRunning, refreshingNow, usageRef, curHeard>>

PollGuard(e) == Mutant = "noPollGuard" \/ e.poll = pollCount

Received(e) ==
    /\ loading' = IF PollGuard(e) THEN FALSE ELSE loading
    /\ refreshingNow' = IF e.wr THEN e.refreshing ELSE refreshingNow
    /\ usageRef' = refreshingNow'
    /\ UNCHANGED <<refreshRunning, cam>>

Finished(e) ==
    /\ loading' = IF PollGuard(e) THEN FALSE ELSE loading
    /\ refreshRunning' = IF e.wr THEN FALSE ELSE refreshRunning
    /\ refreshingNow' = IF e.wr THEN FALSE ELSE refreshingNow
    /\ usageRef' = IF e.wr THEN FALSE ELSE usageRef
    /\ cam' = [cam EXCEPT ![e.poll].st = "handled"]

Main ==
    /\ mq # <<>>
    /\ LET e == Head(mq) IN
         /\ mq' = Tail(mq)
         /\ curHeard' = (curHeard \/ e.poll = pollCount)
         /\ IF e.kind = "recv" THEN Received(e) ELSE Finished(e)
    /\ UNCHANGED pollCount

Next == Refresh \/ Main \/ \E p \in Polls : Emit(p) \/ Exit(p) \/ Deliver(p)

\* 公平性: cam はいつかは終わる（Exit）。終わった cam の finished はいつかは積まれる（Deliver）。
\* main キューはいつかは処理される（Main）。Refresh と Emit には公平性を置かない
Fairness == /\ \A p \in Polls : WF_vars(Exit(p)) /\ WF_vars(Deliver(p))
            /\ WF_vars(Main)
Spec == Init /\ [][Next]_vars
FairSpec == Spec /\ Fairness
\* cam が終わる前提だけを外したもの（キューの処理と finished を積むことは公平）
NoExitFairSpec == Spec /\ (\A p \in Polls : WF_vars(Deliver(p))) /\ WF_vars(Main)

WR == {p \in Polls : cam[p].wr}
Alive(p) == cam[p].st = "running"
NotHandled(p) == cam[p].st \in {"running", "exited", "queued"}

\* ---- B1 ----
\* --refresh を付けた cam のプロセスは同時に1つまで
B1_Alive == Cardinality({p \in WR : Alive(p)}) <= 1
\* main が finished を処理していない --refresh の回も1つまで（プロセスより強い形）
B1_NotHandled == Cardinality({p \in WR : NotHandled(p)}) <= 1
\* refreshRunning は「finished を処理していない --refresh の回がある」とちょうど一致する
B1_Flag == refreshRunning = (\E p \in WR : NotHandled(p))

\* ---- B2 ----
\* 「動いている」を main が finished を処理するまでとした形
B2_NotHandled == (refreshingNow \/ usageRef) => \E p \in WR : NotHandled(p)
\* 「動いている」をプロセスが生きている間とした形（finished が main に届くまでの差で破れる見込み）
B2_Alive == (refreshingNow \/ usageRef) => \E p \in WR : Alive(p)

\* ---- B3（安全） ----
\* 読み取り中が消えているなら、今の回のイベントを処理した後（前の回のイベントでは消えない）
B3_Safety == (~loading /\ pollCount > 0) => curHeard
\* 前の回のイベントが、次の回の読み取り中に main で処理されることは起こりうる（検査が空振りしない証拠。破れる見込み）
B3_Witness == ~(loading /\ mq # <<>> /\ Head(mq).poll < pollCount)

\* ---- B3（活性） ----
B3_Live == loading ~> ~loading

TypeOK ==
    /\ loading \in BOOLEAN /\ refreshRunning \in BOOLEAN /\ refreshingNow \in BOOLEAN
    /\ usageRef \in BOOLEAN /\ curHeard \in BOOLEAN
    /\ pollCount \in 0..MaxPoll
    /\ cam \in [Polls -> CamRec]
=============================================================================
