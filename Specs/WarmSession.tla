---- MODULE WarmSession ----
\* Formal specification for Sussurro iOS Warm Session mic lifecycle (AirPods Pro safety).

VARIABLES
    state,          \* "off" | "warmIdle" | "warmRecording" | "warmTranscribing"
    micAuthorized,  \* BOOLEAN
    audioEngineOpen \* BOOLEAN

vars == <<state, micAuthorized, audioEngineOpen>>

States == {"off", "warmIdle", "warmRecording", "warmTranscribing"}

TypeOK ==
    /\ state \in States
    /\ micAuthorized \in BOOLEAN
    /\ audioEngineOpen \in BOOLEAN

Init ==
    /\ state = "off"
    /\ micAuthorized \in BOOLEAN
    /\ audioEngineOpen = FALSE

UpdateMicAuth ==
    /\ micAuthorized' \in BOOLEAN
    /\ IF micAuthorized' = FALSE
       THEN state' = "off" /\ audioEngineOpen' = FALSE
       ELSE UNCHANGED <<state, audioEngineOpen>>

EnableWarm ==
    /\ state = "off"
    /\ micAuthorized = TRUE
    /\ state' = "warmIdle"
    /\ audioEngineOpen' = TRUE
    /\ UNCHANGED micAuthorized

DisableOrExpireWarm ==
    /\ state \in {"warmIdle", "warmRecording", "warmTranscribing"}
    /\ state' = "off"
    /\ audioEngineOpen' = FALSE
    /\ UNCHANGED micAuthorized

KeyboardStart ==
    /\ state = "warmIdle"
    /\ micAuthorized = TRUE
    /\ state' = "warmRecording"
    /\ audioEngineOpen' = TRUE
    /\ UNCHANGED micAuthorized

KeyboardStop ==
    /\ state = "warmRecording"
    /\ state' = "warmTranscribing"
    /\ audioEngineOpen' = FALSE
    /\ UNCHANGED micAuthorized

KeyboardCancel ==
    /\ state = "warmRecording"
    /\ micAuthorized = TRUE
    /\ state' = "warmIdle"
    /\ audioEngineOpen' = TRUE
    /\ UNCHANGED micAuthorized

FinishTranscribeStayWarm ==
    /\ state = "warmTranscribing"
    /\ micAuthorized = TRUE
    /\ state' = "warmIdle"
    /\ audioEngineOpen' = TRUE
    /\ UNCHANGED micAuthorized

FinishTranscribeClose ==
    /\ state = "warmTranscribing"
    /\ state' = "off"
    /\ audioEngineOpen' = FALSE
    /\ UNCHANGED micAuthorized

Next ==
    \/ UpdateMicAuth
    \/ EnableWarm
    \/ DisableOrExpireWarm
    \/ KeyboardStart
    \/ KeyboardStop
    \/ KeyboardCancel
    \/ FinishTranscribeStayWarm
    \/ FinishTranscribeClose

Spec == Init /\ [][Next]_vars

\* AirPods & Privacy Safety Invariants
EngineClosedWhenOff ==
    state = "off" => audioEngineOpen = FALSE

NoUnauthorizedWarm ==
    ~micAuthorized => (state = "off" /\ audioEngineOpen = FALSE)

EngineFollowsState ==
    audioEngineOpen = (state \in {"warmIdle", "warmRecording"})

====
