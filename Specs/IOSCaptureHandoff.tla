---- MODULE IOSCaptureHandoff ----
\* The keyboard asks the app to record and gets the text back through storage both processes share.
\* `KeyboardBridgeStore` holds one request and one transcript, `KeyboardIssuedJobLedger` the jobs of this keyboard.
\* Any app can open the recording URL, and the app also records for itself.

EXTENDS Naturals

VARIABLES
    request,     \* the job the app may still record: one at a time, for 10 s
    transcript,  \* the job whose text the keyboard may still take: one at a time, for 30 s
    issued,      \* jobs this keyboard asked for and has not taken back: each for 15 min
    asked,       \* every job this keyboard has asked for
    recordings,  \* how often a request turned the microphone on, per job
    insertions   \* how often the keyboard took the text, per job

vars == <<request, transcript, issued, asked, recordings, insertions>>

None == "none"
Asked == {"A", "B"}
Jobs == Asked \cup {"other"}  \* a dictation made in the app, or an ID that another app made up

TypeOK ==
    /\ request \in Asked \cup {None}
    /\ transcript \in Jobs \cup {None}
    /\ asked \subseteq Asked
    /\ issued \subseteq asked
    /\ recordings \in [Jobs -> 0..2]
    /\ insertions \in [Jobs -> 0..2]

Init ==
    /\ request = None
    /\ transcript = None
    /\ issued = {}
    /\ asked = {}
    /\ recordings = [job \in Jobs |-> 0]
    /\ insertions = [job \in Jobs |-> 0]

\* A new request replaces one that the app has not used.
Ask(job) ==
    /\ job \in Asked \ asked
    /\ request' = job
    /\ issued' = issued \cup {job}
    /\ asked' = asked \cup {job}
    /\ UNCHANGED <<transcript, recordings, insertions>>

OpenURL(job) ==
    /\ IF request = job
       THEN request' = None /\ recordings' = [recordings EXCEPT ![job] = @ + 1]
       ELSE UNCHANGED <<request, recordings>>
    /\ UNCHANGED <<transcript, issued, asked, insertions>>

Publish(job) ==
    /\ recordings[job] > 0 \/ job = "other"
    /\ transcript' = job
    /\ UNCHANGED <<request, issued, asked, recordings, insertions>>

\* A warm session keeps reporting that it is ready. That must not hide a transcript the keyboard has not seen.
Heartbeat == UNCHANGED vars

NextRecording ==
    /\ transcript' = None
    /\ UNCHANGED <<request, issued, asked, recordings, insertions>>

TakeText ==
    /\ IF transcript \in issued
       THEN issued' = issued \ {transcript} /\ insertions' = [insertions EXCEPT ![transcript] = @ + 1]
       ELSE UNCHANGED <<issued, insertions>>
    /\ UNCHANGED <<request, transcript, asked, recordings>>

RequestExpires == request # None /\ request' = None /\ UNCHANGED <<transcript, issued, asked, recordings, insertions>>
TranscriptExpires == transcript # None /\ transcript' = None /\ UNCHANGED <<request, issued, asked, recordings, insertions>>
JobExpires(job) == job \in issued /\ issued' = issued \ {job} /\ UNCHANGED <<request, transcript, asked, recordings, insertions>>

Next ==
    \/ \E job \in Asked : Ask(job) \/ JobExpires(job)
    \/ \E job \in Jobs : OpenURL(job) \/ Publish(job)
    \/ Heartbeat
    \/ NextRecording
    \/ TakeText
    \/ RequestExpires
    \/ TranscriptExpires

Spec == Init /\ [][Next]_vars

\* The microphone turns on only for a job this keyboard asked for, and once.
RecordsOncePerRequest == \A job \in Jobs : recordings[job] <= IF job \in asked THEN 1 ELSE 0

\* The keyboard takes a text only for a job it asked for and the app recorded, and once.
TakesEachTextOnce == \A job \in Jobs : insertions[job] <= recordings[job]

====
