---- MODULE CompanionRouting ----
\* The iPhone side of Mac pairing: `CompanionSessionController`.
\* Audio may go only to the Mac the user is paired with and agreed to use, although pairing, consent and the
\* routing preference can all change faster than the network client is reconfigured.

EXTENDS Naturals, Sequences

VARIABLES
    paired,      \* the pairing in the Keychain
    consent,     \* the user agreed to send audio to it
    preference,  \* the routing the user picked
    pairing,     \* a pairing attempt is running, and only the newest one counts
    queue,       \* client configurations that have not finished, oldest first
    client,      \* the Mac the network client is set to
    synced       \* the Mac the controller knows the client is set to

vars == <<paired, consent, preference, pairing, queue, client, synced>>

None == "none"
Macs == {"A", "B"}  \* two are enough to tell a new Mac from the old one
Preferences == {"auto", "companionOnly", "localOnly"}

\* The Mac the client should be set to now, and the one it ends up with once the queue is empty.
Wanted == IF consent /\ preference # "localOnly" /\ ~pairing THEN paired ELSE None
Target == IF queue = <<>> THEN client ELSE queue[Len(queue)]
CanRoute == Wanted # None /\ synced = Wanted

TypeOK ==
    /\ paired \in Macs \cup {None}
    /\ consent \in BOOLEAN
    /\ preference \in Preferences
    /\ pairing \in BOOLEAN
    /\ queue \in Seq(Macs \cup {None})
    /\ client \in Macs \cup {None}
    /\ synced \in Macs \cup {None}

Init ==
    /\ paired \in Macs \cup {None}
    /\ consent \in BOOLEAN
    /\ preference \in Preferences
    /\ pairing = FALSE
    /\ queue = <<>>
    /\ client = Wanted
    /\ synced = Wanted

\* Routing closes at once and opens again when the newest configuration has finished.
Reconfigure ==
    /\ queue' = Append(queue, Wanted')
    /\ synced' = None
    /\ UNCHANGED client

ClientUntouched == UNCHANGED <<queue, client, synced>>

FinishSync ==
    /\ queue # <<>>
    /\ client' = Head(queue)
    /\ queue' = Tail(queue)
    /\ synced' = IF Len(queue) = 1 THEN Head(queue) ELSE synced
    /\ UNCHANGED <<paired, consent, preference, pairing>>

\* A new attempt replaces an older one that is still running.
StartPair ==
    /\ pairing' = TRUE
    /\ UNCHANGED <<paired, consent, preference>>
    /\ Reconfigure

\* The new Mac is contacted only after the old one has left the client.
PairSucceeds(mac) ==
    /\ pairing
    /\ queue = <<>>
    /\ pairing' = FALSE
    /\ paired' = mac
    /\ consent' = TRUE  \* given in the pairing dialog
    /\ UNCHANGED preference
    /\ Reconfigure

\* The Mac, the network or the Keychain refused, so the earlier pairing comes back.
PairFails ==
    /\ pairing
    /\ queue = <<>>
    /\ pairing' = FALSE
    /\ UNCHANGED <<paired, consent, preference>>
    /\ IF Wanted' = None THEN ClientUntouched ELSE Reconfigure

\* The user agrees to a pairing kept from an earlier build.
Confirm ==
    /\ paired # None
    /\ pairing' = FALSE
    /\ consent' = TRUE
    /\ UNCHANGED <<paired, preference>>
    /\ Reconfigure

\* The Keychain can refuse to delete the pairing. Consent goes either way.
Unpair(deleted) ==
    /\ pairing' = FALSE
    /\ consent' = FALSE
    /\ paired' = IF deleted THEN None ELSE paired
    /\ UNCHANGED preference
    /\ Reconfigure

SetPreference(choice) ==
    /\ preference # choice
    /\ preference' = choice
    /\ UNCHANGED <<paired, consent>>
    /\ pairing' = (pairing /\ choice # "localOnly")
    /\ IF pairing' = pairing /\ Wanted' = Wanted THEN ClientUntouched ELSE Reconfigure

Next ==
    \/ FinishSync
    \/ StartPair
    \/ \E mac \in Macs : PairSucceeds(mac)
    \/ PairFails
    \/ Confirm
    \/ \E deleted \in BOOLEAN : Unpair(deleted)
    \/ \E choice \in Preferences : SetPreference(choice)

Spec == Init /\ [][Next]_vars

QueueIsBounded == Len(queue) <= 3

\* Routing is open only while the client is set to the Mac the user agreed to.
OnlyToTheAgreedMac ==
    CanRoute => client = paired /\ consent /\ preference # "localOnly" /\ ~pairing

\* The last configuration follows the user's latest choice. Once the queue is empty, a Mac the user left is out of the
\* client and a Mac the user agreed to is in use.
NewestChoiceWins == Target = Wanted
SettlesOnTheChoice == queue = <<>> => synced = Wanted

\* A configuration cuts the client's connections: dictations in progress, and the pairing request itself.
NoRequestIsCut == CanRoute => queue = <<>>
PairingRequestIsNotCut ==
    [][pairing /\ pairing' /\ queue = <<>> /\ ~StartPair => queue' = <<>>]_vars

\* Consent comes only from the user and always ends with an unpair, even when the Keychain keeps the pairing.
ConsentIsTheUsers ==
    [][/\ consent' /\ ~consent => Confirm \/ \E mac \in Macs : PairSucceeds(mac)
       /\ (\E deleted \in BOOLEAN : Unpair(deleted)) => ~consent']_vars

\* Nothing but the user changes the preference, so pairing again after an unpair uses the Mac again.
PreferenceIsTheUsers ==
    [][preference' # preference => \E choice \in Preferences : SetPreference(choice)]_vars

====
