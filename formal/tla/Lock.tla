------------------------------- MODULE Lock -------------------------------
\* cam の同期のロック（~/.cam/.sync.lock）。対象は 00d59a1 の cam の sync_all_claude_json（209〜229行）。
\* ディスクにあるのは「ロックのディレクトリがあるか」と「1分より古いか（mtime）」だけで、持ち主の情報は無い。
\* 各 cam は1回だけ sync_all_claude_json を通る。行との対応:
\*   Check    212行の前半  [[ -d "$lock" && -n "$(find "$lock" -maxdepth 0 -mmin +1)" ]]（-d と find を1歩にまとめた）
\*   RmStale  212行の後半  && rmdir "$lock"。失敗すると set -e で cam が終わる（終了コード 1）
\*   TryMkdir 213〜216行   mkdir "$lock" を最大50回（ここでは MaxTries 回）。取れなければ got=0
\*   Work     218〜226行   同期（sync_plan、apply_sync_plan など）。got=1 なら大元とプロファイルを書く
\*   Release  227行        [[ $got == 1 ]] && rmdir "$lock"。失敗すると set -e で cam が終わる
\*   Crash    同期の途中で cam が止まる（kill など）。ロックは残る
\*   Age      ロックが1分より古くなる（時間の経過）。AgeWhileHeld が FALSE なら、誰も持っていないときだけ
EXTENDS Naturals, FiniteSets

CONSTANTS Cams, MaxTries, LeftoverInit, AgeWhileHeld, CanCrash

VARIABLES lockExists, lockOld, pc, got, tries
vars == <<lockExists, lockOld, pc, got, tries>>

Holding(c) == got[c] = 1 /\ pc[c] \in {"work", "release"}

Init ==
    /\ IF LeftoverInit
         THEN lockExists = TRUE /\ lockOld = TRUE      \* 前に止まった cam が残した古いロック
         ELSE lockExists = FALSE /\ lockOld = FALSE
    /\ pc = [c \in Cams |-> "check"]
    /\ got = [c \in Cams |-> 0]
    /\ tries = [c \in Cams |-> 0]

Check(c) ==
    /\ pc[c] = "check"
    /\ pc' = [pc EXCEPT ![c] = IF lockExists /\ lockOld THEN "rmstale" ELSE "try"]
    /\ UNCHANGED <<lockExists, lockOld, got, tries>>

RmStale(c) ==
    /\ pc[c] = "rmstale"
    /\ IF lockExists
         THEN /\ lockExists' = FALSE /\ lockOld' = FALSE
              /\ pc' = [pc EXCEPT ![c] = "try"]
         ELSE /\ pc' = [pc EXCEPT ![c] = "exit1_before_sync"]
              /\ UNCHANGED <<lockExists, lockOld>>
    /\ UNCHANGED <<got, tries>>

TryMkdir(c) ==
    /\ pc[c] = "try"
    /\ IF ~lockExists
         THEN /\ lockExists' = TRUE /\ lockOld' = FALSE
              /\ got' = [got EXCEPT ![c] = 1]
              /\ pc' = [pc EXCEPT ![c] = "work"]
              /\ UNCHANGED tries
         ELSE IF tries[c] + 1 < MaxTries
              THEN /\ tries' = [tries EXCEPT ![c] = @ + 1]
                   /\ UNCHANGED <<lockExists, lockOld, got, pc>>
              ELSE /\ pc' = [pc EXCEPT ![c] = "work"]     \* got=0 のまま、写すだけの同期へ
                   /\ tries' = [tries EXCEPT ![c] = @ + 1]
                   /\ UNCHANGED <<lockExists, lockOld, got>>

Work(c) ==
    /\ pc[c] = "work"
    /\ pc' = [pc EXCEPT ![c] = "release"]
    /\ UNCHANGED <<lockExists, lockOld, got, tries>>

Release(c) ==
    /\ pc[c] = "release"
    /\ IF got[c] = 1
         THEN IF lockExists
                THEN /\ lockExists' = FALSE /\ lockOld' = FALSE
                     /\ pc' = [pc EXCEPT ![c] = "done"]
                ELSE /\ pc' = [pc EXCEPT ![c] = "exit1_after_sync"]
                     /\ UNCHANGED <<lockExists, lockOld>>
         ELSE /\ pc' = [pc EXCEPT ![c] = "done"]
              /\ UNCHANGED <<lockExists, lockOld>>
    /\ UNCHANGED <<got, tries>>

Crash(c) ==
    /\ CanCrash
    /\ pc[c] = "work"
    /\ pc' = [pc EXCEPT ![c] = "crashed"]
    /\ UNCHANGED <<lockExists, lockOld, got, tries>>

Age ==
    /\ lockExists /\ ~lockOld
    /\ AgeWhileHeld \/ ~\E c \in Cams : Holding(c)
    /\ lockOld' = TRUE
    /\ UNCHANGED <<lockExists, pc, got, tries>>

Next == Age \/ \E c \in Cams :
          Check(c) \/ RmStale(c) \/ TryMkdir(c) \/ Work(c) \/ Release(c) \/ Crash(c)

Spec == Init /\ [][Next]_vars

Terminal == {"done", "exit1_before_sync", "exit1_after_sync", "crashed"}

TypeOK ==
    /\ lockExists \in BOOLEAN /\ lockOld \in BOOLEAN
    /\ pc \in [Cams -> {"check", "rmstale", "try", "work", "release"} \cup Terminal]
    /\ got \in [Cams -> {0, 1}]
    /\ tries \in [Cams -> 0..MaxTries]

\* S10: 同時に2つの cam がロックを持たない（got=1 で同期の中か、解放の前）
Mutex == Cardinality({c \in Cams : Holding(c)}) <= 1

\* S11: 古いロックがあっても、同期の前に止まらない
NoExitBeforeSync == \A c \in Cams : pc[c] # "exit1_before_sync"

\* S10 の帰結: 自分のロックを他人に消されて、227行で止まることがない
NoExitAfterSync == \A c \in Cams : pc[c] # "exit1_after_sync"
=============================================================================
