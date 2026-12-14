---- MODULE PasteDelivery ----
\* Formal specification for per-pasteboard text delivery, Secure Input exclusion,
\* read-receipt auto-submit gating, and clipboard restore invariants in TextInjector.

VARIABLES
    phase,              \* current delivery phase
    cmdVPosted,         \* BOOLEAN: synthetic Cmd+V was posted
    directAXSucceeded,  \* BOOLEAN: AX direct insertion succeeded
    readReceipt,        \* BOOLEAN: target read promised transient pasteboard string
    autoSubmitFired,    \* BOOLEAN: synthetic Return/Cmd+Return/Shift+Return posted
    clipboardRestored,  \* BOOLEAN: user clipboard snapshot restored
    clipboardDirty,     \* BOOLEAN: transient Sussurro text is currently on pasteboard
    focusMatches,       \* BOOLEAN: frontmost PID still matches expected target
    changeCountMatches, \* BOOLEAN: pasteboard changeCount matches Sussurro write
    secureInput         \* BOOLEAN: macOS Secure Event Input is active

vars == <<phase, cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
          clipboardRestored, clipboardDirty, focusMatches, changeCountMatches, secureInput>>

Phases == {
    "idle", "copiedOnly", "copiedSecureInput", "copiedFocusChanged",
    "copiedNoAccessibility", "copiedNotEditable", "directAXDone",
    "pastedWaitingRead", "readGrace", "restored", "abortedModified", "failed"
}

TypeOK ==
    /\ phase \in Phases
    /\ cmdVPosted \in BOOLEAN
    /\ directAXSucceeded \in BOOLEAN
    /\ readReceipt \in BOOLEAN
    /\ autoSubmitFired \in BOOLEAN
    /\ clipboardRestored \in BOOLEAN
    /\ clipboardDirty \in BOOLEAN
    /\ focusMatches \in BOOLEAN
    /\ changeCountMatches \in BOOLEAN
    /\ secureInput \in BOOLEAN

Init ==
    /\ phase = "idle"
    /\ cmdVPosted = FALSE
    /\ directAXSucceeded = FALSE
    /\ readReceipt = FALSE
    /\ autoSubmitFired = FALSE
    /\ clipboardRestored = FALSE
    /\ clipboardDirty = FALSE
    /\ focusMatches = TRUE
    /\ changeCountMatches = TRUE
    /\ secureInput = FALSE

StartCopyOnly ==
    /\ phase = "idle"
    /\ phase' = "copiedOnly"
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, clipboardDirty, focusMatches, changeCountMatches, secureInput>>

CopySecureInput ==
    /\ phase = "idle"
    /\ phase' = "copiedSecureInput"
    /\ secureInput' = TRUE
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, clipboardDirty, focusMatches, changeCountMatches>>

CopyFocusChanged ==
    /\ phase = "idle"
    /\ phase' = "copiedFocusChanged"
    /\ focusMatches' = FALSE
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, clipboardDirty, changeCountMatches, secureInput>>

CopyNoAccessibility ==
    /\ phase = "idle"
    /\ phase' = "copiedNoAccessibility"
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, clipboardDirty, focusMatches, changeCountMatches, secureInput>>

CopyNotEditable ==
    /\ phase = "idle"
    /\ phase' = "copiedNotEditable"
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, clipboardDirty, focusMatches, changeCountMatches, secureInput>>

DirectAXInsert ==
    /\ phase = "idle"
    /\ secureInput = FALSE
    /\ focusMatches = TRUE
    /\ phase' = "directAXDone"
    /\ directAXSucceeded' = TRUE
    /\ autoSubmitFired' \in BOOLEAN
    /\ UNCHANGED <<cmdVPosted, readReceipt, clipboardRestored, clipboardDirty,
                 focusMatches, changeCountMatches, secureInput>>

PostClipboardPaste ==
    /\ phase = "idle"
    /\ secureInput = FALSE
    /\ focusMatches = TRUE
    /\ phase' = "pastedWaitingRead"
    /\ cmdVPosted' = TRUE
    /\ clipboardDirty' = TRUE
    /\ changeCountMatches' = TRUE
    /\ UNCHANGED <<directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, focusMatches, secureInput>>

PostClipboardPasteFailed ==
    /\ phase = "idle"
    /\ secureInput = FALSE
    /\ phase' = "failed"
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, clipboardDirty, focusMatches, changeCountMatches, secureInput>>

ReceiveReadReceipt ==
    /\ phase = "pastedWaitingRead"
    /\ phase' = "readGrace"
    /\ readReceipt' = TRUE
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, autoSubmitFired, clipboardRestored,
                 clipboardDirty, focusMatches, changeCountMatches, secureInput>>

FocusLostDuringGrace ==
    /\ phase = "readGrace"
    /\ autoSubmitFired = FALSE
    /\ focusMatches' = FALSE
    /\ UNCHANGED <<phase, cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, clipboardDirty, changeCountMatches, secureInput>>

SecureInputDuringGrace ==
    /\ phase = "readGrace"
    /\ autoSubmitFired = FALSE
    /\ secureInput' = TRUE
    /\ UNCHANGED <<phase, cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 clipboardRestored, clipboardDirty, focusMatches, changeCountMatches>>

AutoSubmitAfterGrace ==
    /\ phase = "readGrace"
    /\ autoSubmitFired = FALSE
    /\ secureInput = FALSE
    /\ focusMatches = TRUE
    /\ readReceipt = TRUE
    /\ autoSubmitFired' = TRUE
    /\ UNCHANGED <<phase, cmdVPosted, directAXSucceeded, readReceipt, clipboardRestored,
                 clipboardDirty, focusMatches, changeCountMatches, secureInput>>

RestoreClipboard ==
    /\ phase \in {"pastedWaitingRead", "readGrace"}
    /\ changeCountMatches = TRUE
    /\ phase' = "restored"
    /\ clipboardRestored' = TRUE
    /\ clipboardDirty' = FALSE
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 focusMatches, changeCountMatches, secureInput>>

AbortRestoreModified ==
    /\ phase \in {"pastedWaitingRead", "readGrace"}
    /\ phase' = "abortedModified"
    /\ changeCountMatches' = FALSE
    /\ clipboardRestored' = FALSE
    /\ clipboardDirty' = FALSE
    /\ UNCHANGED <<cmdVPosted, directAXSucceeded, readReceipt, autoSubmitFired,
                 focusMatches, secureInput>>

ResetSlot ==
    /\ phase # "idle"
    /\ phase' = "idle"
    /\ cmdVPosted' = FALSE
    /\ directAXSucceeded' = FALSE
    /\ readReceipt' = FALSE
    /\ autoSubmitFired' = FALSE
    /\ clipboardRestored' = FALSE
    /\ clipboardDirty' = FALSE
    /\ focusMatches' = TRUE
    /\ changeCountMatches' = TRUE
    /\ secureInput' = FALSE

Next ==
    \/ StartCopyOnly
    \/ CopySecureInput
    \/ CopyFocusChanged
    \/ CopyNoAccessibility
    \/ CopyNotEditable
    \/ DirectAXInsert
    \/ PostClipboardPaste
    \/ PostClipboardPasteFailed
    \/ ReceiveReadReceipt
    \/ FocusLostDuringGrace
    \/ SecureInputDuringGrace
    \/ AutoSubmitAfterGrace
    \/ RestoreClipboard
    \/ AbortRestoreModified
    \/ ResetSlot

Spec == Init /\ [][Next]_vars

\* Safety Invariants
NoDoublePaste ==
    ~(directAXSucceeded /\ cmdVPosted)

SecureInputNeverPastesOrSubmits ==
    secureInput => ((~cmdVPosted \/ phase \in {"readGrace", "restored", "abortedModified"}) /\ ~autoSubmitFired)

AutoSubmitRequiresDeliveryAndFocus ==
    autoSubmitFired => ((directAXSucceeded \/ readReceipt) /\ focusMatches /\ ~secureInput)

RestoreRequiresMatchingChangeCount ==
    clipboardRestored => changeCountMatches

TerminalCleanClipboard ==
    (phase = "restored") => ~clipboardDirty

====
