---- MODULE IOSHostWork ----
\* Nonempty warm job IDs and ordinary recordings are abstracted to owner classes.
VARIABLES phase, owner, pending
vars == <<phase, owner, pending>>
Init == phase = "idle" /\ owner = "none" /\ pending = FALSE

Claim == phase = "idle"
         /\ phase' \in {"preparing", "importing", "removing"}
         /\ UNCHANGED <<owner, pending>>
RequestInbox ==
    /\ pending' = (phase # "idle")
    /\ phase' = (IF phase = "idle" THEN "recovering" ELSE phase)
    /\ UNCHANGED owner
DeferForHandoff == pending' = TRUE /\ UNCHANGED <<phase, owner>>
StartMic == phase = "preparing" /\ phase' = "recording" /\ owner' = "mic" /\ UNCHANGED pending
StartWarm == phase = "idle" /\ phase' = "recording" /\ owner' = "warm" /\ UNCHANGED pending
Stop == phase = "recording" /\ phase' = "transcribing" /\ owner' = "none" /\ UNCHANGED pending
Finish == phase # "idle" /\ phase' = "idle" /\ owner' = "none" /\ UNCHANGED pending

Next == Claim \/ RequestInbox \/ DeferForHandoff \/ StartMic \/ StartWarm \/ Stop \/ Finish
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ phase \in {"idle", "preparing", "recording", "transcribing", "importing", "recovering", "removing"}
    /\ owner \in {"none", "mic", "warm"}
    /\ pending \in BOOLEAN
CaptureHasOneOwner == (phase = "recording") = (owner # "none")
OnlyInboxConsumesPending == [][(pending /\ ~pending') => (phase = "idle" /\ phase' = "recovering")]_vars
====
