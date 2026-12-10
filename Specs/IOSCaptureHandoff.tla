------------------------- MODULE IOSCaptureHandoff -------------------------
EXTENDS Naturals

CONSTANTS MaxGeneration, MaxKills

VARIABLES
    extensionState,         \* "idle" | "recording" | "killed" | "transcribing" | "inserting"
    hostState,              \* "inactive" | "warm" | "recording" | "transcribing"
    walPersisted,           \* BOOLEAN: audio WAL flushed in App Group during recording
    historyPersisted,       \* BOOLEAN: transcript saved in App Group HistoryStore
    inserted,               \* BOOLEAN: text inserted via proxy or pasteboard
    killCount,              \* 0..MaxKills
    cohereAllowedInKeyboard,\* BOOLEAN
    generation,             \* 0..MaxGeneration
    activeJobGen,           \* 0..MaxGeneration
    handoffExpired,         \* BOOLEAN
    metalActive             \* BOOLEAN: Metal 4 GPU active

vars == <<extensionState, hostState, walPersisted, historyPersisted, inserted,
          killCount, cohereAllowedInKeyboard, generation, activeJobGen,
          handoffExpired, metalActive>>

ExtensionStates == {"idle", "recording", "killed", "transcribing", "inserting"}
HostStates == {"inactive", "warm", "recording", "transcribing"}

TypeOK ==
    /\ extensionState \in ExtensionStates
    /\ hostState \in HostStates
    /\ walPersisted \in BOOLEAN
    /\ historyPersisted \in BOOLEAN
    /\ inserted \in BOOLEAN
    /\ killCount \in 0..MaxKills
    /\ cohereAllowedInKeyboard \in BOOLEAN
    /\ generation \in 0..MaxGeneration
    /\ activeJobGen \in 0..MaxGeneration
    /\ handoffExpired \in BOOLEAN
    /\ metalActive \in BOOLEAN

ZeroVanishingAudio ==
    extensionState = "killed" => walPersisted

ZeroVanishingText ==
    inserted => historyPersisted

KillGuardTrips ==
    killCount >= 2 => ~cohereAllowedInKeyboard

NoMetalInBackgroundOrExtension ==
    metalActive => (hostState = "transcribing" /\ extensionState # "transcribing")

StaleGenerationRejected ==
    (extensionState = "inserting" \/ hostState = "transcribing") => activeJobGen = generation

Init ==
    /\ extensionState = "idle"
    /\ hostState = "inactive"
    /\ walPersisted = FALSE
    /\ historyPersisted = FALSE
    /\ inserted = FALSE
    /\ killCount = 0
    /\ cohereAllowedInKeyboard = TRUE
    /\ generation = 0
    /\ activeJobGen = 0
    /\ handoffExpired = FALSE
    /\ metalActive = FALSE

StartExtensionRecording ==
    /\ extensionState = "idle"
    /\ hostState \in {"inactive", "warm"}
    /\ generation < MaxGeneration
    /\ extensionState' = "recording"
    /\ walPersisted' = TRUE
    /\ historyPersisted' = FALSE
    /\ inserted' = FALSE
    /\ generation' = generation + 1
    /\ activeJobGen' = generation + 1
    /\ handoffExpired' = FALSE
    /\ UNCHANGED <<hostState, killCount, cohereAllowedInKeyboard, metalActive>>

JetsamKillExtension ==
    /\ extensionState \in {"recording", "transcribing"}
    /\ extensionState' = "killed"
    /\ killCount' = IF killCount < MaxKills THEN killCount + 1 ELSE killCount
    /\ cohereAllowedInKeyboard' = IF (killCount + 1) >= 2 THEN FALSE ELSE cohereAllowedInKeyboard
    /\ metalActive' = FALSE
    /\ UNCHANGED <<hostState, walPersisted, historyPersisted, inserted, generation, activeJobGen, handoffExpired>>

RecoverWALInHost ==
    /\ extensionState = "killed"
    /\ walPersisted
    /\ hostState \in {"inactive", "warm"}
    /\ hostState' = "transcribing"
    /\ extensionState' = "idle"
    /\ metalActive' = TRUE
    /\ UNCHANGED <<walPersisted, historyPersisted, inserted, killCount, cohereAllowedInKeyboard, generation, activeJobGen, handoffExpired>>

FinishExtensionRecordingToANE ==
    /\ extensionState = "recording"
    /\ cohereAllowedInKeyboard
    /\ extensionState' = "transcribing"
    /\ metalActive' = FALSE
    /\ UNCHANGED <<hostState, walPersisted, historyPersisted, inserted, killCount, cohereAllowedInKeyboard, generation, activeJobGen, handoffExpired>>

FinishExtensionTranscribeAndPersist ==
    /\ extensionState = "transcribing"
    /\ activeJobGen = generation
    /\ extensionState' = "inserting"
    /\ historyPersisted' = TRUE
    /\ UNCHANGED <<hostState, walPersisted, inserted, killCount, cohereAllowedInKeyboard, generation, activeJobGen, handoffExpired, metalActive>>

InsertTextFromExtension ==
    /\ extensionState = "inserting"
    /\ historyPersisted
    /\ activeJobGen = generation
    /\ inserted' = TRUE
    /\ extensionState' = "idle"
    /\ UNCHANGED <<hostState, walPersisted, historyPersisted, killCount, cohereAllowedInKeyboard, generation, activeJobGen, handoffExpired, metalActive>>

StartHostAppHop ==
    /\ extensionState = "idle"
    /\ hostState \in {"inactive", "warm"}
    /\ generation < MaxGeneration
    /\ hostState' = "recording"
    /\ walPersisted' = TRUE
    /\ historyPersisted' = FALSE
    /\ inserted' = FALSE
    /\ generation' = generation + 1
    /\ activeJobGen' = generation + 1
    /\ handoffExpired' = FALSE
    /\ metalActive' = FALSE
    /\ UNCHANGED <<extensionState, killCount, cohereAllowedInKeyboard>>

HostTranscribe ==
    /\ hostState = "recording"
    /\ hostState' = "transcribing"
    /\ metalActive' = TRUE
    /\ UNCHANGED <<extensionState, walPersisted, historyPersisted, inserted, killCount, cohereAllowedInKeyboard, generation, activeJobGen, handoffExpired>>

HostPersistAndDeliver ==
    /\ hostState = "transcribing"
    /\ activeJobGen = generation
    /\ historyPersisted' = TRUE
    /\ hostState' = "inactive"
    /\ metalActive' = FALSE
    /\ UNCHANGED <<extensionState, walPersisted, inserted, killCount, cohereAllowedInKeyboard, generation, activeJobGen, handoffExpired>>

ExpireWarmHost ==
    /\ hostState = "warm"
    /\ hostState' = "inactive"
    /\ handoffExpired' = TRUE
    /\ metalActive' = FALSE
    /\ UNCHANGED <<extensionState, walPersisted, historyPersisted, inserted, killCount, cohereAllowedInKeyboard, generation, activeJobGen>>

WarmHost ==
    /\ hostState = "inactive"
    /\ extensionState = "idle"
    /\ hostState' = "warm"
    /\ metalActive' = FALSE
    /\ UNCHANGED <<extensionState, walPersisted, historyPersisted, inserted, killCount, cohereAllowedInKeyboard, generation, activeJobGen, handoffExpired>>

Next ==
    \/ StartExtensionRecording
    \/ JetsamKillExtension
    \/ RecoverWALInHost
    \/ FinishExtensionRecordingToANE
    \/ FinishExtensionTranscribeAndPersist
    \/ InsertTextFromExtension
    \/ StartHostAppHop
    \/ HostTranscribe
    \/ HostPersistAndDeliver
    \/ ExpireWarmHost
    \/ WarmHost

Spec == Init /\ [][Next]_vars

=============================================================================
