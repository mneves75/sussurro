---- MODULE KeyboardInteraction ----
\* Formal specification for SussurroKeyboard gesture, Full Access gate, memory gate,
\* and Zero-Vanishing-Text ordering across Hex-inspired keyboard states.

VARIABLES
    state,                \* "idle" | "touchDown" | "styleMenu" | "fullAccessHint" |
                          \* "startingCapture" | "recordingInKeyboard" | "recordingWarmHost" |
                          \* "transcribing" | "undoReady"
    hasFullAccess,        \* BOOLEAN
    availableMemOK,       \* BOOLEAN
    warmHostActive,       \* BOOLEAN
    micOpen,              \* BOOLEAN
    persistedBeforeInsert \* BOOLEAN

vars == <<state, hasFullAccess, availableMemOK, warmHostActive, micOpen, persistedBeforeInsert>>

States == {
    "idle", "touchDown", "styleMenu", "fullAccessHint",
    "startingCapture", "recordingInKeyboard", "recordingWarmHost",
    "transcribing", "undoReady"
}

TypeOK ==
    /\ state \in States
    /\ hasFullAccess \in BOOLEAN
    /\ availableMemOK \in BOOLEAN
    /\ warmHostActive \in BOOLEAN
    /\ micOpen \in BOOLEAN
    /\ persistedBeforeInsert \in BOOLEAN

Init ==
    /\ state = "idle"
    /\ hasFullAccess \in BOOLEAN
    /\ availableMemOK \in BOOLEAN
    /\ warmHostActive \in BOOLEAN
    /\ micOpen = FALSE
    /\ persistedBeforeInsert = FALSE

\* Environment changes (while idle / fullAccessHint)
ToggleEnv ==
    /\ state \in {"idle", "fullAccessHint"}
    /\ hasFullAccess' \in BOOLEAN
    /\ availableMemOK' \in BOOLEAN
    /\ warmHostActive' \in BOOLEAN
    /\ UNCHANGED <<state, micOpen, persistedBeforeInsert>>

\* Touch down on Hex/Dictate key
HexTouchDown ==
    /\ state \in {"idle", "undoReady"}
    /\ state' = "touchDown"
    /\ micOpen' = FALSE
    /\ persistedBeforeInsert' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive>>

\* Slide > 10pt opens Style Menu without opening mic
HexSlidePastThreshold ==
    /\ state = "touchDown"
    /\ hasFullAccess = TRUE
    /\ state' = "styleMenu"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

HexSlideWithoutFullAccess ==
    /\ state = "touchDown"
    /\ hasFullAccess = FALSE
    /\ state' = "fullAccessHint"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

CloseStyleMenu ==
    /\ state = "styleMenu"
    /\ state' = "idle"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

\* 0.35s hold starts Push-to-Talk -> Warm Host or In-Keyboard Capture
HoldStartWarm ==
    /\ state = "touchDown"
    /\ hasFullAccess = TRUE
    /\ warmHostActive = TRUE
    /\ state' = "recordingWarmHost"
    /\ micOpen' = TRUE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

HoldStartInKeyboard ==
    /\ state = "touchDown"
    /\ hasFullAccess = TRUE
    /\ warmHostActive = FALSE
    /\ availableMemOK = TRUE
    /\ state' = "startingCapture"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

\* Tap release before hold threshold
TapWithoutFullAccess ==
    /\ state = "touchDown"
    /\ hasFullAccess = FALSE
    /\ state' = "fullAccessHint"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

TapStartWarm ==
    /\ state = "touchDown"
    /\ hasFullAccess = TRUE
    /\ warmHostActive = TRUE
    /\ state' = "recordingWarmHost"
    /\ micOpen' = TRUE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

TapStartInKeyboard ==
    /\ state = "touchDown"
    /\ hasFullAccess = TRUE
    /\ warmHostActive = FALSE
    /\ availableMemOK = TRUE
    /\ state' = "startingCapture"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

TapBlockedLowMemory ==
    /\ state = "touchDown"
    /\ hasFullAccess = TRUE
    /\ warmHostActive = FALSE
    /\ availableMemOK = FALSE
    /\ state' = "idle"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

FirstAudioChunkArrived ==
    /\ state = "startingCapture"
    /\ state' = "recordingInKeyboard"
    /\ micOpen' = TRUE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

StopDictation ==
    /\ state \in {"recordingInKeyboard", "recordingWarmHost"}
    /\ state' = "transcribing"
    /\ micOpen' = FALSE
    /\ persistedBeforeInsert' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive>>

CancelDictation ==
    /\ state \in {"touchDown", "startingCapture", "recordingInKeyboard", "recordingWarmHost", "styleMenu", "fullAccessHint"}
    /\ state' = "idle"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

TranscriptionSucceededWithPersistence ==
    /\ state = "transcribing"
    /\ state' = "undoReady"
    /\ micOpen' = FALSE
    /\ persistedBeforeInsert' = TRUE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive>>

\* Transcript produced but not persisted first: never insert, never offer undo (Zero-Vanishing-Text).
TranscriptionSucceededWithoutPersistence ==
    /\ state = "transcribing"
    /\ state' = "idle"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

TranscriptionFailed ==
    /\ state = "transcribing"
    /\ state' = "idle"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

ClearUndoOrDismissHint ==
    /\ state \in {"undoReady", "fullAccessHint"}
    /\ state' = "idle"
    /\ micOpen' = FALSE
    /\ UNCHANGED <<hasFullAccess, availableMemOK, warmHostActive, persistedBeforeInsert>>

Next ==
    \/ ToggleEnv
    \/ HexTouchDown
    \/ HexSlidePastThreshold
    \/ HexSlideWithoutFullAccess
    \/ CloseStyleMenu
    \/ HoldStartWarm
    \/ HoldStartInKeyboard
    \/ TapWithoutFullAccess
    \/ TapStartWarm
    \/ TapStartInKeyboard
    \/ TapBlockedLowMemory
    \/ FirstAudioChunkArrived
    \/ StopDictation
    \/ CancelDictation
    \/ TranscriptionSucceededWithPersistence
    \/ TranscriptionSucceededWithoutPersistence
    \/ TranscriptionFailed
    \/ ClearUndoOrDismissHint

Spec == Init /\ [][Next]_vars

\* Safety Invariants
FullAccessGate ==
    ~hasFullAccess => state \notin {"startingCapture", "recordingInKeyboard", "recordingWarmHost", "transcribing"}

SlideNeverOpensMic ==
    state \in {"touchDown", "styleMenu", "fullAccessHint", "idle", "transcribing", "undoReady"} => micOpen = FALSE

ZeroVanishingTextOrder ==
    state = "undoReady" => persistedBeforeInsert = TRUE

====
