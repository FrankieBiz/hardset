# Hardset — decisions of record

Phase 0. Every claim below was checked against a primary source (the on-disk iOS 26.4 SDK,
SQLiteData's own source at the pinned version, or Apple's published guidelines). Where the
handoff brief and the source disagreed, the source won and the difference is recorded here.

## Verified as briefed

| Claim | Evidence |
|---|---|
| Deployment target must be iOS 26.1 | `AlarmPresentation.Alert(title:secondaryButton:secondaryButtonBehavior:)` is `@available(iOS 26.1, *)`; the `stopButton:` overload is deprecated as of 26.1. AlarmKit swiftinterface lines 62–65. |
| Widget extension is mandatory | `AlarmAttributes<Metadata>: ActivityKit.ActivityAttributes` (line 15). The rest timer's presentation is a Live Activity, renderable only from a widget extension. |
| AlarmKit has no API to change a running countdown | Full mutation surface is `schedule`, `countdown`, `cancel`, `stop`, `pause`, `resume`. ±15 s is therefore cancel-then-reschedule. |
| AlarmKit's paused presentation carries no dates | `AlarmPresentationState.Mode.Paused` has only `totalCountdownDuration` and `previouslyElapsedDuration`. `Mode.Countdown` has `startDate`/`fireDate`. The app must own the deadline. |
| Sign-out erases local data by default | Two independent paths, both default — see below. |
| Schema restrictions (UNIQUE, reserved names, additive-only) | Confirmed, and **larger** than briefed — see below. |
| AlarmKit needs no entitlement, but needs `NSAlarmKitUsageDescription` | Confirmed. Without the key, scheduling fails at runtime. |

## Corrected against the brief

### 1. The sign-out wipe has two paths, and "install a delegate" is not the fix

`SyncEngine.handleAccountChange` wipes when `delegate == nil` (SyncEngine.swift:1359-1365), **and**
`SyncEngineDelegate`'s default protocol extension wipes when a delegate exists but omits the method
(SyncEngineDelegate.swift:84-101). Swift supplies that default silently — no warning.

So the brief's proposed test ("assert the delegate is installed") is both impossible and
insufficient: `SyncEngine.delegate` is an internal non-`public` `let`, and a present-but-default
delegate still destroys data. The tests here are behavioural instead: fire a sign-out, assert the
rows survive.

Also: `SyncEngine` retains its delegate **strongly** (non-`weak` `let`), so `HardsetSyncDelegate`
holds no reference back to the engine.

### 2. Sign-out is recoverable, not unrecoverable

`deleteLocalData()` never touches CloudKit; the package's own snapshot test shows the `CKRecord`
still present afterwards. Genuinely unrecoverable data is only what never uploaded, plus anything
the user cannot find after switching accounts. The mitigation is unchanged, but the severity
framing was wrong. Unregistered tables also survive the wipe entirely.

### 3. `Task.detached` for AlarmKit does not compile — it *is* the bug

The brief's remedy fails. `AlarmManager.AlarmConfiguration` is the one non-`Sendable` type in
AlarmKit's public surface, and `schedule(id:configuration:)` is nonisolated `async`. Building the
config on the main actor and awaiting `schedule` is a hard Swift 6 error. Verified both ways:

- The brief's approach: `error: non-Sendable 'AlarmManager.AlarmConfiguration<M>'-typed result can
  not be returned from main actor-isolated global function 'makeConfig()' to nonisolated context`
- The fix (`RestAlarmService.schedule`, a `nonisolated static func` that builds *and* consumes the
  config in one isolation domain): compiles clean with `-warnings-as-errors`.

Two things the brief did not mention: `AlarmManager.shared` is fine to touch from anywhere (that
worry can be dropped), and `authorizationState` is **synchronous** — `await`ing it warns, and
switching over it requires `@unknown default`.

**Verification-method correction:** `swiftc -typecheck` gives a false all-clear on all of these.
Region-based isolation is enforced in SIL, so concurrency work must be checked with `swiftc -c`
or a real build.

### 4. The schema has more permanent constraints than briefed

Confirmed: nine reserved column names, no `UNIQUE` outside the primary key, additive-only.
Additionally, all verified in source:

- Primary keys must be `TEXT ... NOT NULL ON CONFLICT REPLACE DEFAULT (uuid())`. The
  `ON CONFLICT REPLACE` must sit immediately after `NOT NULL`. Auto-increment integers are banned.
- Every table needs a single, **non-compound** primary key — including join tables, which need a
  synthetic `id`.
- `ON DELETE` must be `CASCADE`/`SET NULL`/`SET DEFAULT`. **Omitting `ON DELETE` throws**, because
  SQLite defaults to `NO ACTION`.
- Foreign key **cycles, including self-references, are forbidden** (`.cycleDetected`). No
  `parentID REFERENCES sameTable(id)`, ever.
- Every foreign key from a synced table must target another **synced** table.
- `recordName` is `<primaryKey>:<tableName>`: ASCII, <255 bytes, no leading underscore. Enforced by
  a `RAISE(ABORT)` trigger at write time.
- SQLiteData writes its own sidecar fields (`sqlitedata_icloud_userModificationTime`, per-column
  variants, `<column>_hash` for BLOBs, `_recordChangeTag`), so those name shapes are unusable too.

**What is NOT validated** — each a way to ship a permanently broken schema with a green suite:
reserved column names (no validation exists at all), compound primary keys (origin is still
`"pk"`), `NOT NULL` without a default (the library's check is dead code), removing/renaming
columns or tables (documented only; fails silently at sync time), and — critically — **`ON DELETE`
on tables with 2+ foreign keys**, because the validator is gated on `foreignKeys.count == 1`.
In this schema that skips `machineExercises`, `sessionExercises` and `loggedSets`, so `SchemaTests`
checks all of them directly.

### 5. Bodyweight does not sync in v1

The brief's rule — HealthKit-derived values are device-local, user-typed bodyweight may sync —
has no textual basis. Guideline 5.1.3(ii) and Paid Applications Agreement 3.3.3(D) describe
"personal health information" as a **category**, source-agnostically, and 3.3.3(D) names CloudKit
explicitly. A bodyweight attached to an identity is the same information however it was entered.

The asymmetry decides it: enabling sync for a table later is additive and permitted; disabling it
later does not recall what already reached iCloud. So `bodyweightEntries` exists locally and is
**not registered** with the SyncEngine (`HardsetMigrations.deferredSyncTableNames`). Turning it on
is a deliberate decision to make with the guideline text in hand.

### 6. Privacy manifest is smaller than expected

One required-reason declaration: `NSPrivacyAccessedAPICategoryUserDefaults` / `CA92.1`.
`NSPrivacyCollectedDataTypes` is **empty**. (This once relied on RevenueCat declaring its own
purchase-history entry; RevenueCat is not linked — purchases use StoreKit 2 directly — so that must
be reassessed before any App Store build.) GRDB ships its own manifest with an
empty accessed-API list and links SQLite dynamically, so no file-timestamp or disk-space
declaration is warranted. Purchase history still must be disclosed in the App Store Connect
questionnaire, where the inheritance rule does not apply.

## Deliberate deviations from the brief

**A fourth package target, `HardsetAlarm`.** The brief specified three and placed the alarm
metadata in `HardsetCore` "Foundation-only". Those conflict: conforming to `AlarmMetadata` requires
importing AlarmKit, which ships only in the iPhoneOS SDK and is unavailable on macCatalyst, so
Core would stop building for macOS. Since `AlarmMetadata` requires nothing beyond
`Codable & Hashable & Sendable`, the conformance is a free retroactive extension in a small
iOS-only target. The payoff is concrete: the engine and store suites run on the host with
`swift test`, no simulator — which is how 54 tests run in ~0.1 s despite the brief expecting tests
couldn't run locally at all.

**GRDB declared directly.** Already transitively present and inside the locked "GRDB 7.11+ with
SQLiteData" decision; SQLiteData re-exports only a subset of it (not `Row`, which the schema
pragma tests need).

## Dependency cost, flagged

`sqlite-data` resolves to **1.10.0** and pulls in 14 packages: GRDB 7.11.1,
swift-structured-queries 0.36.0, swift-sharing, swift-dependencies, swift-perception,
swift-collections, swift-identified-collections, swift-concurrency-extras, combine-schedulers,
swift-clocks, swift-custom-dump, swift-snapshot-testing, xctest-dynamic-overlay, swift-syntax.

Two things worth knowing: `@Table`, `@Column`, `#sql` and `#bind` are **not** SQLiteData API — they
belong to swift-structured-queries, re-exported. That package is pinned at a **0.x** version, so a
0.37 could break source compatibility inside a SQLiteData patch bump. Treat it as a first-class
dependency to watch. And swift-syntax means macro expansion, which is what makes a sandboxed
`xcodebuild` fail here.

## Findings added after the first authoritative run

### 7. Spike B cannot be built as specified — `MockCloudContainer` is `package`-scoped

The brief asked for a `CKSyncEngine` conformance harness driving two stores through all six
documented sync scenarios. That is not reachable from application code.
`MockCloudContainer` is declared `package final class` in
`Sources/SQLiteData/CloudKit/Internal/MockCloudContainer.swift:7`, and `SQLiteDataTestSupport` —
the only test-facing module the package ships — contains exactly one symbol, `assertQuery`. There
is no public test double for CloudKit.

Two consequences. SQLiteData already exercises those six scenarios across ~25 files in
`Tests/SQLiteDataTests/CloudKitTests/`, so re-testing the library's merge semantics was never our
job. What *is* our job is that our schema and our delegate behave against a real container, and
that is a two-device integration test, not a unit test. Spike B is therefore redefined as section C
of `DEVICE-CHECKLIST.md`. Vendoring or forking SQLiteData to expose the mock was considered and
rejected: it buys coverage of someone else's code at the cost of owning a fork of the sync layer.

### 8. The app target cannot be compiled from a sandboxed command line

`swift test --disable-sandbox` runs the full package suite (54 tests, 7 suites) because SwiftPM's
own `--disable-sandbox` lets the macro plugin server run. `xcodebuild` has no equivalent flag —
`-disable-sandbox` is rejected as an invalid option — and fails with
`error: external macro implementation type 'SwiftMacros.TaskLocalMacro' could not be found ...
swift-plugin-server produced malformed response`. `-skipMacroValidation` clears the *trust* gate
but not this one; the plugin server itself execs fine, so the failure is in the sandboxed
plugin-server transport, not in the binary or the project.

So: **the package suite is verified, the app and widget targets are not.** They have never been
compiled in this environment. The unblock is a one-time Trust & Enable inside Xcode
(`DEVICE-CHECKLIST.md` section A), after which command-line builds should work. Until someone
confirms that, treat "the app builds" as an open question rather than an assumption — including in
any CI plan, since Xcode Cloud will hit the same macro trust step on first run.

## Findings from building the logger

### 9. StructuredQueries needs `#bind` around assigned values

`.update { $0.column = value }` fails to compile for literals *and* for optional columns, with
`'subscript(dynamicMember:)' is unavailable: Use '#bind' to explicitly wrap this value`. Variables
assigned to non-optional columns are fine, which makes the rule easy to half-learn. Wrap every
assignment.

### 10. `swiftc -typecheck` and a cached `swift build` both give false all-clears

Two separate traps, one lesson. Region-based isolation is enforced in SIL, so concurrency errors
only appear under `swiftc -c` or a real build. And `swift build --target X` happily reports
`Build of target 'X' complete!` at `[0/1]` having compiled nothing — after adding files, `touch`
the sources and confirm the compiler actually names them.

### 11. Module default isolation leaks into extensions and function references

`HardsetStore` and `HardsetUI` default to `MainActor`, so a plain `struct` or `extension` written
there is MainActor-isolated. Passing `Type.init(row:)` as a function value into a nonisolated
closure then fails with "loses global actor 'MainActor'". Every type that touches a database queue
is explicitly `nonisolated`, matching the schema types.

### 12. Record detection has to read history *before* the write

Detecting personal records after persisting the set means comparing the set against itself, so a
genuine best can never win. `SessionCoordinator.logSet` therefore reads history first, writes, and
only then announces — which also preserves the persist-before-claim rule, since a failed write
announces nothing.

### 13. Public API must not leak the `@Table` row types

The row types are `internal` and their column names are permanently frozen. Returning them from a
public method fails to compile, which is the right outcome: `SessionRecord`, `LoggedSetRecord`,
`PlannedExerciseRecord` and `CatalogEntry` are the store's public vocabulary, speaking typed
identifiers and `SessionTimeline` rather than raw `UUID`s and loose dates.

### 14. Two definitions of the pound had already appeared

`StrengthMath.displayRounded` carried a local `2.2046226218` while `WeightUnit` used the defined
`1/0.45359237`. Two constants, slightly different, three weeks into a greenfield codebase — which
is how a single-source-of-truth rule fails in practice. Conversion now goes through `WeightUnit`
only.

## The muscle taxonomy and what rests on it

### 15. Adding a muscle token is cheap; renaming one is impossible

The single fact a future contributor most needs. SQLiteData forbids column renames forever and
CloudKit's production schema is additive-only, so nothing constrains the *set of string values* a
TEXT column may hold — but a re-spelling after a build reaches a second device is a data migration
across every user's device, visible only as volume that quietly stopped counting. `Muscle`'s raw
values are pinned by a test for exactly this reason.

### 16. `MuscleKey` is a struct because Swift has no per-case access control

An enum with `case known(Muscle) / case unrecognised(String)` cannot prevent
`.unrecognised("chest")` being constructed — a distinct `Hashable` value returning an identical
`storedValue`, which would split one muscle's volume across two dictionary keys while the grand
total still reconciled. A private stored `String` with one public initialiser makes that
unrepresentable. Storage is byte-preserved and never normalised, so a round trip cannot rewrite a
peer's data.

### 17. The 0.5 indirect credit is an adopted convention, not an inherited finding

Pelland et al. fixed the weight a priori and compared three fixed schemes (1.0 / 0.5 / 0.0) for
model fit; no weight was estimated from data, and their own discussion calls it "an assumption" and
"a heuristic". The claim "the weight was fitted under that labelling, so we are entitled to it" is
false and must not appear anywhere. The `stabilizer` weight of 0 is a second Hardset convention and
is not part of the scheme that was tested. `SetCounting.source.methodology` says all of this in the
text App Review reads, and a test asserts it keeps saying it.

### 18. Three quantities, three names, so they cannot be conflated

`fractionalSets` may be compared to a curve. `hardSets` is a count of completed working sets.
`setsTouchingGroup` counts sets once per group and is the only group-level number the app may show —
summing fractional credits across a group triple-counts a bench press. `VolumeAnalyzer.report`
takes sets and attribution and nothing else, so no threshold can leak from warnings into arithmetic.

### 19. There are no weekly set targets, and that is a finding

`weeklyTarget` returns `.unevaluated` for every muscle. No per-muscle weekly target is established:
the corpus gives a dose-response relationship for eight measured sites, not targets; the ancestor's
bands were uncited practitioner numbers; and the ~4-fractional-set figure is the volume at which
modelled gain first exceeds the smallest detectable effect size — a detectability artefact, not a
biological floor. The function exists anyway so future warning code can only iterate *evaluated*
targets, which makes "warn with no target" unrepresentable.

### 20. Machine series are never merged

A single line through two different leg presses draws progress the lifter did not make. Every
machine is its own series, and `MachineChange.explanation` states the load delta and that it is "a
difference between the machines rather than a change in strength" — refusing to call it progress or
regression, because across a switch it is neither.

### 21. A broken duration is withheld, not displayed

The ancestor shipped 9,749-minute workouts to its history screen as achievements. `SessionTimeline`
already refuses to store a duration; `HistoryView` additionally renders "Length unknown" for a span
longer than any real workout, because the honest statement is that we do not know how long it took.

### 22. A build without an iCloud container opens local-only

A personal development team cannot sign the iCloud entitlement, and SQLiteData refuses to attach its
metadatabase or build its engine without a container, so such a build used to stop at "Could not open
Hardset" on every launch. `HardsetDatabase.prepareForLaunch` now resolves the entitled container the
way SQLiteData does and, when there is none, opens the database with no metadatabase and no engine.
Settings says "Saved on this iPhone only". An entitled build whose engine fails still stops at the
startup screen: rows written without the engine's triggers would never upload, so quietly running
local-only there would lose data from iCloud's point of view.

### 23. Portrait only

The logger is used standing at a machine, phone in one hand. Landscape gained nothing for that and
rotated the set grid whenever the phone was tilted on a bench, so the iPhone target supports
portrait only.

## Rulings cited elsewhere

The numbered findings above and the rulings below are two series. Code, tests and design notes cite
the second as "D15", "D21", "D30" and so on, and the first series already uses 15 and 21 for other
subjects, so these are headed with the D and are not renumbered. Each entry is written from the
places that cite it; where the repository holds no other record of a ruling, it says so.

### D15. A formula's estimate is never High

An estimated one-rep max tops out at Moderate. Only a measured single, which estimates nothing, is
High; a formula's figure is Moderate for 2 to 10 repetitions, Low at 11 and 12, and is not produced
above 12. `StrengthMath.estimatedOneRepMax` decides it beside the figure and every badge, record
line and disclosure reads it from there, so there is no second ladder. The reason is that the error
that matters is between people and between exercises (the standard error of a one-rep max predicted
from a 5-rep max was 2.98 kg on a chest press and 16.16 kg on a leg press, Reynolds 2006) and no
choice of formula removes it. The 10-repetition boundary is supported by the validation studies;
Low at 11 and 12 and nothing above is Hardset's own extrapolation and is not a cited cut. It rules
out High on any figure a formula produced, on any screen; a confidence stated anywhere but in the
estimator; and a drawn band, which would imply a calibrated interval nothing supports. How far
published formulas disagree is shown as a sentence ("Other formulas" in Worked from) and is labelled
as disagreement between formulas, never as the estimate's error. Cited in `94d7755` and in the
tests that pin the ladder (`StrengthMathTests`, `KitLogicTests`, `PitchCertaintyTests`).

### D21. The Scale: size is earned by being a measurement, and every large or capped figure is inspectable

A figure the lifter typed or the app counted may be large (`figureXL`, `countdown`, `monument`,
`monumentAside`); a figure something inferred is an estimate, is never larger than
`Tokens.Text.estimateCeiling` (28 pt at the default size) and sits beside its certainty. Every
monument and every capped estimate opens "Worked from", through a derivation in Core that runs the
figure's own inputs through the figure's own functions, and lists every set it left out. A screen
has at most one monument. It rules out an estimate drawn above 28 pt, a large figure the lifter
cannot open, a second derivation that could disagree with the figure it explains, and a monument
added without being named in `Tools/check_figure_cap.py` and `Tools/check_interaction_rules.py`.
`DESIGN.md` calls the figure roles D20; this is the same Scale, stated as the rule those roles obey.

### D30. The paid surface is "Muscle history", everywhere, in one pass

The paid unlock is named for what it now does, analysis over time, and not for the weekly grid it
replaced. The name is used in the sheet title, the Settings row, the In-App Purchase display name,
the purchase section's sentence, the store description, review notes, privacy policy, support page,
runbook and snapshot test names. It rules out aliasing the old name for a release and leaving it on
a surface: the old name describes a grid that no longer exists. Recorded in
`docs/design/2026-11-23-d24-muscle-history-design.md` (§5.3).

### D31. A set dated in the future counts in lifetime totals and never in timing

A working set dated after the moment a surface was opened is in the lifetime count and in no
window and no "last trained" date, and the surface says once, in a sentence, that
some sets are dated in the future. Nothing is clamped, dropped or shown as a negative interval, and
there is no plausibility cutoff on a lifter's own history: a mistyped import year puts a set in
2062 and the set stays. It rules out clamping a future date to today and dropping the set. Enforced
in `MuscleHistory` and its store read.

### D32. No ruling text is recoverable

Planned as part of this series and cited by number in none of the source, tests, design notes, pull
requests or commit messages in the repository, so there is nothing to record without inventing a
ruling. A pull request noted this gap for D30 to D35 as a group. The owner's ruling, if one was made,
belongs here.

### D33. When nothing can be logged yet, the accent is on the weight to type

Confirmed by the owner on 2026-12-13 (item 98), built in PR #85 and merged as `e7247da`. The number
is free: D30 to D35 were planned as a group and no ruling for 33 was cited anywhere, so this is the
first one recorded under it. A lifter's first working set of a movement with no history is blank,
and before this ruling no screen marked a first action while its largest filled control was
"Discard this workout". The rule is that, when no set in a workout can be logged, the keypad is
down, and the first working set still to log (in workout order) holds neither a figure nor a
prefill, that set's empty weight is the next action. Its dash reads in `chalk`, with a 2 pt
`plateBlue` rule (`Stroke.selected`) under it where the editing rule would sit. It rules out a
second accent on the screen, a warm-up being marked, and a motion or token added for this. The rule
leaves the moment the keypad opens or the field holds a figure. Decided by `ExerciseLogState.entrySlotID`,
which is `nil` whenever any row is loggable. The row speaks it to VoiceOver ("enter a weight next")
and answers to "Enter weight" for Voice Control. Cited in `DESIGN.md` (Point of view, plate colour rules) and in
`Packages/HardsetKit/Tests/HardsetCoreTests/ExerciseCorrectionTests.swift`.
