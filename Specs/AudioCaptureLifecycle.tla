---- MODULE AudioCaptureLifecycle ----
\* Formal specification for AudioCaptureEngine + AudioEngineRetirementDrain + iOS WarmSession
\* proving Hard Invariant #5 (Audio / AirPods safety): engine closed while idle, bounded pre-roll
\* while warm-idle, and zero concurrent engine start before off-main teardown finishes.

EXTENDS Naturals

VARIABLES
    phase,              \* "idle" | "capturing" | "warmIdle" | "draining"
    engineOpen,         \* BOOLEAN
    observerAttached,   \* BOOLEAN
    pendingRetirements, \* 0..2
    bufferedSamples,    \* "empty" | "bounded" | "unbounded"
    preRollLimitActive  \* BOOLEAN

vars == <<phase, engineOpen, observerAttached, pendingRetirements, bufferedSamples, preRollLimitActive>>

Phases == {"idle", "capturing", "warmIdle", "draining"}
BufferStates == {"empty", "bounded", "unbounded"}

TypeOK ==
    /\ phase \in Phases
    /\ engineOpen \in BOOLEAN
    /\ observerAttached \in BOOLEAN
    /\ pendingRetirements \in 0..2
    /\ bufferedSamples \in BufferStates
    /\ preRollLimitActive \in BOOLEAN

Init ==
    /\ phase = "idle"
    /\ engineOpen = FALSE
    /\ observerAttached = FALSE
    /\ pendingRetirements = 0
    /\ bufferedSamples = "empty"
    /\ preRollLimitActive = FALSE

StartCapture ==
    /\ phase = "idle"
    /\ pendingRetirements = 0
    /\ phase' = "capturing"
    /\ engineOpen' = TRUE
    /\ observerAttached' = TRUE
    /\ bufferedSamples' = "empty"
    /\ preRollLimitActive' = FALSE
    /\ UNCHANGED pendingRetirements

StartFailedRollback ==
    /\ phase = "capturing"
    /\ pendingRetirements < 2
    /\ phase' = "draining"
    /\ engineOpen' = FALSE
    /\ observerAttached' = FALSE
    /\ pendingRetirements' = pendingRetirements + 1
    /\ bufferedSamples' = "empty"
    /\ preRollLimitActive' = FALSE

AppendCapturingSamples ==
    /\ phase = "capturing"
    /\ bufferedSamples' = "unbounded"
    /\ UNCHANGED <<phase, engineOpen, observerAttached, pendingRetirements, preRollLimitActive>>

AppendWarmSamples ==
    /\ phase = "warmIdle"
    /\ bufferedSamples' = "bounded"
    /\ UNCHANGED <<phase, engineOpen, observerAttached, pendingRetirements, preRollLimitActive>>

EnableWarmIdleLimit ==
    /\ phase \in {"capturing", "warmIdle"}
    /\ phase' = "warmIdle"
    /\ preRollLimitActive' = TRUE
    /\ bufferedSamples' = IF bufferedSamples = "empty" THEN "empty" ELSE "bounded"
    /\ UNCHANGED <<engineOpen, observerAttached, pendingRetirements>>

PromoteWarmToCapture ==
    /\ phase = "warmIdle"
    /\ pendingRetirements = 0
    /\ phase' = "capturing"
    /\ preRollLimitActive' = FALSE
    /\ bufferedSamples' = "empty"
    /\ UNCHANGED <<engineOpen, observerAttached, pendingRetirements>>

DiscardBufferedSamples ==
    /\ phase \in {"capturing", "warmIdle"}
    /\ bufferedSamples' = "empty"
    /\ UNCHANGED <<phase, engineOpen, observerAttached, pendingRetirements, preRollLimitActive>>

StopOrCancelToDrain ==
    /\ phase \in {"capturing", "warmIdle"}
    /\ pendingRetirements < 2
    /\ phase' = "draining"
    /\ engineOpen' = FALSE
    /\ observerAttached' = FALSE
    /\ pendingRetirements' = pendingRetirements + 1
    /\ bufferedSamples' = "empty"
    /\ preRollLimitActive' = FALSE

CompleteOneRetirement ==
    /\ pendingRetirements > 0
    /\ pendingRetirements' = pendingRetirements - 1
    /\ phase' = IF phase = "draining" /\ pendingRetirements = 1 THEN "idle" ELSE phase
    /\ UNCHANGED <<engineOpen, observerAttached, bufferedSamples, preRollLimitActive>>

Next ==
    \/ StartCapture
    \/ StartFailedRollback
    \/ AppendCapturingSamples
    \/ AppendWarmSamples
    \/ EnableWarmIdleLimit
    \/ PromoteWarmToCapture
    \/ DiscardBufferedSamples
    \/ StopOrCancelToDrain
    \/ CompleteOneRetirement

Spec == Init /\ [][Next]_vars

\* Safety Invariants
EngineClosedWhenIdle ==
    (phase = "idle") => (~engineOpen /\ ~observerAttached /\ bufferedSamples = "empty")

WarmIdleAlwaysBounded ==
    (phase = "warmIdle") => (engineOpen /\ preRollLimitActive /\ bufferedSamples # "unbounded")

CapturingRequiresDrainComplete ==
    (phase = "capturing") => (engineOpen /\ pendingRetirements = 0 /\ ~preRollLimitActive)

DrainingHasNoLiveEngine ==
    (phase = "draining") => (~engineOpen /\ ~observerAttached /\ pendingRetirements > 0)

====
