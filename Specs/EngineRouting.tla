---- MODULE EngineRouting ----
EXTENDS Naturals
\* Backend selection, English-only Kirinki routing, removal exclusion, and generation-guarded configure.
VARIABLES
    activeVariant,
    loadedBackend,
    inferBackend,
    inferLang,
    removing,
    kirinkiInstalled,
    preferKirinkiForEN,
    switchGen,
    pendingConfigGen

vars == <<activeVariant, loadedBackend, inferBackend, inferLang, removing,
          kirinkiInstalled, preferKirinkiForEN, switchGen, pendingConfigGen>>

Variants == {"cohereMetal", "cohereCoreML", "kirinki"}
Backends == {"none", "metal", "coreML", "kirinki"}
Langs == {"none", "en", "other"}
Removals == {"none", "coreML", "kirinki"}

NextGen(g) == IF g < 3 THEN g + 1 ELSE 1

ResolvedBackend(lang) ==
    IF lang = "en" /\ kirinkiInstalled /\ removing # "kirinki"
       /\ (activeVariant = "kirinki" \/ preferKirinkiForEN)
    THEN "kirinki"
    ELSE IF activeVariant = "cohereCoreML" /\ removing # "coreML"
         THEN "coreML"
         ELSE "metal"

Init ==
    /\ activeVariant = "cohereMetal"
    /\ loadedBackend = "none"
    /\ inferBackend = "none"
    /\ inferLang = "none"
    /\ removing = "none"
    /\ kirinkiInstalled = FALSE
    /\ preferKirinkiForEN = TRUE
    /\ switchGen = 0
    /\ pendingConfigGen = 0

SwitchVariant ==
    /\ inferBackend = "none"
    /\ \E v \in Variants :
        LET raw == NextGen(switchGen)
            ng == IF raw = pendingConfigGen THEN NextGen(raw) ELSE raw
        IN /\ switchGen' = ng
           /\ activeVariant' = v
           /\ loadedBackend' = IF v # activeVariant THEN "none" ELSE loadedBackend
           /\ UNCHANGED <<pendingConfigGen, inferBackend, inferLang, removing, kirinkiInstalled, preferKirinkiForEN>>

BeginConfigure ==
    /\ inferBackend = "none"
    /\ pendingConfigGen = 0
    /\ \E v \in Variants :
        LET ng == NextGen(switchGen)
        IN /\ switchGen' = ng
           /\ pendingConfigGen' = ng
           /\ activeVariant' = v
           /\ loadedBackend' = IF v # activeVariant THEN "none" ELSE loadedBackend
           /\ UNCHANGED <<inferBackend, inferLang, removing, kirinkiInstalled, preferKirinkiForEN>>

CommitConfigure ==
    /\ pendingConfigGen # 0
    /\ pendingConfigGen = switchGen
    /\ pendingConfigGen' = 0
    /\ UNCHANGED <<activeVariant, loadedBackend, inferBackend, inferLang, removing,
                   kirinkiInstalled, preferKirinkiForEN, switchGen>>

DropStaleConfigure ==
    /\ pendingConfigGen # 0
    /\ pendingConfigGen # switchGen
    /\ pendingConfigGen' = 0
    /\ UNCHANGED <<activeVariant, loadedBackend, inferBackend, inferLang, removing,
                   kirinkiInstalled, preferKirinkiForEN, switchGen>>

SetKirinkiInstalled ==
    /\ \E val \in BOOLEAN :
        /\ (inferBackend # "kirinki" \/ val)
        /\ kirinkiInstalled' = val
        /\ loadedBackend' = IF ~val /\ loadedBackend = "kirinki" THEN "none" ELSE loadedBackend
        /\ UNCHANGED <<activeVariant, inferBackend, inferLang, removing,
                       preferKirinkiForEN, switchGen, pendingConfigGen>>

SetPreferKirinkiForEN ==
    /\ \E val \in BOOLEAN :
        /\ preferKirinkiForEN' = val
        /\ UNCHANGED <<activeVariant, loadedBackend, inferBackend, inferLang, removing,
                       kirinkiInstalled, switchGen, pendingConfigGen>>

BeginInfer ==
    /\ inferBackend = "none"
    /\ \E lang \in {"en", "other"} :
        LET target == ResolvedBackend(lang)
        IN /\ (target # "coreML" \/ removing # "coreML")
           /\ (target # "kirinki" \/ removing # "kirinki")
           /\ inferBackend' = target
           /\ inferLang' = lang
           /\ loadedBackend' = target
           /\ UNCHANGED <<activeVariant, removing, kirinkiInstalled,
                          preferKirinkiForEN, switchGen, pendingConfigGen>>

EndInfer ==
    /\ inferBackend # "none"
    /\ inferBackend' = "none"
    /\ inferLang' = "none"
    /\ UNCHANGED <<activeVariant, loadedBackend, removing, kirinkiInstalled,
                   preferKirinkiForEN, switchGen, pendingConfigGen>>

BeginRemoval ==
    /\ removing = "none"
    /\ \E target \in {"coreML", "kirinki"} :
        /\ (target # "coreML" \/ inferBackend # "coreML")
        /\ (target # "kirinki" \/ inferBackend # "kirinki")
        /\ removing' = target
        /\ loadedBackend' = IF loadedBackend = target THEN "none" ELSE loadedBackend
        /\ kirinkiInstalled' = IF target = "kirinki" THEN FALSE ELSE kirinkiInstalled
        /\ UNCHANGED <<activeVariant, inferBackend, inferLang,
                       preferKirinkiForEN, switchGen, pendingConfigGen>>

EndRemoval ==
    /\ removing # "none"
    /\ removing' = "none"
    /\ UNCHANGED <<activeVariant, loadedBackend, inferBackend, inferLang,
                   kirinkiInstalled, preferKirinkiForEN, switchGen, pendingConfigGen>>

UnloadAll ==
    /\ inferBackend = "none"
    /\ loadedBackend' = "none"
    /\ UNCHANGED <<activeVariant, inferBackend, inferLang, removing,
                   kirinkiInstalled, preferKirinkiForEN, switchGen, pendingConfigGen>>

Next ==
    \/ SwitchVariant
    \/ BeginConfigure
    \/ CommitConfigure
    \/ DropStaleConfigure
    \/ SetKirinkiInstalled
    \/ SetPreferKirinkiForEN
    \/ BeginInfer
    \/ EndInfer
    \/ BeginRemoval
    \/ EndRemoval
    \/ UnloadAll

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ activeVariant \in Variants
    /\ loadedBackend \in Backends
    /\ inferBackend \in Backends
    /\ inferLang \in Langs
    /\ removing \in Removals
    /\ kirinkiInstalled \in BOOLEAN
    /\ preferKirinkiForEN \in BOOLEAN
    /\ switchGen \in 0..3
    /\ pendingConfigGen \in 0..3

KirinkiOnlyServesEnglish ==
    inferBackend = "kirinki" => (inferLang = "en" /\ kirinkiInstalled)

NoInferDuringRemoval ==
    /\ (removing = "coreML" => inferBackend # "coreML")
    /\ (removing = "kirinki" => inferBackend # "kirinki")

IdleInferHasNoLang == (inferBackend = "none") = (inferLang = "none")

StaleConfigureCannotCommit ==
    [][(pendingConfigGen # 0 /\ pendingConfigGen' = 0 /\ pendingConfigGen # switchGen) => (activeVariant' = activeVariant)]_vars
====
