--------------------------- MODULE PTTStateMachine ---------------------------
EXTENDS Naturals

CONSTANTS MaxTime

VARIABLES
    phase,          \* "idle" | "pressing" | "chordedHold" | "awaitingSecondTap" | "handsFreeActive" | "handsFreeStoppingPress"
    chorded,        \* BOOLEAN (used in handsFreeStoppingPress)
    pressedAt,      \* 0..MaxTime
    releasedAt,     \* 0..MaxTime
    now,            \* 0..MaxTime
    lastAction,     \* "none" | "startPTT" | "stopPTT" | "cancelPTT" | "startHandsFree" | "stopHandsFree"
    doubleTapEnabled

vars == <<phase, chorded, pressedAt, releasedAt, now, lastAction, doubleTapEnabled>>

Phases == {"idle", "pressing", "chordedHold", "awaitingSecondTap", "handsFreeActive", "handsFreeStoppingPress"}
Actions == {"none", "startPTT", "stopPTT", "cancelPTT", "startHandsFree", "stopHandsFree"}

TypeOK ==
    /\ phase \in Phases
    /\ chorded \in BOOLEAN
    /\ pressedAt \in 0..MaxTime
    /\ releasedAt \in 0..MaxTime
    /\ now \in 0..MaxTime
    /\ lastAction \in Actions
    /\ doubleTapEnabled \in BOOLEAN

ChordNeverTriggersStopPTT ==
    (phase = "chordedHold" /\ lastAction = "stopPTT") = FALSE

HandsFreeStopsOnlyFromStoppingPress ==
    lastAction = "stopHandsFree" => phase = "idle"

StartPTTOnlyEntersPressing ==
    lastAction = "startPTT" => phase = "pressing"

StartHandsFreeOnlyEntersHandsFree ==
    lastAction = "startHandsFree" => phase = "handsFreeActive"

Init ==
    /\ phase = "idle"
    /\ chorded = FALSE
    /\ pressedAt = 0
    /\ releasedAt = 0
    /\ now = 0
    /\ lastAction = "none"
    /\ doubleTapEnabled \in BOOLEAN

TickTime ==
    /\ now < MaxTime
    /\ now' = now + 1
    /\ lastAction' = "none"
    /\ UNCHANGED <<phase, chorded, pressedAt, releasedAt, doubleTapEnabled>>

ModifierDown ==
    /\ ( \/ /\ phase = "idle"
            /\ phase' = "pressing"
            /\ pressedAt' = now
            /\ lastAction' = "startPTT"
            /\ UNCHANGED <<chorded, releasedAt>>
         \/ /\ phase = "awaitingSecondTap"
            /\ IF doubleTapEnabled /\ now - releasedAt <= 1 THEN
                   /\ phase' = "handsFreeActive"
                   /\ lastAction' = "startHandsFree"
                   /\ UNCHANGED <<chorded, pressedAt, releasedAt>>
               ELSE
                   /\ phase' = "pressing"
                   /\ pressedAt' = now
                   /\ lastAction' = "startPTT"
                   /\ UNCHANGED <<chorded, releasedAt>>
         \/ /\ phase = "handsFreeActive"
            /\ phase' = "handsFreeStoppingPress"
            /\ chorded' = FALSE
            /\ lastAction' = "none"
            /\ UNCHANGED <<pressedAt, releasedAt>>
         \/ /\ phase \in {"pressing", "chordedHold", "handsFreeStoppingPress"}
            /\ lastAction' = "none"
            /\ UNCHANGED <<phase, chorded, pressedAt, releasedAt>> )
    /\ UNCHANGED <<now, doubleTapEnabled>>

ModifierUp ==
    /\ ( \/ /\ phase = "pressing"
            /\ IF now - pressedAt >= 1 THEN
                   /\ phase' = "idle"
                   /\ lastAction' = "stopPTT"
                   /\ UNCHANGED <<chorded, pressedAt, releasedAt>>
               ELSE
                   /\ phase' = IF doubleTapEnabled THEN "awaitingSecondTap" ELSE "idle"
                   /\ releasedAt' = now
                   /\ lastAction' = "cancelPTT"
                   /\ UNCHANGED <<chorded, pressedAt>>
         \/ /\ phase = "chordedHold"
            /\ phase' = "idle"
            /\ lastAction' = "none"
            /\ UNCHANGED <<chorded, pressedAt, releasedAt>>
         \/ /\ phase = "handsFreeStoppingPress"
            /\ IF chorded THEN
                   /\ phase' = "handsFreeActive"
                   /\ chorded' = FALSE
                   /\ lastAction' = "none"
                   /\ UNCHANGED <<pressedAt, releasedAt>>
               ELSE
                   /\ phase' = "idle"
                   /\ lastAction' = "stopHandsFree"
                   /\ UNCHANGED <<chorded, pressedAt, releasedAt>>
         \/ /\ phase \in {"idle", "awaitingSecondTap", "handsFreeActive"}
            /\ lastAction' = "none"
            /\ UNCHANGED <<phase, chorded, pressedAt, releasedAt>> )
    /\ UNCHANGED <<now, doubleTapEnabled>>

OtherKeyDown ==
    /\ ( \/ /\ phase = "pressing"
            /\ phase' = "chordedHold"
            /\ lastAction' = "cancelPTT"
            /\ UNCHANGED <<chorded, pressedAt, releasedAt>>
         \/ /\ phase = "awaitingSecondTap"
            /\ phase' = "idle"
            /\ lastAction' = "none"
            /\ UNCHANGED <<chorded, pressedAt, releasedAt>>
         \/ /\ phase = "handsFreeStoppingPress"
            /\ chorded' = TRUE
            /\ lastAction' = "none"
            /\ UNCHANGED <<phase, pressedAt, releasedAt>>
         \/ /\ phase \in {"idle", "chordedHold", "handsFreeActive"}
            /\ lastAction' = "none"
            /\ UNCHANGED <<phase, chorded, pressedAt, releasedAt>> )
    /\ UNCHANGED <<now, doubleTapEnabled>>

ExternalReset ==
    /\ phase' = "idle"
    /\ chorded' = FALSE
    /\ lastAction' = "none"
    /\ UNCHANGED <<pressedAt, releasedAt, now, doubleTapEnabled>>

Next ==
    \/ TickTime
    \/ ModifierDown
    \/ ModifierUp
    \/ OtherKeyDown
    \/ ExternalReset

Spec == Init /\ [][Next]_vars

=============================================================================
