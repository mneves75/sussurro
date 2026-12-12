---- MODULE KeyboardPlane ----
VARIABLES plane, manual
vars == <<plane, manual>>
Letters == {"lettersLower", "lettersUpper"}
Planes == Letters \cup {"capsLock", "numbers", "symbols"}

Init == /\ plane = "lettersLower"
        /\ manual = FALSE

Select == /\ plane' \in {"numbers", "symbols", "lettersLower"}
          /\ manual' = FALSE

Context == /\ plane' \in (IF plane \in Letters /\ ~manual THEN Letters ELSE {plane})
           /\ UNCHANGED manual

Shift == /\ plane \in Letters \cup {"capsLock"}
         /\ plane' = IF plane = "lettersLower" THEN "lettersUpper" ELSE "lettersLower"
         /\ manual' = TRUE

Lock == /\ plane \in Letters
        /\ plane' = "capsLock"
        /\ manual' = FALSE

TypeKey == /\ plane' = IF plane = "lettersUpper" THEN "lettersLower" ELSE plane
           /\ manual' = FALSE

Next == Select \/ Context \/ Shift \/ Lock \/ TypeKey
Spec == Init /\ [][Next]_vars
TypeOK == plane \in Planes /\ manual \in BOOLEAN
OnlyLettersOverride == manual => plane \in Letters
====
