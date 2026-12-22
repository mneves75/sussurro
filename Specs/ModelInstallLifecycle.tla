---- MODULE ModelInstallLifecycle ----
\* Verified model archive installation, optional compilation, atomic publish, and removal lifecycle.
VARIABLES phase, activeOp, overrideReadOnly, dictationActive, verified, markerWritten
vars == <<phase, activeOp, overrideReadOnly, dictationActive, verified, markerWritten>>

Phases == {"idle", "downloading", "verifying", "unpacking", "compiling", "publishing", "removing"}

Init ==
    /\ phase = "idle"
    /\ activeOp = 0
    /\ overrideReadOnly = FALSE
    /\ dictationActive = FALSE
    /\ verified = FALSE
    /\ markerWritten = FALSE

BeginDownload ==
    /\ phase = "idle"
    /\ ~overrideReadOnly
    /\ \E op \in {1, 2} :
        /\ phase' = "downloading"
        /\ activeOp' = op
        /\ verified' = FALSE
        /\ markerWritten' = FALSE
        /\ UNCHANGED <<overrideReadOnly, dictationActive>>

BeginLocalVerify ==
    /\ phase = "idle"
    /\ ~overrideReadOnly
    /\ \E op \in {1, 2} :
        /\ phase' = "verifying"
        /\ activeOp' = op
        /\ verified' = FALSE
        /\ markerWritten' = FALSE
        /\ UNCHANGED <<overrideReadOnly, dictationActive>>

StartVerify ==
    /\ phase = "downloading"
    /\ phase' = "verifying"
    /\ UNCHANGED <<activeOp, overrideReadOnly, dictationActive, verified, markerWritten>>

MarkVerifiedAndUnpack ==
    /\ phase = "verifying"
    /\ verified' = TRUE
    /\ phase' = "unpacking"
    /\ UNCHANGED <<activeOp, overrideReadOnly, dictationActive, markerWritten>>

StartCompile ==
    /\ phase = "unpacking"
    /\ verified
    /\ phase' = "compiling"
    /\ UNCHANGED <<activeOp, overrideReadOnly, dictationActive, verified, markerWritten>>

StartPublish ==
    /\ phase \in {"unpacking", "compiling"}
    /\ verified
    /\ phase' = "publishing"
    /\ UNCHANGED <<activeOp, overrideReadOnly, dictationActive, verified, markerWritten>>

WriteMarker ==
    /\ phase = "publishing"
    /\ verified
    /\ markerWritten' = TRUE
    /\ UNCHANGED <<phase, activeOp, overrideReadOnly, dictationActive, verified>>

BeginRemoval ==
    /\ phase = "idle"
    /\ ~overrideReadOnly
    /\ ~dictationActive
    /\ \E op \in {1, 2} :
        /\ phase' = "removing"
        /\ activeOp' = op
        /\ verified' = FALSE
        /\ markerWritten' = FALSE
        /\ UNCHANGED <<overrideReadOnly, dictationActive>>

Finish ==
    /\ phase # "idle"
    /\ phase' = "idle"
    /\ activeOp' = 0
    /\ verified' = FALSE
    /\ markerWritten' = FALSE
    /\ UNCHANGED <<overrideReadOnly, dictationActive>>

SetOverrideReadOnly ==
    /\ phase = "idle"
    /\ \E val \in BOOLEAN :
        /\ overrideReadOnly' = val
        /\ UNCHANGED <<phase, activeOp, dictationActive, verified, markerWritten>>

SetDictationActive ==
    /\ \E val \in BOOLEAN :
        /\ (~val \/ phase # "removing")
        /\ dictationActive' = val
        /\ UNCHANGED <<phase, activeOp, overrideReadOnly, verified, markerWritten>>

Next ==
    \/ BeginDownload
    \/ BeginLocalVerify
    \/ StartVerify
    \/ MarkVerifiedAndUnpack
    \/ StartCompile
    \/ StartPublish
    \/ WriteMarker
    \/ BeginRemoval
    \/ Finish
    \/ SetOverrideReadOnly
    \/ SetDictationActive

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ phase \in Phases
    /\ activeOp \in {0, 1, 2}
    /\ overrideReadOnly \in BOOLEAN
    /\ dictationActive \in BOOLEAN
    /\ verified \in BOOLEAN
    /\ markerWritten \in BOOLEAN

OverrideNeverMutated == overrideReadOnly => phase = "idle"
NoRemovalDuringDictation == dictationActive => phase # "removing"
ActiveOpMatchesBusy == (phase = "idle") = (activeOp = 0)
MarkerRequiresVerification == markerWritten => verified
====
