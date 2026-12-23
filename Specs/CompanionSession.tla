---- MODULE CompanionSession ----
\* Formal specification for CompanionServer / CompanionClient zero-trust admission,
\* one-time pairing tokens, header-level body-cap enforcement, watchdog lifecycles,
\* TLS cert pin gating, and SRB2/SRB1/JSON wire codec negotiation.

EXTENDS Naturals

VARIABLES
    pairingTokenState,    \* "none" | "issued" | "consumed"
    issuedForToken,       \* 0..1 (times current pairing token succeeded)
    openConnections,      \* 0..8
    connPhase,            \* "idle" | "readingHeaders" | "readingBody" | "inferencing" | "sending"
    authenticated,        \* BOOLEAN
    bodyExceedsUnauthCap, \* BOOLEAN
    receiveWatchdogArmed, \* BOOLEAN
    sendWatchdogArmed,    \* BOOLEAN
    codec,                \* "srb2" | "srb1" | "json"
    tlsPinValid           \* BOOLEAN

vars == <<pairingTokenState, issuedForToken, openConnections, connPhase,
          authenticated, bodyExceedsUnauthCap, receiveWatchdogArmed,
          sendWatchdogArmed, codec, tlsPinValid>>

TokenStates == {"none", "issued", "consumed"}
ConnPhases == {"idle", "readingHeaders", "readingBody", "inferencing", "sending"}
Codecs == {"srb2", "srb1", "json"}

TypeOK ==
    /\ pairingTokenState \in TokenStates
    /\ issuedForToken \in 0..1
    /\ openConnections \in 0..8
    /\ connPhase \in ConnPhases
    /\ authenticated \in BOOLEAN
    /\ bodyExceedsUnauthCap \in BOOLEAN
    /\ receiveWatchdogArmed \in BOOLEAN
    /\ sendWatchdogArmed \in BOOLEAN
    /\ codec \in Codecs
    /\ tlsPinValid \in BOOLEAN

Init ==
    /\ pairingTokenState = "none"
    /\ issuedForToken = 0
    /\ openConnections = 0
    /\ connPhase = "idle"
    /\ authenticated = FALSE
    /\ bodyExceedsUnauthCap = FALSE
    /\ receiveWatchdogArmed = FALSE
    /\ sendWatchdogArmed = FALSE
    /\ codec = "srb2"
    /\ tlsPinValid = TRUE

ToggleTLSPin ==
    /\ connPhase = "idle"
    /\ openConnections = 0
    /\ tlsPinValid' \in BOOLEAN
    /\ UNCHANGED <<pairingTokenState, issuedForToken, openConnections, connPhase,
                 authenticated, bodyExceedsUnauthCap, receiveWatchdogArmed,
                 sendWatchdogArmed, codec>>

\* A new code replaces one that is still waiting, so at most one is ever valid.
IssuePairingToken ==
    /\ pairingTokenState' = "issued"
    /\ issuedForToken' = 0
    /\ UNCHANGED <<openConnections, connPhase, authenticated, bodyExceedsUnauthCap,
                 receiveWatchdogArmed, sendWatchdogArmed, codec, tlsPinValid>>

\* Stopping the server cancels a code that nobody used.
RevokePairingToken ==
    /\ pairingTokenState = "issued"
    /\ pairingTokenState' = "none"
    /\ UNCHANGED <<issuedForToken, openConnections, connPhase, authenticated,
                 bodyExceedsUnauthCap, receiveWatchdogArmed, sendWatchdogArmed,
                 codec, tlsPinValid>>

AcceptConnection ==
    /\ connPhase = "idle"
    /\ openConnections < 8
    /\ tlsPinValid = TRUE
    /\ openConnections' = openConnections + 1
    /\ connPhase' = "readingHeaders"
    /\ receiveWatchdogArmed' = TRUE
    /\ sendWatchdogArmed' = FALSE
    /\ authenticated' = FALSE
    /\ bodyExceedsUnauthCap' = FALSE
    /\ UNCHANGED <<pairingTokenState, issuedForToken, codec, tlsPinValid>>

ValidateHeaders ==
    /\ connPhase = "readingHeaders"
    /\ \E auth \in BOOLEAN, large \in BOOLEAN :
         /\ large => auth
         /\ connPhase' = "readingBody"
         /\ authenticated' = auth
         /\ bodyExceedsUnauthCap' = large
    /\ UNCHANGED <<pairingTokenState, issuedForToken, openConnections,
                 receiveWatchdogArmed, sendWatchdogArmed, codec, tlsPinValid>>

ConsumePairingToken ==
    /\ (connPhase = "readingBody" \/ openConnections > (IF connPhase = "idle" THEN 0 ELSE 1))
    /\ pairingTokenState = "issued"
    /\ issuedForToken = 0
    /\ pairingTokenState' = "consumed"
    /\ issuedForToken' = 1
    /\ UNCHANGED <<openConnections, connPhase, authenticated, bodyExceedsUnauthCap,
                 receiveWatchdogArmed, sendWatchdogArmed, codec, tlsPinValid>>

FinishBodyStartInference ==
    /\ connPhase = "readingBody"
    /\ authenticated = TRUE
    /\ connPhase' = "inferencing"
    /\ receiveWatchdogArmed' = FALSE
    /\ codec' \in Codecs
    /\ UNCHANGED <<pairingTokenState, issuedForToken, openConnections,
                 authenticated, bodyExceedsUnauthCap, sendWatchdogArmed, tlsPinValid>>

FinishInferenceStartSend ==
    /\ connPhase = "inferencing"
    /\ connPhase' = "sending"
    /\ sendWatchdogArmed' = TRUE
    /\ UNCHANGED <<pairingTokenState, issuedForToken, openConnections,
                 authenticated, bodyExceedsUnauthCap, receiveWatchdogArmed,
                 codec, tlsPinValid>>

StartDirectSend ==
    /\ connPhase \in {"readingHeaders", "readingBody"}
    /\ connPhase' = "sending"
    /\ receiveWatchdogArmed' = FALSE
    /\ sendWatchdogArmed' = TRUE
    /\ UNCHANGED <<pairingTokenState, issuedForToken, openConnections,
                 authenticated, bodyExceedsUnauthCap, codec, tlsPinValid>>

RejectOrCloseConnection ==
    /\ connPhase # "idle"
    /\ openConnections > 0
    /\ openConnections' = openConnections - 1
    /\ connPhase' = "idle"
    /\ authenticated' = FALSE
    /\ bodyExceedsUnauthCap' = FALSE
    /\ receiveWatchdogArmed' = FALSE
    /\ sendWatchdogArmed' = FALSE
    /\ UNCHANGED <<pairingTokenState, issuedForToken, codec, tlsPinValid>>

PeerArriveConcurrent ==
    /\ connPhase # "idle"
    /\ openConnections < 8
    /\ openConnections' = openConnections + 1
    /\ UNCHANGED <<pairingTokenState, issuedForToken, connPhase, authenticated,
                 bodyExceedsUnauthCap, receiveWatchdogArmed, sendWatchdogArmed,
                 codec, tlsPinValid>>

PeerLeaveConcurrent ==
    /\ openConnections > 0
    /\ (connPhase = "idle" \/ openConnections > 1)
    /\ openConnections' = openConnections - 1
    /\ UNCHANGED <<pairingTokenState, issuedForToken, connPhase, authenticated,
                 bodyExceedsUnauthCap, receiveWatchdogArmed, sendWatchdogArmed,
                 codec, tlsPinValid>>

Next ==
    \/ ToggleTLSPin
    \/ IssuePairingToken
    \/ RevokePairingToken
    \/ AcceptConnection
    \/ ValidateHeaders
    \/ ConsumePairingToken
    \/ FinishBodyStartInference
    \/ FinishInferenceStartSend
    \/ StartDirectSend
    \/ RejectOrCloseConnection
    \/ PeerArriveConcurrent
    \/ PeerLeaveConcurrent

Spec == Init /\ [][Next]_vars

\* Safety Invariants
OneTimeTokenNeverReplayed ==
    issuedForToken <= 1

LargeBodyRequiresAuth ==
    bodyExceedsUnauthCap => authenticated

ReceiveWatchdogDisarmedDuringInference ==
    (connPhase = "inferencing") => ~receiveWatchdogArmed

BoundedConcurrency ==
    openConnections <= 8

NoSendWatchdogBeforeSending ==
    sendWatchdogArmed => (connPhase = "sending")

NoRequestWithoutValidTLSPin ==
    (connPhase # "idle") => tlsPinValid

====
