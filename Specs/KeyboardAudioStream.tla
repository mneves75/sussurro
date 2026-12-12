---- MODULE KeyboardAudioStream ----
VARIABLES phase, heard
vars == <<phase, heard>>
Init == phase = "idle" /\ heard = FALSE
Start == phase = "idle" /\ phase' = "starting" /\ heard' = FALSE
Signal == phase = "starting" /\ phase' = "listening" /\ heard' = TRUE
Stop == phase = "listening" /\ phase' = "draining" /\ UNCHANGED heard
Finish == phase' = "idle" /\ heard' = FALSE
Next == Start \/ Signal \/ Stop \/ Finish
Spec == Init /\ [][Next]_vars
TypeOK == phase \in {"idle","starting","listening","draining"} /\ heard \in BOOLEAN
AudioBeforeListening == heard = (phase \in {"listening","draining"})
====
