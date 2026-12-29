# iOS runtime services

This reference covers navigation, scale tracking, workout timing, audio,
orientation, recording and Apple Health. Use the
[isolated simulator guide](IOS_SIMULATOR_VALIDATION.md) for review commands.

## Navigation and reports

Train is the default tab, with the selected board and favorite plans. Both
`train.changeBoard` and `plans.changeBoard` open the full-page board picker;
`boardPicker.board.<BoardRevision.id>` persists the choice and returns to the
originating tab. `train.settings` opens Settings. History opens the chronological
list of detailed local sessions.

Board preview shaders compile through shared asynchronous RealityKit programs. Model
loading awaits those tasks without blocking navigation or accessibility queries;
scene updates and highlight baselines remain on the main actor. Canceling one
preview does not cancel material preparation needed by other previews.

Board detail and active workouts expose Report a problem through
`boardDetail.reportProblem` and `workout.reportProblem`. Configured Sentry User
Feedback receives the user's message, optional typed email, and ID tags
(`report_source`, `board_id`, optional `hold_id`, `plan_id`, `step_id`). Without
Sentry configuration, submission is a no-op.

DEBUG review routes can open tabs, board detail, Settings and visual fixtures.
Release ignores those routes; see the simulator guide for supported variables.

Plans uses native focus browsing, All workouts, and My routines. Focus is
optional source-audited editorial metadata; unsupported categories and empty
focus destinations are hidden. See
[the chooser classification audit](WORKOUT_CHOOSER_CLASSIFICATION_AUDIT_2026-10-05.md).
Search preserves catalog order and matches names, descriptions, and displayed
labels. Results expose actual exercise content separately from training goals.
Duration is marked approximate for variable or untimed routines.

Steps without an enclosing duration wait for explicit Next step (Finish on
the final step). They display Self-paced and never auto-advance, including
after pause/resume, background interruption, or delayed frames. Mixed routines
show the timed portion plus self-paced rather than estimating missing timings;
numeric duration filters exclude these unknown totals. Source-defined positive
cycles still advance at their stated boundary. Untimed steps suppress final
countdown audio. Stopwatch measurement remains independent of advancement.
In the custom editor, a blank Time field creates a self-paced step. General
activity instructions do not require hangboard holds. Saved summary rows retain
that activity identity and show an unspecified planned duration when no timer
was authored; older session records retain their previous defaults.
The general and wall-based warm-up guides have been removed from the catalog.
Warm-ups now includes PitchSix Recruitment Prep and Entralpi’s pre-max-hang ramp,
with concrete board steps and disclosed timer/side adaptations. See their
[source mappings](source-audits/2026-10-30-hangboard-warmups.md).

Rep-based work exposes Reps with the published target prefilled. Ranges
retain both bounds and prefill the lower bound; an unspecified count starts
blank. Optional alternatives start unselected. Zero and above-target counts
are accepted. Editing a count, recording it, or explicitly completing the work
retains the result in local history. Merely visiting a prefilled field does not
record an attempt. The [legacy routine audit](source-audits/2026-10-27-self-paced-legacy-routines.md)
maps the corrected counts and removed estimated timers to their sources.

The filter sheet stages duration, exercise, and difficulty choices until Show
workouts is tapped; Cancel discards the draft. Filter groups combine with AND,
and exercises/difficulties allow any selected value within their group. Duration
ranges are under 10 minutes, 10 to under 20 minutes, and 20 minutes or more.
Removing applied filters or clearing them leaves the current focus unchanged.

On plan detail, the first-hold preview includes the first work step's sourced
instruction and accessory text, skipping any leading rests. Session-flow rest
entries retain their recovery instructions and timing and also show the next
work instruction. Consecutive rests share that next-work cue; final rests and
empty next-work instructions omit it. In a declared repeat, a rest entry shows
an upcoming instruction only when it applies to every run; differing final
transitions omit that cue.

Session flow renders the repetition declared by the plan's block references.
The resolver retains each reference's repeat count, expanded interval range and
template display titles on the resolved plan. It preserves the original per-run
IDs and numbered labels for playback and history. The preview does not compare
prescriptions, detect repeating patterns or rewrite position counters; equal
unmarked steps remain separate. Max-hang edge selections preserve the declared
repeat ranges. Duplicating a catalog routine converts its declared repeats into
editable custom repeat ranges, retaining one template with its display labels
and the original expanded interval timings and targets.

At accessibility text sizes, board names and workout titles use the full row
width, with the favorite action below the workout. The filter action uses a
shorter label and exposes its matching count to accessibility. Empty My routines
offers routine creation; a search or filter with no matches retains refinement
guidance. Difficulty choices follow Entry, Beginner, Intermediate, and Advanced,
followed by other difficulty labels in alphabetical order.

Custom routine creation and editing place steps in sets by default. **Add set**
starts a separate one-run sequence and opens its first step for immediate editing.
**Add step** within a set appends to that set, including an earlier set without
disturbing later sets. Set repeat counts are edited inline and include the first
run (1–100). Sets move together when reordered. Child steps expose **Remove step**;
there is no separate set editor or ungroup action in the planner.

**Add circuit** starts a circuit containing one set. **Add set** inside a circuit
appends to that circuit, while the outer **Add set** action starts a standalone
set. Each circuit has an independent repeat count (1–100, including the first
round) and an optional **Rest between rounds** duration in seconds. An empty or
zero value adds no rest. Positive recovery is inserted only between rounds,
after any explicitly authored rest steps in the circuit's sets; it is omitted
after the final round. Circuits move together when reordered. Removing all the
steps in a member set removes that set, and removing all member sets removes the
circuit.

The routine has one Board picker and starts with **No board**, creating a
board-agnostic routine. Choosing a board makes it board-specific. The board choice
remains disabled when editing a saved routine because its target mode is immutable.
Routine Name and Description are editable directly. Saved difficulty, category and
tags are retained without adding those fields to the builder.

Each step shows **Exercise** and **Time**, with a persistent seconds unit. Work
steps also show **Hands**, **Fingers**, **Grip**, **Hold type**, and an optional **Depth** input in mm.
Exercise combines the persisted phase/action classifications into Hang, Isometric
pull, Loaded lift, or Rest. Rest clears work-only fields and uses fixed timing.
Saved warm-up, conditioning, and cool-down classifications are preserved. Hands
combines hand use and side into Both hands, Left hand, Right hand, or Choose at
start; the last choice remains unavailable for pull phases and isometric pulls.
Fingers allows an optional count from one to four without inventing which fingers
are engaged. Grip offers Open hand, Half crimp and Full crimp; saved grip types
remain available. Existing exact finger choices are preserved until the count is
explicitly changed. The chosen count and grip survive saving and reach the workout
cue, with a neutral finger illustration when identities are unspecified.
Loaded lift additionally shows Repetitions and optional Added weight. Its inline
**kg / lb** picker changes how weight is entered and displayed, remembering the
choice through `HangTen.customRoutine.displayUnits`. Switching units preserves the
physical quantity; stored load remains in kilograms-force. Depth stays in mm.

Selecting a generic hold type with Both hands requires a matching left/right
pair. Playback also repairs older unpinned singleton requirements saved with
Both hands, so previews, substitution choices and recorded contacts use the
pair. This repair leaves the saved definition, timing, repeats and notes intact.
Explicit shared holds, exact contacts, composite targets and two copies of a
one-hand board retain their existing meaning; a board-specific centered hold
with documented two-hand capacity remains a valid shared contact.

The single Depth input accepts one positive value or a minimum–maximum range.
An explicitly cleared input removes the depth restriction. Invalid or incomplete input
blocks Save and retains the previous prescribed depth until a valid edit is made.
A saved named depth category is shown in a caption with a Clear action rather
than converted to an invented numeric value. Unrelated edits preserve saved depth categories and hold
styles; explicitly changing Hold type clears the hidden style. These controls do
not change board geometry or the meaning of stored hold predicates.

Optional step Name and Instructions are edited directly; unnamed steps use their
exercise name. Saved accessory text is retained for playback. Expanded rows omit
redundant summaries; collapsed steps summarize exercise, time, hands, hold type, fingers and grip.
Editable fields have a visible input surface and a persistent label.

New step times start blank and must be entered by the athlete. Numeric fields have
no placeholder values. Text placeholders use examples from the canonical plan
library, not invented workouts or coaching cues. They remain examples in empty
fields and are never filled in or saved as the athlete's prescription.

| Field | Example after “e.g.” | Canonical source |
| --- | --- | --- |
| Routine Name | Metolius 10-minute · Entry | `metolius.generic-ten-minute.entry`, metadata title |
| Description | Ten 60-second hangboard sequences. | Same plan, metadata subtitle |
| Step Name (Hang) | Jug hang | `metolius.generic-ten-minute.entry.sequence-1`, step `entry.minute-1.task-1`, title |
| Instructions (Hang) | Hang from the jugs for 15 seconds. | Same step, instruction |
| Step Name (Rest) | Rest | `tension-6-and-10.sequence-1`, step `tension-6-and-10.set-1.rest-1`, title |
| Instructions (Rest) | Rest before the next hang. | Same step, instruction |

These strings come from `HangTen/Resources/PlanLibrary.json`. Loaded lift and
Isometric pull omit text examples until an applicable audited example exists.
The rest example belongs to the canonical guided adaptation of
[Tension's 6 and 10 sequence](https://tensionclimbing.com/blogs/blog/hangboarding-a-way).
The primary
[Metolius 10 Minute Sequences guide](https://www.metoliusclimbing.com/pages/10-minute-sequences-hangboard-training-guide)
was checked October 8, 2026: it specifies ten one-minute intervals and a
15-second jug hang in Entry minute 1. The instruction example is the catalog's
faithful prose adaptation of that row. The full generic app plan retains its
`adapted` provenance because other task and rest timing is expanded for guidance;
using these examples does not make a new custom routine an official Metolius plan.
See [routine authoring](ADDING_A_ROUTINE.md) for the retained source mapping and
adaptation rules.

Time is the only timing control: explicitly entering a positive duration makes the
step Timed and clears any previously stored active duration. A keyboard **Done**
action finishes text or numeric entry. For stopwatch or unspecified active timing,
duration still defines the total enclosing step time. Existing stopwatch and
unspecified timing, saved durations, and instructions remain unchanged when opened;
editing Time explicitly selects Timed. Hold compatibility failures identify the
affected step and suggest changing the hold type or depth; the builder does not
display internal validation enums. Save uses a plain toolbar button with semibold
green text so its label stays readable after keyboard, scroll, and navigation
updates.

The builder follows persistent-label and input-affordance guidance from
[Apple’s data-entry guidelines](https://developer.apple.com/design/human-interface-guidelines/entering-data)
and [NN/g’s form-label research](https://www.nngroup.com/articles/form-design-placeholders/).
[Hevy’s routine editor](https://www.hevyapp.com/features/track-workouts/) is a
reference for grouping exercise-specific inputs; [Seconds’ custom editor](https://www.intervaltimer.com/help/editors/custom-timer)
is a reference for an ordered interval list with compact summaries. These are
interaction precedents, not sources for training prescriptions. The routine and
step fields stay inline without a separate “details” group.
The editable [Figma builder reference](https://www.figma.com/design/n3GKCE4qASfJsxIe3HrzfV?node-id=24-2)
shows the reviewed field layout and audited example states.

Saving retains each authored step once with its set and count. Opening an older
routine in the planner wraps consecutive ungrouped steps in one-run sets while
retaining authored values and existing repeat counts; it changes the editable
copy until the athlete saves. `CustomRoutineSet` and the `sets` field
use the same terminology as the editor. The decoder also accepts the former
`repeatGroups` JSON field, preserving previously saved repeats; subsequent saves
write `sets`. Workout resolution expands sets in order with distinct step
identities and includes every repetition in the session duration. Editing and
duplicating a custom routine retain its sets. Reordering a member moves its
whole circuit when grouped, or its whole set otherwise; deleting a set row
removes all its members. Deleting a member removes it from the set, and deleting
every member removes the set.
Circuit declarations retain member set identities, counts and between-round
rest without copying authored steps. Older saved routines decode with no
circuits. Resolution expands each circuit's sets in order for every round,
giving all work and generated recovery intervals distinct identities. Editing,
duplicating and retargeting unsaved drafts preserve circuit declarations.
A custom routine may end in rest when that rest belongs to a declared set of
multiple steps that includes work. Every repetition retains that rest, including
the last. An ungrouped final rest or a rest-only final set remains invalid.

## Scale and manual tracking

On plan detail, Weight tracking defaults to Skip. Manual retains the entered
weight, unit and Add bodyweight choice. Scale permits explicit profile selection,
discovery, connection and disconnection before Start routine. Bluetooth
permission follows that user action. Start remains available when the scale is
unavailable; the workout records the Scale choice without fabricated samples.
Deep links have no plan-page setup state and default to Skip.

The tracking choice is snapshotted at Start and retained across the purchase
sheet. Skip and Manual omit scale preparation, the meter and samples; an unused
scale disconnect does not interrupt them. Scale activates tracking only when
initial preparation completes or is explicitly skipped. A scale that begins
streaming after an unprepared start is ignored for that session. Manual and
Skip persist the neutral Automatic profile, keeping configured scale state out
of those records.

The Motherboard profile scans its service, enables TX notifications, requests
four-sensor calibration and starts the 30 Hz stream after complete calibration.
Its parser handles fragmented or combined CRLF rows and 16-byte hex packets;
a 4,096-byte buffer cap clears overflow and reports an error. Calibration maps
ADC values to kgf; Tare subtracts current per-sensor values. Loaded-time recording
uses notification timestamps, threshold, release ratio, debounce and merge gap.
Rest is unmeasured, and the workout clock remains the planned-time authority.
Setup parser errors are fatal. During streaming, two consecutive parser errors
are tolerated; the third clears transient measurements/calibration and exposes
an error while leaving timer controls usable. A valid frame resets that streak.

Motherboard's UART UUIDs, calibration format and commands are reverse-engineered,
not an official SDK or certified force measurement. For compatibility with the
unofficial `hangtime-grip-connect` reference, the first three channels represent
left, center and right; center/right are negated before tare, and center is split
between the two displayed sides. The fourth channel participates in calibration
and tare but remains diagnostic-only. These wiring assumptions require physical
device validation after firmware changes. Other supported profiles use their
own adapters and capabilities.

The balance rocker displays the existing left/right channel shares and levels
when those shares are equal. Its display is temporally gated using the
detection configuration's own 100 ms debounce and 80% release threshold: balance
appears only after an above-threshold load is sustained, the last valid tilt is
held while a drop is pending, and a brief dip that recovers cancels that pending
drop. The raw current-force readout still updates on every sample, and
loaded-time recording is unchanged. The configured detection threshold still
governs both that display gate and recording. The sensor settings meter omits
the bodyweight baseline and
load-state labels, since live force already communicates load state. The meter
reserves its layout across zero and loaded states, so switching between them does
not change its height. The sensor settings screen focuses on the sensor profile,
detection threshold, and connection/tare controls; it no longer exposes a
bodyweight-baseline capture-duration control, though the persisted duration and
workout preparation still use that value.

Completed detailed sessions retain at most 20,000 eligible raw measurements and
record truncation when further samples are dropped. `WorkoutSessionStore` keeps
the 20 newest detailed sessions.

`HANGTEN_REVIEW_MOTHERBOARD=1` substitutes a deterministic DEBUG transport that
sends calibration and raw frames through the real service and recorder paths.
Combine `HANGTEN_REVIEW_SENSOR_DISCONNECTED=1` to exercise an explicit Connect
action. The fixture validates app integration, not radio permissions, GATT,
firmware, disconnect timing or measurement accuracy. Release always uses the
CoreBluetooth transport.

## Workout clock, audio and navigation

`WorkoutView` samples a sleep-inclusive monotonic clock four times per second.
The guided routine and its start countdown continue through app switching and
lock. On return the clock advances through elapsed intervals up to the next
self-paced step or routine completion. Explicit Pause freezes elapsed time
until Resume. A visible workout disables the idle timer. Scene inactivity stops
audio cues, pauses independent stopwatches, and closes active force-recording
intervals. Audio scheduling converts the routine deadline to awake host uptime.

On iPhone, the guided timer publishes a Live Activity with a draining ring in
the Dynamic Island and the remaining time on the Lock Screen. It shows only the
current work or rest phase and caches up to 16 timed phases through the next
manual step or completion. Date-based progress masks handle scheduled phase
boundaries even if stale updates are delayed. At the end of cached intervals
during full suspension, it shows zero until the app resumes and reconciles it.
Pause, completion and leaving the workout end the activity. App Store archives use the
separate provisioning profile for `com.hangten.training.WorkoutLiveActivity`.

`WorkoutAudioCoach` applies `.playback` / default mode / `.mixWithOthers` before
constructing or preparing the countdown backend, so preparation cannot take an
exclusive audio session or duck other apps. Actual cues add `.duckOthers` while
preserving mixing, including other apps' spoken audio. Preparation during an
active cue preserves that cue's session configuration. A preparation
configuration failure leaves numeric cues silent and can be retried. The coach
uses the persisted speaker preference. Settings → Workout audio → Countdown
sound selects Voice (the default) or Beeps for routine and guided-hang
countdowns. Both modes schedule buffers against the same host clock. Voice
speaks at 3, 2 and 1 seconds remaining. It prefers reviewed bundled audio and
falls back to Apple's PCM speech renderer with bounded retries for empty renders.
Beeps sound at 2, 1 and 0 seconds remaining. Two matching ticks precede a lower
tone when work ends or a higher tone before a start or at the end of rest.
Playback stays active for another 0.2 seconds so the final tone can finish.
Overlapping boundary tones coalesce to the later phase end, and a tick that
would overlap a boundary tone is omitted. During the final tone tail, the coach
accepts one later beep phase and starts it at its original scheduled anchor
when the current schedule completes. Duplicates and voice requests are rejected.
Failed preparation leaves numeric cues silent. Nonnumeric cues use normal speech
synthesis in both modes, and the workout speaker control mutes all cues.

Initial and skip countdowns wait for audio preparation while the scene is active.
If the scene becomes inactive with a start pending, the visible countdown starts
silently. Fixed segments arm voice at 4 seconds remaining and beeps at 3 seconds
remaining. A following fixed segment of three seconds or less joins the same
schedule. Stable audio-moment keys prevent repeat playback on timeline ticks.
Pause, cue disabling and dismissal cancel scheduled audio; speech teardown waits
for its delegate before deactivating the audio session.
Apple's [mixing option](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/mixwithothers)
and [temporary ducking option](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/duckothers)
define the session behavior; Hang Ten omits spoken-audio interruption.
The reviewed audio authoring process lives in
[CountdownAudio/README.md](../HangTen/Resources/CountdownAudio/README.md).

New sessions begin at step 1. Routine selection and Skip are disabled through
the initial countdown. Selecting another step rebases elapsed time to its start,
preserving running or paused state; selecting the current step is a no-op.
Skipping into timed work runs a three-second countdown before that step,
including when initiated while paused. During that countdown, controls and
hold/grip cues are inactive. Explicit cancellation leaves the destination
paused. Skipping the final step completes immediately.
Every seek stops old speech and reanchors cues to the new elapsed position.

Metolius source-cycle steps keep `timedWorkDuration == nil`: speech says
“Begin minute …” and the athlete completes all listed tasks, then rests within
that minute. Done — rest records the athlete's work boundary and shows the time
remaining until the original deadline. It does not restart the minute. Method
and Hooper's source-defined recovery windows use the same completion behavior.
Only time actually spent after Done contributes rest; the preceding work keeps
its unspecified duration unless independently measured. Never derive a rest
boundary from the first hang in a multi-task source cycle. See
[routine authoring](ADDING_A_ROUTINE.md).

Routine grip illustrations follow the step’s single- or double-hand prescription.
A one-hand pull on a hold that fits two hands still shows only the prescribed side;
plan previews and active workouts use the same rule. Without a routine hand
prescription, physical hold capacity retains its existing preview behavior.

When `fingerConfiguration` is omitted, hand cues display index, middle, ring and
pinky with `4 fingers (assumed)`. Explicit selections override this display
default. The fallback is not a sourced prescription and does not populate the
omitted routine or recorded field. See [the grip hand contract](grip-hand-model.md).

## Activity recording and local history

Completion records the exact selected `BoardRevision`. Source-backed plan
predicates resolve against its factual contacts and applicable position; catalog
plans do not contain contact IDs. Athlete-authored custom routines may select
exact contacts. Resolution failure does not substitute a hold or broaden a
predicate. Explicit self-selected work records that choice without an invented
contact snapshot.

Plan detail offers an explicit session adaptation when a required hold is
missing. The picker asks “Replacement for 10 mm edge” and describes each matching
choice once, such as “19 mm edge”; it resolves the appropriate contacts internally.
When compatible replacements preserve the requested hold kind, the picker offers
only those choices. Other kinds remain available as fallbacks when no valid
same-kind replacement exists. This preference follows all side, pair, grip,
finger-capacity, and position checks, so an unusable hold cannot hide a fallback.
Matching two-hand choices retain matching factual depths and shapes. Fixed
single-hand choices honor the requested side, including legacy single-contact
requirements; a pinned contact on the opposite side is rejected. Grip cues remain
separate from the hold label. Pocket finger capacities and effective position
depths remain visible so different holds do not acquire identical descriptions.
Every choice passes the same grip, finger-capacity, hand, and position checks used
for work resolution. Shared contacts must fit both sides and support two hands.
Named depth categories match only the same authored category; they do not imply
a millimeter range. Measured depths match only overlapping authored intervals,
without a numeric tolerance. Point-depth plan tasks first try a complete match
using exact measured contacts across board positions, then fall back to interval
overlap when no exact resolution is available. Training-edge choices still
require exact point measurements. Missing exact facts go through the picker.
Canonical two-hand choices on a one-hand board retain “two boards” as equipment
context; mixed simultaneous targets retain the distinct hand-to-hold assignments.
Repeated matching hold predicates with the same grip and finger context share
one choice across left-hand, right-hand, and two-hand cues. The picker offers
only factual replacements that resolve every affected hand assignment; applying
the choice preserves each task's original hand count, side, and order. Mixed
per-hand prescriptions remain distinct. Matching non-`any` two-hand tasks
require identical recorded depth values, including when neither hold records a
depth. This applies when the source leaves depth unspecified or covers a range.
Among eligible pairs the resolver prefers the widest horizontal separation,
breaking exact ties by contact ID; this is a stable board-layout choice, not a
training-depth recommendation. Kind and shape constrain candidates only when prescribed;
omitted fields and athlete-selected holds add no inferred restrictions.
Start waits until every missing
target has a valid selection. Picker edits, including partial selections and
cleared choices, are remembered locally for each plan, board revision, source
target and grip context. Reopening the plan or returning to that board restores
valid choices as editable defaults; changed targets or unavailable hold options
require a new selection. The picker remains available after restoration.
Saved choices from the previous contact-based ID format restore only when their
source cue, contact IDs, and factual replacement still validate. Conflicting
old per-hand choices require one new shared choice; clearing removes their aliases.
The training-edge picker remembers the athlete's chosen depth for each plan and
board revision, restoring it only while that size remains eligible. The Entralpi
pre-max-hang ramp requires an explicit choice on first use: “Choose depth” has no
automatic selection, first-hold highlights stay empty, and Start stays disabled.
The athlete chooses from measured depths that resolve the two-hand targets on
that board; every ramp hang and recorded contact uses the chosen depth. Clearing
the choice removes its saved default. Workout deep links enter plan detail for
this routine so they cannot bypass the training-edge setup. A board without a
resolvable measured depth leaves Start unavailable. The existing López MAW
session retains its source-backed 8–20 mm range and existing default behavior.
Lattice’s three Triple Rung 7/3 plans use the same measured-edge choice flow.
The group shows Aerobic Capacity, Aerobic Power, and Anaerobic Capacity. Their
percentages use tested maximum load, calculated as bodyweight plus added load.
The load entry may remain blank and is never logged automatically. If no
measured edge resolves, athletes can use explicit hold substitutions. The 20 mm
two-arm test is for testing only and does not set training depth.
The resulting session retains the source link and original
instructions without adding substitution descriptions, preserves interval and
task structure, and records the actual chosen holds. It does not edit the
canonical library or claim manufacturer endorsement of the athlete's choices.
Plans remain visible
in focus browsing when substitutions are needed. Workout deep links enter plan
detail when holds are missing, so they require the same explicit choices before
launching; other compatible deep links retain their direct workout launch,
except routines that require the training-edge choice described above, including
`warmup.entralpi.max-hang-ramp` and the three `lattice.7-3.*` plans when measured
edges are available.

Resolved work retains board/revision identity, optional model hash, the factual
requirement or per-hand targets, resolved contact IDs and applicable position.
Ordered source segments remain ordered records. Rest has identity and duration
but no target. In a running workout, fixed work and rest store the time actually
spent in their timeline ranges; stopwatch work stores observed active seconds.
Never-started stopwatch and genuinely untimed work omit duration.
Force recording on untimed hangs uses active sensor timestamps rather than the
waiting navigation clock, excluding pause gaps. General activities do not
collect hangboard force intervals.

Stopwatch controls begin at `00:00` and expose Start, Stop and Resume. They do
not advance the enclosing workout clock. Workout pause or scene interruption
pauses a running stopwatch. Entering rest, navigating, skipping, logging or
dismissing finalizes its value; revisiting the step retains that stopped value.

Log session creates a detailed local record through `WorkoutSessionStore` and
passes a pending record to `WorkoutHistoryService` for optional HealthKit sync.
The local detailed History list is distinct from the HealthKit-derived progress
snapshot, so a visible History row does not prove a HealthKit save or import.
End pauses the workout and offers Save session, Discard session, or Keep training.
Save retains the steps with actual activity and closes measurements before
recording history and optional HealthKit sync. An execution ledger captures the
clock before pause, navigation, skip countdown, and completion. Skipped timeline
ranges contribute no work or rest; partial attempts retain their executed time,
and repeated visits add their durations. Earlier and later activity survives a
backward jump, including a paused return to the start. Countdown and paused time
contribute no fixed activity. Independently observed stopwatch work remains
recorded even when the enclosing clock is paused. Explicitly completed loaded
lifts also retain their repetitions and entered load; they supply no synthetic
timed duration. Following unknown work timing, rest is recorded only when the
step declares its work/rest boundary; observed stopwatch time does not establish
that boundary. Save is unavailable until activity has been recorded. Discard
dismisses without history or a HealthKit write. Keep training restores the prior
running, paused, or countdown state, including any running stopwatches.

## Apple Health authorization and synchronization

Only Connect Apple Health requests workout read/write authorization. Settings
appearance and scene activation refresh sharing status without prompting.
`HangTen.healthAuthorizationRequested.v1` gates history queries and uploads;
refreshing an already-authorized sharing status also reconciles a missing flag
and enables sync. Before either event, initialization and completion use local
fallback history.

The target requires `HealthKit.framework`, the
`com.apple.developer.healthkit = true` entitlement, and nonempty
`NSHealthShareUsageDescription` / `NSHealthUpdateUsageDescription` values. The
read description explains restoration of progress on a new device.

Accepted HealthKit records must have functional-strength activity type, brand
`Hang Ten` and a nonempty `HangTen.PlanName`. New writes include the pending
UUID as `HangTen.SessionID`; this is the primary reconciliation key. Legacy
records can match normalized plan title and exact start/end dates, and the
HealthKit workout UUID is retained for retry reconciliation.

Pending/fallback records use `HangTen.pendingWorkoutHistory.v2`. They are written
locally before HealthKit upload and removed only after a readable query confirms
a matching workout. Successful uploads retain their HealthKit UUID while read
privacy hides them; failures remain retryable and do not discard local history.
An empty query is ambiguous and does not prove denied read access or no workouts.
Readable accepted HealthKit records govern the synced progress snapshot. Hang
Ten has no network history synchronization.

The Apple Health card uses sharing/write authorization for its status; Connected
does not establish readable history. The action mapping is:

| Sharing state | Status | Action |
| --- | --- | --- |
| unavailable | Unavailable | none |
| not determined | Not connected | Connect Apple Health |
| denied | Access denied | Open app settings |
| authorized | Connected | Open app settings for local fallback; otherwise none |

History source is displayed separately as synced, syncing, local fallback or
unavailable. The unavailable source alone does not create an action. Query/write
errors appear in the Health card while keeping local records. Returning from
system app settings refreshes status and enabled history without a new prompt.

Health writes use `HKWorkoutBuilder` to begin collection, add Hang Ten metadata,
end collection and finish. The workout retains its functional-strength type,
plan title, session interval, board ID/name and `HangTen.ActivitySegments.v2`
metadata. That versioned JSON rejects unknown fields and omits unsupported
values. Every builder stage reports failures. Saves require write authorization
and a positive interval; the end is capped at the earlier of planned active end
or Log session time so early completion cannot write a future end date.

## Strava auto-post

Strava posting is opt-in. The Settings card appears only when both build settings
are present, `STRAVA_CLIENT_ID` (public) and `STRAVA_TOKEN_URL` (HTTPS token
relay). No Strava client secret is bundled in the app.

Connect uses `ASWebAuthenticationSession` only after an explicit user action.
The app requests `activity:write` and validates the callback as
`hangten://<STRAVA_TOKEN_URL host>/callback` with the expected state and scope
before exchanging the code. Register that exact FQDN callback host on the Strava
developer dashboard. Tokens are stored device-only in Keychain
(`AfterFirstUnlockThisDeviceOnly`). Tokens are never forwarded through redirects.

The token relay is a minimal dependency-free Cloudflare Worker
(`Tools/Strava/worker.mjs`). It accepts `POST /token` JSON with either
`grant_type=authorization_code` and `code` or `grant_type=refresh_token` and
`refresh_token`. It validates the grant fields, injects server-side
`STRAVA_CLIENT_ID` and `STRAVA_CLIENT_SECRET`, and forwards a form-encoded
(`application/x-www-form-urlencoded`) POST to Strava's token endpoint with
`redirect:error`. It returns only the allowlisted token fields
`access_token`, `refresh_token`, and `expires_at` on success. Error responses
are sanitized. 400, 401, and 429 map to fixed local error bodies. Unexpected
upstream statuses, invalid upstream JSON or missing fields, and redirect
failures return a generic 502. Raw upstream payloads and secrets are never
returned.

Deploy the Worker with `STRAVA_CLIENT_ID` and `STRAVA_CLIENT_SECRET` secrets.
Set iOS build settings to the Worker URL. For local development put the values
in `HangTen/Config/Analytics.local.xcconfig`. For release builds configure the
GitHub repository Actions variables `STRAVA_CLIENT_ID` and `STRAVA_TOKEN_URL`.
Apply a recommended edge rate limit to the public `/token` endpoint.

Local xcconfig example

```xcconfig
STRAVA_CLIENT_ID = 12345
STRAVA_TOKEN_URL = https:/$()/<your-worker-domain>/token
```

Official Strava references
- [Strava API Authentication](https://developers.strava.com/docs/authentication/)
- [Strava API Reference](https://developers.strava.com/docs/reference/)

After a successful local workout save, Hang Ten may enqueue that saved session's
title, local start time, and duration for Strava. It does not scan history. It
does not post while disconnected or paused. It clears queued posts on disconnect
or account change so stale cross-account posts cannot leak. Disconnect also
attempts best-effort deauthorization and always clears local state.

Delivery is best-effort. Offline and definite transport failures retry later.
429 retries later. 5xx activity responses are treated as ambiguous (including
502 and 504 proxy responses after a possible backend commit) and are not blindly
retried to avoid duplicates. Revoked or invalid grants require reconnect.

Release and privacy. Strava credentials are a public client ID and a server-held
secret only. iOS CI passes only optional public vars (`STRAVA_CLIENT_ID`,
`STRAVA_TOKEN_URL`) as xcodebuild build settings. No Strava secret is used in
iOS CI. The in-app disclosure states that new workouts are posted with title,
start time, and duration and that the user's Strava privacy settings apply.

## Orientation and validation

The target supports portrait and both landscape orientations on iPhone, and all
orientations on iPad. Layout follows actual view dimensions and shares workout
state, so rotation preserves time, pause state and highlights. DEBUG orientation
routes request scene geometry; production follows device/user orientation.

Use an owned simulator to review countdown, seek/skip, stopwatch, background
timer continuity, both layouts, explicit and assumed finger cues, local logging, End
session, and Health authorization/source/error states. Run affected focused
tests rather than treating a build as behavioral validation.

Compile-only builds may disable signing; Health permission reviews require the
simulator signature and effective HealthKit entitlement. Simulator `codesign`
output can be empty while `HangTen.app-Simulated.xcent` retains the entitlement.
For a device app, inspect it with:

```sh
rtk proxy codesign -d --entitlements :- <path-to-HangTen.app>
```

Repeat radio/force checks, HealthKit writes and cross-device restoration on
signed physical devices before release. Review audible timing with audio enabled
and alongside other audio to verify ducking. Simulator fixtures and UI tests do
not establish device measurement accuracy or cross-device Health restoration.
