---- MODULE KeyboardAudioStream ----
VARIABLES phase, heard
vars == <<phase, heard>>
Init == phase = "idle" /\ heard = FALSE
Start == phase = "idle" /\ phase' = "starting" /\ heard' = FALSE
Signal == phase = "starting" /\ phase' = "listening" /\ heard' = TRUE
\* Stop before the first signal discards the job. After a signal we drain its final buffer.
Stop == phase \in {"starting","listening"}
        /\ phase' = (IF heard THEN "draining" ELSE "idle")
        /\ UNCHANGED heard
Finish == phase = "draining" /\ phase' = "idle" /\ heard' = FALSE
\* The Swift clock determines the deadline. A drain has its own completion timer.
Timeout == phase \in {"starting","listening"} /\ phase' = "idle" /\ heard' = FALSE
Abort == phase # "idle" /\ phase' = "idle" /\ heard' = FALSE
Next == Start \/ Signal \/ Stop \/ Finish \/ Timeout \/ Abort
Spec == Init /\ [][Next]_vars
TypeOK == phase \in {"idle","starting","listening","draining"} /\ heard \in BOOLEAN
AudioBeforeListening == heard = (phase \in {"listening","draining"})
====
