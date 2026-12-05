------------------------------- MODULE Lock -------------------------------
\* cam の同期のロック（~/.cam/.sync.lock）。#72 の作り（pid、生死の確認、.sync.break）と、#77 で直した解放を写す（issue #76）。
\* 対象の関数は cam の sync_lock_stale・sync_lock_clear_stale・sync_lock_release・sync_all_claude_json。
\* 定数 Rename で解放の作りを選ぶ。
\*   FALSE: #72（7381f8d）の解放。中の pid が自分なら rm -f "$lock/pid" をしてから rmdir "$lock"
\*   TRUE : #77 で直した解放。中の pid が自分なら、pid を入れたまま mv "$lock" "$lock.rel.$$" で名前を変え、変えた先を消す
\* 定数 PidReread で sync_lock_stale の作りを選ぶ。
\*   FALSE: #72 の作り。pid を読み、kill -0 が通らなければ古いとみなす
\*   TRUE : #77 の PR で直した作り。kill -0 が通らなければ pid を読み直し、同じ pid のままのときだけ古いとみなす
\*          （読んでから kill -0 までに持ち主が手放して終わり、別の cam が取り直していると、前の作りはその新しいロックを消した）
\* ディスクにあるもの:
\*   lockDir  .sync.lock のディレクトリを mkdir した cam（None は無い、Leftover は前に止まった cam の残り）
\*   lockPid  .sync.lock/pid の中身（None は無い、Dead は止まったプロセスの pid、cam の名前はその cam の pid）
\*   lockOld  .sync.lock の mtime が1分より古いか。mkdir、pid の書き込み、pid の rm で新しくなる（中のファイルを作る・消すと
\*            ディレクトリの mtime が変わる。2026-12-05 に APFS で確かめた）。rm -f で消すファイルが無いときは変わらない
\*   brk      .sync.break を mkdir した cam（None、Leftover）。brkOld はその mtime が1分より古いか
\* CanCrash は cam がどの行でも止まりうるか、CrashInBrk は消す役の中（.sync.break を持っている間）でも止まりうるか。
\* LeftoverInit は、前に止まった cam のロック（pid あり・なし、古い・新しい）と .sync.break が残った状態からも始めるか。
\* 時間の経過は AgeLock と AgeBrk の2つで、いつでも起きる（cam がどこで何分止まってもよい）。ただし次の前提を定数で選べる。
\*   PidWithin1Min   生きている cam は、mkdir してから1分以内に pid を書く（pid の無いロックを1分で古いとみなす決まりの前提）
\*   BreakWithin1Min 生きている cam は、.sync.break を mkdir してから1分以内に手放す（.sync.break を1分で古いとみなす決まりの前提）
\* 各 cam は1回だけ sync_all_claude_json を通る。pc と cam のコードの対応:
\*   chk      sync_lock_clear_stale の最初の sync_lock_stale。-d と pid の読み取り（読んだ pid は seen に覚える）
\*   chkkill  同じく kill -0 "$pid"（seen の生死を見る）
\*   chkre    同じく PidReread のときの pid の読み直し
\*   chkfind  同じく pid が無いときの find -mmin +1
\*   brk      mkdir "$brk"
\*   brkfind  mkdir "$brk" に失敗したときの find "$brk" -mmin +1
\*   brkrm    同じく rmdir "$brk"（古いと見た .sync.break を消す。消すのは、そのときそこにあるもの）
\*   rchk     .sync.break を持ったまま sync_lock_stale をもう一度通る（rchkkill、rchkre、rchkfind は chk と同じ）
\*   rmpid    rm -f "$lock/pid"
\*   rmlock   rmdir "$lock"（中が空のときだけ消える）
\*   brkrel   rmdir "$brk"
\*   try      mkdir "$lock" を最大 MaxTries 回。取れなければ got=0 で写すだけの同期へ
\*   wpid     printf "$$" >"$lock/pid"（そのときそこにあるロックへ書く。無ければ失敗して進む）
\*   work     同期（got=1 なら大元とプロファイルを書く）
\*   rel      sync_lock_release の前半。中の pid を読み、自分でなければ何もしない
\*   relrm    Rename=FALSE: rm -f "$lock/pid"
\*   relrmdir Rename=FALSE: rmdir "$lock"
\*   relmv    Rename=TRUE : mv "$lock" "$lock.rel.$$"（変えた先の rm -rf は自分だけの名前なので写さない）
\*   crashed  kill などで止まった。持っていたロックや .sync.break は残り、pid は死んだものになる
EXTENDS Naturals, FiniteSets

CONSTANTS Cams, MaxTries, Rename, PidReread, CanCrash, CrashInBrk, LeftoverInit, PidWithin1Min, BreakWithin1Min

None == "none"
Dead == "dead"
Leftover == "leftover"

VARIABLES lockDir, lockPid, lockOld, brk, brkOld, pc, got, tries, freshInBrk, seen
vars == <<lockDir, lockPid, lockOld, brk, brkOld, pc, got, tries, freshInBrk, seen>>
\* seen[c]: c が sync_lock_stale で最後に読んだ pid（kill -0 と読み直しで使う）
\* freshInBrk[c]: c が消す役の中（.sync.break の mkdir に成功してから rmdir "$brk" まで）にいる間に、.sync.lock の mtime が
\* 新しくなったか。BreakWithin1Min のとき、これが TRUE の cam が消す役の中で生きていれば、ロックは1分より古くならない
\* （古くなるには、消す役の中で1分を超えて止まる必要がある）

Terminal == {"done", "crashed"}
Alive(p) == p \in Cams /\ pc[p] \notin Terminal

\* 持っている: got=1 で mkdir に成功してから、ロックの名前（.sync.lock）を手放すまで。
\* #72 の作りでは rmdir "$lock" まで、直した作りでは mv "$lock" まで。中の pid を消した後も、名前を手放すまでは持っている
HoldPcs == IF Rename THEN {"wpid", "work", "rel", "relmv"} ELSE {"wpid", "work", "rel", "relrm", "relrmdir"}
Holding(c) == got[c] = 1 /\ pc[c] \in HoldPcs
InWork(c) == got[c] = 1 /\ pc[c] = "work"

\* 消す役の中の行。.sync.break を mkdir できた cam が rmdir "$brk" を終えるまで
BrkPcs == {"rchk", "rchkkill", "rchkre", "rchkfind", "rmpid", "rmlock", "brkrel"}

Init ==
    /\ IF LeftoverInit
         THEN /\ lockDir \in {None, Leftover}
              /\ lockPid \in (IF lockDir = Leftover THEN {None, Dead} ELSE {None})
              /\ lockOld \in (IF lockDir = Leftover THEN BOOLEAN ELSE {FALSE})
              /\ brk \in (IF CrashInBrk THEN {None, Leftover} ELSE {None})   \* 残った .sync.break は、消す役の中で止まった cam のもの
              /\ brkOld \in (IF brk = Leftover THEN BOOLEAN ELSE {FALSE})
         ELSE /\ lockDir = None /\ lockPid = None /\ lockOld = FALSE
              /\ brk = None /\ brkOld = FALSE
    /\ pc = [c \in Cams |-> "chk"]
    /\ got = [c \in Cams |-> 0]
    /\ tries = [c \in Cams |-> 0]
    /\ freshInBrk = [c \in Cams |-> FALSE]
    /\ seen = [c \in Cams |-> None]

Go(c, to) == pc' = [pc EXCEPT ![c] = to]
KeepLock == UNCHANGED <<lockDir, lockPid, lockOld>>
KeepBrk == UNCHANGED <<brk, brkOld>>

\* sync_lock_stale の前半: -d と pid の読み取り。pid があれば seen に覚えて kill -0 へ、無ければ find へ
StaleRead(c, from, ifFresh, ifFind, toKill) ==
    /\ pc[c] = from
    /\ IF lockDir = None THEN Go(c, ifFresh) /\ UNCHANGED seen
       ELSE IF lockPid # None THEN Go(c, toKill) /\ seen' = [seen EXCEPT ![c] = lockPid]
       ELSE Go(c, ifFind) /\ UNCHANGED seen
    /\ KeepLock /\ KeepBrk /\ UNCHANGED <<got, tries>>

\* kill -0 "$pid"。読んだ pid の生死だけを見る（読んでから今までにロックが替わっていても気づかない）
StaleKill(c, from, ifStale, ifFresh, toReread) ==
    /\ pc[c] = from
    /\ Go(c, IF Alive(seen[c]) THEN ifFresh ELSE IF PidReread THEN toReread ELSE ifStale)
    /\ KeepLock /\ KeepBrk /\ UNCHANGED <<got, tries, seen>>

\* PidReread: kill -0 が通らなかったとき、pid を読み直し、同じ pid のままなら古いとみなす
StaleReread(c, from, ifStale, ifFresh) ==
    /\ pc[c] = from
    /\ Go(c, IF lockDir # None /\ lockPid = seen[c] THEN ifStale ELSE ifFresh)
    /\ KeepLock /\ KeepBrk /\ UNCHANGED <<got, tries, seen>>

StaleFind(c, from, ifStale, ifFresh) ==
    /\ pc[c] = from
    /\ Go(c, IF lockDir # None /\ lockOld THEN ifStale ELSE ifFresh)
    /\ KeepLock /\ KeepBrk /\ UNCHANGED <<got, tries, seen>>

Chk(c) == StaleRead(c, "chk", "try", "chkfind", "chkkill")
ChkKill(c) == StaleKill(c, "chkkill", "brk", "try", "chkre")
ChkRe(c) == StaleReread(c, "chkre", "brk", "try")
ChkFind(c) == StaleFind(c, "chkfind", "brk", "try")

Brk(c) ==
    /\ pc[c] = "brk"
    /\ IF brk = None
         THEN /\ brk' = c /\ brkOld' = FALSE
              /\ Go(c, "rchk")
         ELSE /\ Go(c, "brkfind") /\ KeepBrk
    /\ KeepLock /\ UNCHANGED <<got, tries>>

BrkFind(c) ==
    /\ pc[c] = "brkfind"
    /\ Go(c, IF brk # None /\ brkOld THEN "brkrm" ELSE "try")
    /\ KeepLock /\ KeepBrk /\ UNCHANGED <<got, tries>>

BrkRm(c) ==
    /\ pc[c] = "brkrm"
    /\ brk' = None /\ brkOld' = FALSE
    /\ Go(c, "try")
    /\ KeepLock /\ UNCHANGED <<got, tries>>

RChk(c) == StaleRead(c, "rchk", "brkrel", "rchkfind", "rchkkill")
RChkKill(c) == StaleKill(c, "rchkkill", "rmpid", "brkrel", "rchkre")
RChkRe(c) == StaleReread(c, "rchkre", "rmpid", "brkrel")
RChkFind(c) == StaleFind(c, "rchkfind", "rmpid", "brkrel")

\* rm -f "$path/pid"。消すファイルがあればディレクトリの mtime が新しくなる
RmPidFile(c, from, to) ==
    /\ pc[c] = from
    /\ lockPid' = None
    /\ lockOld' = IF lockDir # None /\ lockPid # None THEN FALSE ELSE lockOld
    /\ Go(c, to)
    /\ UNCHANGED <<lockDir, brk, brkOld, got, tries>>

\* rmdir "$lock"。中が空なら、誰のロックでも消える
RmdirLock(c, from, to) ==
    /\ pc[c] = from
    /\ IF lockDir # None /\ lockPid = None
         THEN lockDir' = None /\ lockOld' = FALSE
         ELSE UNCHANGED <<lockDir, lockOld>>
    /\ Go(c, to)
    /\ UNCHANGED <<lockPid, brk, brkOld, got, tries>>

RmPid(c) == RmPidFile(c, "rmpid", "rmlock")
RmLock(c) == RmdirLock(c, "rmlock", "brkrel")

BrkRel(c) ==
    /\ pc[c] = "brkrel"
    /\ brk' = None /\ brkOld' = FALSE
    /\ Go(c, "try")
    /\ KeepLock /\ UNCHANGED <<got, tries>>

Try(c) ==
    /\ pc[c] = "try"
    /\ IF lockDir = None
         THEN /\ lockDir' = c /\ lockPid' = None /\ lockOld' = FALSE
              /\ got' = [got EXCEPT ![c] = 1]
              /\ Go(c, "wpid")
              /\ UNCHANGED tries
         ELSE /\ tries' = [tries EXCEPT ![c] = @ + 1]
              /\ Go(c, IF tries[c] + 1 < MaxTries THEN "try" ELSE "work")
              /\ KeepLock /\ UNCHANGED got
    /\ KeepBrk

WPid(c) ==
    /\ pc[c] = "wpid"
    /\ IF lockDir # None
         THEN lockPid' = c /\ lockOld' = FALSE /\ UNCHANGED lockDir
         ELSE KeepLock
    /\ Go(c, "work")
    /\ KeepBrk /\ UNCHANGED <<got, tries>>

Work(c) ==
    /\ pc[c] = "work"
    /\ Go(c, "rel")
    /\ KeepLock /\ KeepBrk /\ UNCHANGED <<got, tries>>

Rel(c) ==
    /\ pc[c] = "rel"
    /\ Go(c, IF got[c] = 1 /\ lockDir # None /\ lockPid = c
               THEN (IF Rename THEN "relmv" ELSE "relrm")
               ELSE "done")
    /\ KeepLock /\ KeepBrk /\ UNCHANGED <<got, tries>>

RelRm(c) == ~Rename /\ RmPidFile(c, "relrm", "relrmdir")
RelRmdir(c) == ~Rename /\ RmdirLock(c, "relrmdir", "done")

\* mv "$lock" "$lock.rel.$$"。そのときそこにあるロックの名前を変える（中身によらない）
RelMv(c) ==
    /\ Rename
    /\ pc[c] = "relmv"
    /\ IF lockDir # None
         THEN lockDir' = None /\ lockPid' = None /\ lockOld' = FALSE
         ELSE KeepLock
    /\ Go(c, "done")
    /\ KeepBrk /\ UNCHANGED <<got, tries>>

Crash(c) ==
    /\ CanCrash
    /\ pc[c] \notin Terminal \cup {"chk"}   \* chk で止まるのは、走らなかったのと同じ
    /\ CrashInBrk \/ pc[c] \notin BrkPcs
    /\ Go(c, "crashed")
    /\ KeepLock /\ KeepBrk /\ UNCHANGED <<got, tries>>

AgeLock ==
    /\ lockDir # None /\ ~lockOld
    /\ PidWithin1Min => ~(lockDir \in Cams /\ pc[lockDir] = "wpid")
    /\ BreakWithin1Min => ~\E c \in Cams : Alive(c) /\ pc[c] \in BrkPcs /\ freshInBrk[c]
    /\ lockOld' = TRUE
    /\ UNCHANGED <<lockDir, lockPid, brk, brkOld, pc, got, tries>>

AgeBrk ==
    /\ brk # None /\ ~brkOld
    /\ BreakWithin1Min => ~Alive(brk)
    /\ brkOld' = TRUE
    /\ UNCHANGED <<lockDir, lockPid, lockOld, brk, pc, got, tries>>

\* pid を読む歩み（seen を書く）
ReadStep(c) == Chk(c) \/ RChk(c)
\* それ以外の歩み（seen は変えない）
OtherStep(c) ==
    /\ \/ ChkKill(c) \/ ChkRe(c) \/ RChkKill(c) \/ RChkRe(c) \/ ChkFind(c) \/ Brk(c) \/ BrkFind(c) \/ BrkRm(c) \/ RChkFind(c)
       \/ RmPid(c) \/ RmLock(c) \/ BrkRel(c) \/ Try(c) \/ WPid(c) \/ Work(c) \/ Rel(c)
       \/ RelRm(c) \/ RelRmdir(c) \/ RelMv(c)
    /\ UNCHANGED seen
Step(c) == ReadStep(c) \/ OtherStep(c)

\* ロックのディレクトリができた・消えた、pid を書いた・消したら、mtime が新しくなる（消えたときは、次にできるものが新しい）
LockTouched == lockDir' # lockDir \/ lockPid' # lockPid
FreshUpdate ==
    freshInBrk' = [c \in Cams |->
        /\ pc'[c] \in BrkPcs
        /\ pc[c] \in BrkPcs                 \* 消す役に入った歩みでは FALSE から始める
        /\ (freshInBrk[c] \/ LockTouched)]

Next == (((AgeLock \/ AgeBrk \/ \E c \in Cams : Crash(c)) /\ UNCHANGED seen) \/ \E c \in Cams : Step(c)) /\ FreshUpdate

Spec == Init /\ [][Next]_vars

\* S11 を調べるときの公平性: 止まっていない cam は、いずれ次の行へ進む（時間の経過と停止には公平性を付けない）
FairSpec == Spec /\ \A c \in Cams : WF_vars(Step(c) /\ FreshUpdate)

Pcs == {"chk", "chkkill", "chkre", "rchkkill", "rchkre", "chkfind", "brk", "brkfind", "brkrm", "rchk", "rchkfind", "rmpid", "rmlock", "brkrel",
        "try", "wpid", "work", "rel", "relrm", "relrmdir", "relmv"} \cup Terminal
Owners == Cams \cup {None, Leftover}

TypeOK ==
    /\ lockDir \in Owners /\ lockPid \in Cams \cup {None, Dead} /\ lockOld \in BOOLEAN
    /\ brk \in Owners /\ brkOld \in BOOLEAN
    /\ pc \in [Cams -> Pcs]
    /\ got \in [Cams -> {0, 1}]
    /\ tries \in [Cams -> 0..MaxTries]
    /\ freshInBrk \in [Cams -> BOOLEAN]
    /\ seen \in [Cams -> Cams \cup {None, Dead}]

\* S10: 同時に2つの cam がロックを持たない
Mutex == Cardinality({c \in Cams : Holding(c)}) <= 1

\* S10 の帰結: 同時に2つの cam が got=1 で同期（大元とプロファイルの書き込み）をしない
WorkMutex == Cardinality({c \in Cams : InWork(c)}) <= 1

\* S11: 古いロックがあっても、止まらなかった cam はいずれ同期を終える（ロックを取れても取れなくても）
SyncEnds == \A c \in Cams : <>(pc[c] \in Terminal)
=============================================================================
