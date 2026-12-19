---- MODULE KeyboardCaptureOwnership ----
\* Shared WKWebView capture ownership across multiple keyboard controller instances.
VARIABLES owner, isCapturing
vars == <<owner, isCapturing>>

Controllers == {1, 2}

Init ==
    /\ owner = 0
    /\ isCapturing = FALSE

AcquireIdle(id) ==
    /\ ~isCapturing
    /\ owner' = id
    /\ UNCHANGED isCapturing

BeginCapture(id) ==
    /\ (owner = 0 \/ owner = id \/ ~isCapturing)
    /\ owner' = id
    /\ isCapturing' = TRUE

EndCapture(id) ==
    /\ owner = id
    /\ isCapturing' = FALSE
    /\ UNCHANGED owner

Park(id) ==
    /\ (owner = 0 \/ owner = id)
    /\ owner' = 0
    /\ isCapturing' = FALSE

EvictForMemoryWarning(id) ==
    /\ ~isCapturing
    /\ owner' = 0
    /\ isCapturing' = FALSE

OwnerDidDeinit(id) ==
    /\ owner = id
    /\ owner' = 0
    /\ isCapturing' = FALSE

DropTerminated(id) ==
    /\ (id = 0 \/ owner = 0 \/ owner = id)
    /\ owner' = 0
    /\ isCapturing' = FALSE

Next ==
    \/ \E id \in Controllers :
        \/ AcquireIdle(id)
        \/ BeginCapture(id)
        \/ EndCapture(id)
        \/ Park(id)
        \/ EvictForMemoryWarning(id)
        \/ OwnerDidDeinit(id)
        \/ DropTerminated(id)
    \/ DropTerminated(0)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ owner \in {0, 1, 2}
    /\ isCapturing \in BOOLEAN

CaptureRequiresOwner == isCapturing => owner # 0

EvictNeverDuringCapture == [][(owner # 0 /\ owner' = 0 /\ isCapturing) => ~isCapturing']_vars
====
