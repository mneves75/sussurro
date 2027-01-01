---- MODULE KeyboardPlane ----
VARIABLES plane, manual, held, chorded, autoCapHold
vars == <<plane, manual, held, chorded, autoCapHold>>
Letters == {"lettersLower", "lettersUpper"}
Planes == Letters \cup {"capsLock", "numbers", "symbols"}

Init == /\ plane = "lettersLower"
        /\ manual = FALSE
        /\ held = FALSE
        /\ chorded = FALSE
        /\ autoCapHold = FALSE

Select == /\ plane' \in {"numbers", "symbols", "lettersLower"}
          /\ manual' = FALSE
          /\ held' = FALSE
          /\ chorded' = FALSE
          /\ autoCapHold' = FALSE

Context == /\ plane' \in (IF plane \in Letters /\ ~manual /\ ~held THEN Letters ELSE {plane})
           /\ UNCHANGED <<manual, held, chorded, autoCapHold>>

Shift == /\ plane \in Letters \cup {"capsLock"}
         /\ \E h \in BOOLEAN :
              IF h /\ plane = "lettersUpper" /\ ~manual
              THEN /\ plane' = "lettersUpper"
                   /\ manual' = TRUE
                   /\ held' = TRUE
                   /\ chorded' = FALSE
                   /\ autoCapHold' = TRUE
              ELSE /\ plane' = IF plane = "lettersLower" THEN "lettersUpper" ELSE "lettersLower"
                   /\ manual' = TRUE
                   /\ held' = h
                   /\ chorded' = FALSE
                   /\ autoCapHold' = FALSE

Lock == /\ plane \in Letters
        /\ plane' = "capsLock"
        /\ manual' = FALSE
        /\ held' \in BOOLEAN
        /\ chorded' = FALSE
        /\ autoCapHold' = FALSE

ShiftRelease == /\ held = TRUE
                /\ held' = FALSE
                /\ chorded' = FALSE
                /\ autoCapHold' = FALSE
                /\ IF chorded
                   THEN /\ manual' = FALSE
                        /\ plane' = IF plane = "lettersUpper" THEN "lettersLower" ELSE plane
                   ELSE IF autoCapHold
                   THEN /\ manual' = TRUE
                        /\ plane' = "lettersLower"
                   ELSE /\ UNCHANGED <<plane, manual>>

TypeKey == IF held
           THEN /\ chorded' = TRUE
                /\ UNCHANGED <<plane, manual, held, autoCapHold>>
           ELSE /\ plane' = IF plane = "lettersUpper" THEN "lettersLower" ELSE plane
                /\ manual' = FALSE
                /\ autoCapHold' = FALSE
                /\ UNCHANGED <<held, chorded>>

Next == Select \/ Context \/ Shift \/ Lock \/ ShiftRelease \/ TypeKey
Spec == Init /\ [][Next]_vars
TypeOK == /\ plane \in Planes
          /\ manual \in BOOLEAN
          /\ held \in BOOLEAN
          /\ chorded \in BOOLEAN
          /\ autoCapHold \in BOOLEAN
OnlyLettersOverride == manual => plane \in Letters
ChordRequiresHeld == chorded => held
AutoCapHoldRequiresUpperHeld == autoCapHold => (held /\ plane = "lettersUpper" /\ manual)
====
