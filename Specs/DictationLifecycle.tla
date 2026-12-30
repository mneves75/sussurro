------------------------- MODULE DictationLifecycle -------------------------
EXTENDS Naturals, Sequences

CONSTANTS MaxGeneration

VARIABLES
    phase,               \* "idle" | "recording" | "transcribing" | "polishing" | "result" | "error"
    micTestActive,       \* BOOLEAN
    captureActive,       \* BOOLEAN
    engineState,         \* "unloaded" | "loading" | "ready"
    pendingReload,       \* BOOLEAN
    generation,          \* 0..MaxGeneration
    historyPersisted,    \* BOOLEAN
    pasted,              \* BOOLEAN
    livePreviewInFlight  \* BOOLEAN

vars == <<phase, micTestActive, captureActive, engineState, pendingReload,
          generation, historyPersisted, pasted, livePreviewInFlight>>

Phases == {"idle", "recording", "transcribing", "polishing", "result", "error"}
EngineStates == {"unloaded", "loading", "ready"}
BusyPhases == {"recording", "transcribing", "polishing"}

TypeOK ==
    /\ phase \in Phases
    /\ micTestActive \in BOOLEAN
    /\ captureActive \in BOOLEAN
    /\ engineState \in EngineStates
    /\ pendingReload \in BOOLEAN
    /\ generation \in 0..MaxGeneration
    /\ historyPersisted \in BOOLEAN
    /\ pasted \in BOOLEAN
    /\ livePreviewInFlight \in BOOLEAN

CaptureOnlyWhenRecordingOrMicTest ==
    captureActive => (phase = "recording" \/ micTestActive)

MutualExclusionMicTestAndBusy ==
    ~(micTestActive /\ phase \in BusyPhases)

NoActiveLoadDuringTranscribingOrPolishing ==
    engineState = "loading" => phase \notin {"transcribing", "polishing"}

ZeroVanishingText ==
    pasted => historyPersisted

LivePreviewOnlyWhenRecordingOrStoppedClean ==
    livePreviewInFlight => (phase = "recording" \/ phase = "transcribing" \/ phase = "idle")

Init ==
    /\ phase = "idle"
    /\ micTestActive = FALSE
    /\ captureActive = FALSE
    /\ engineState = "unloaded"
    /\ pendingReload = FALSE
    /\ generation = 0
    /\ historyPersisted = FALSE
    /\ pasted = FALSE
    /\ livePreviewInFlight = FALSE

StartRecording ==
    /\ phase \notin BusyPhases
    /\ generation < MaxGeneration
    /\ phase' = "recording"
    /\ micTestActive' = FALSE
    /\ captureActive' = TRUE
    /\ generation' = generation + 1
    /\ historyPersisted' = FALSE
    /\ pasted' = FALSE
    /\ livePreviewInFlight' = FALSE
    /\ engineState' = IF engineState = "loading" THEN "unloaded" ELSE engineState
    /\ UNCHANGED <<pendingReload>>

StopRecordingSilent ==
    /\ phase = "recording"
    /\ phase' = "idle"
    /\ captureActive' = FALSE
    /\ livePreviewInFlight' = FALSE
    /\ UNCHANGED <<micTestActive, engineState, pendingReload, generation, historyPersisted, pasted>>

StopRecordingSpeech ==
    /\ phase = "recording"
    /\ phase' = "transcribing"
    /\ captureActive' = FALSE
    /\ livePreviewInFlight' = FALSE
    /\ UNCHANGED <<micTestActive, engineState, pendingReload, generation, historyPersisted, pasted>>

CancelRecording ==
    /\ phase = "recording"
    /\ generation < MaxGeneration
    /\ phase' = "idle"
    /\ captureActive' = FALSE
    /\ livePreviewInFlight' = FALSE
    /\ generation' = generation + 1
    /\ UNCHANGED <<micTestActive, engineState, pendingReload, historyPersisted, pasted>>

StartFileTranscribe ==
    /\ phase \notin BusyPhases
    /\ generation < MaxGeneration
    /\ micTestActive = FALSE
    /\ phase' = "transcribing"
    /\ generation' = generation + 1
    /\ historyPersisted' = FALSE
    /\ pasted' = FALSE
    /\ livePreviewInFlight' = FALSE
    /\ engineState' = IF engineState = "loading" THEN "unloaded" ELSE engineState
    /\ UNCHANGED <<micTestActive, captureActive, pendingReload>>

LaunchLivePreview ==
    /\ phase = "recording"
    /\ ~livePreviewInFlight
    /\ livePreviewInFlight' = TRUE
    /\ UNCHANGED <<phase, micTestActive, captureActive, engineState, pendingReload,
                   generation, historyPersisted, pasted>>

FinishLivePreview ==
    /\ livePreviewInFlight
    /\ livePreviewInFlight' = FALSE
    /\ UNCHANGED <<phase, micTestActive, captureActive, engineState, pendingReload,
                   generation, historyPersisted, pasted>>

FinishTranscribeToPolish ==
    /\ phase = "transcribing"
    /\ phase' = "polishing"
    /\ UNCHANGED <<micTestActive, captureActive, engineState, pendingReload,
                   generation, historyPersisted, pasted, livePreviewInFlight>>

FinishTranscribeDirect ==
    /\ phase = "transcribing"
    /\ phase' = "result"
    /\ historyPersisted' = TRUE
    /\ pasted' = TRUE
    /\ UNCHANGED <<micTestActive, captureActive, engineState, pendingReload,
                   generation, livePreviewInFlight>>

FinishHistoryOnly ==
    /\ phase \in {"transcribing", "polishing"}
    /\ phase' = "result"
    /\ historyPersisted' = TRUE
    /\ pasted' = FALSE
    /\ UNCHANGED <<micTestActive, captureActive, engineState, pendingReload,
                   generation, livePreviewInFlight>>

FinishTranscribeError ==
    /\ phase \in {"transcribing", "polishing"}
    /\ phase' = "error"
    /\ UNCHANGED <<micTestActive, captureActive, engineState, pendingReload,
                   generation, historyPersisted, pasted, livePreviewInFlight>>

FinishPolish ==
    /\ phase = "polishing"
    /\ phase' = "result"
    /\ historyPersisted' = TRUE
    /\ pasted' = TRUE
    /\ UNCHANGED <<micTestActive, captureActive, engineState, pendingReload,
                   generation, livePreviewInFlight>>

StartMicTest ==
    /\ phase \notin BusyPhases
    /\ ~micTestActive
    /\ micTestActive' = TRUE
    /\ captureActive' = TRUE
    /\ UNCHANGED <<phase, engineState, pendingReload, generation, historyPersisted, pasted, livePreviewInFlight>>

StopMicTest ==
    /\ micTestActive
    /\ micTestActive' = FALSE
    /\ captureActive' = FALSE
    /\ UNCHANGED <<phase, engineState, pendingReload, generation, historyPersisted, pasted, livePreviewInFlight>>

RequestEngineReload ==
    IF phase \in BusyPhases THEN
        /\ pendingReload' = TRUE
        /\ UNCHANGED <<phase, micTestActive, captureActive, engineState, generation,
                       historyPersisted, pasted, livePreviewInFlight>>
    ELSE
        /\ engineState' = "loading"
        /\ pendingReload' = FALSE
        /\ UNCHANGED <<phase, micTestActive, captureActive, generation,
                       historyPersisted, pasted, livePreviewInFlight>>

CompleteEngineReload ==
    /\ engineState = "loading"
    /\ phase \notin BusyPhases
    /\ engineState' = "ready"
    /\ UNCHANGED <<phase, micTestActive, captureActive, pendingReload, generation,
                   historyPersisted, pasted, livePreviewInFlight>>

RunDeferredReload ==
    /\ pendingReload
    /\ phase \notin BusyPhases
    /\ engineState' = "loading"
    /\ pendingReload' = FALSE
    /\ UNCHANGED <<phase, micTestActive, captureActive, generation,
                   historyPersisted, pasted, livePreviewInFlight>>

DismissHUD ==
    /\ phase \in {"result", "error"}
    /\ phase' = "idle"
    /\ historyPersisted' = FALSE
    /\ pasted' = FALSE
    /\ UNCHANGED <<micTestActive, captureActive, engineState, pendingReload,
                   generation, livePreviewInFlight>>

CancelTranscription ==
    /\ phase \in {"transcribing", "polishing"}
    /\ generation < MaxGeneration
    /\ phase' = "idle"
    /\ generation' = generation + 1
    /\ UNCHANGED <<micTestActive, captureActive, engineState, pendingReload,
                   historyPersisted, pasted, livePreviewInFlight>>

StaleCallbackIgnored ==
    /\ UNCHANGED vars

Next ==
    \/ StartRecording
    \/ StopRecordingSilent
    \/ StopRecordingSpeech
    \/ CancelRecording
    \/ StartFileTranscribe
    \/ LaunchLivePreview
    \/ FinishLivePreview
    \/ FinishTranscribeToPolish
    \/ FinishTranscribeDirect
    \/ FinishHistoryOnly
    \/ FinishTranscribeError
    \/ CancelTranscription
    \/ FinishPolish
    \/ StartMicTest
    \/ StopMicTest
    \/ RequestEngineReload
    \/ CompleteEngineReload
    \/ RunDeferredReload
    \/ DismissHUD
    \/ StaleCallbackIgnored

Spec == Init /\ [][Next]_vars

=============================================================================
