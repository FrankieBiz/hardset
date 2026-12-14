# D35 — Train start screen: two quiet-refinement directions

- Status: design note for the owner's decision. No app source, test, snapshot or `DESIGN.md`
  change is included. Nothing was compiled: this machine is Linux.
- Base: `main` at `37b2673` (the merge of #87). The Train start screen was last rebuilt by #84
  (`b50d701`, "Calm the Train start screen to one primary Start"), so this note refines that
  screen rather than reopening it.
- Ruling followed: **D35**, "sleeker and more premium means quiet refinement, not a re-theme":
  more space and quiet, fewer visible rules, depth only where it clarifies hierarchy, the Scale
  untouched, the one accent kept for the primary action and a record, no gradient, glass or
  colour field introduced as an idea of its own (`DECISIONS.md`).
- Deliberately not in scope: the system-wide "sleek Apple" skin in
  `docs/design/2026-11-20-sleek-apple-spec.md` (strokes, radii, surfaces). This note changes the
  Train screen's composition and nothing else.

## 1. What the screen is today

The start screen is `HardsetRootView.startView` (`Packages/HardsetKit/Sources/HardsetFeature/HardsetRootView.swift:609`),
whose content is `startContent` (`:639`) and `startControls` (`:679`), drawing
`WorkoutCardsView` (`Packages/HardsetKit/Sources/HardsetUI/WorkoutCardsView.swift`). The record
under it is `lastWorkoutSection` (`HardsetRootView.swift:817`) and `lastWorkoutContent` (`:885`).
`DESIGN.md` documents the target at "Train start screen" (`:659`).

Top to bottom, in the saved state:

1. `ScreenHeader("Train")` with Library (word plus glyph, `HardsetRootView.swift:532`) and Settings
   as `.bare` glyphs (`HardsetRootView.swift:543`).
2. The gym line, `gymLine` (`:747`): a pin, "Training at <gym>" in `chalkDim`, a down chevron, a
   44 pt inline control; with no gym, a plus and "Add a gym to track machines" in full `chalk`.
3. The one primary Start, 56 pt `HardsetButtonStyle(.primary, size: .logger)`, reading "Start
   Upper A" or "Start workout" (`WorkoutCardsView.swift:100`).
4. One provenance line in `provenance`/`chalkDim`: "1 movement · Up next · not done yet", or
   "Starts empty. Add movements as you go." (`WorkoutCardsView.swift:122`).
5. "All workouts", an inline 44 pt control with a list glyph and a down chevron, opening a system
   menu (`WorkoutCardsView.swift:137`).
6. A full-width 1 pt `hairline` rule, `sectionRule` (`HardsetRootView.swift:878`).
7. "Last workout" (`SectionLabel`), then one 56 pt button holding the record:
   title/date and duration with a chevron (`lastWorkoutContent`, `:890`), the volume as the
   screen's one monument at 72 pt `monumentAside` with its "lb volume" unit, the caption "Sum of
   weight × reps.", the counts "1 working set · 8 reps", and beneath the button, as its own
   control, "Worked from".

The screen carries no motion of its own. The only animation is the post-preparation arrival
(`hardsetArrival()`), and the whole screen inserts at once on return from a workout.

## 2. What the renders show

Read from the `hardset-ios-ui` artifact of run `48986162261` on `b50d701`
(`app-screens/16-start-last-workout.png`, `30-light-start.png`; `snapshots/train-saved-{dark,light,dark-ax3}.png`,
`root-start-*`, `kit-workoutcards-*`). #85 (`2551700`) later rebuilt the start screen's arrival and
first-run behavior but kept the composition described here; #86–#87 change the entry accent and
docs. The composition is unchanged at `37b2673` by reading the source. No fresh render of `37b2673`
was available, so the visuals below are the `b50d701` renders and the current source.

- **Dark, no saved workout.** The top half is a stack of five full-width stops: header, gym
  invitation, Start, provenance, All workouts. The blue Start is unmistakably first. The faint
  rule then cuts the page, and the record starts around the middle with a 72 pt "800" that is the
  second-largest thing on screen. The lower third is empty.
- **Dark, with a saved workout.** The same, with "Start Upper A" and "1 movement · Up next · not
  done yet". The gym line is dim, so the only full-chalk secondary stop is All workouts.
- **Light.** The same composition; the Start is the dark blue fill on near-white and still wins.
  The record's caption and counts are the dimmest text on the page and read as one grey paragraph
  broken into two lines.
- **AX3.** The header stacks its trailing controls above the title; the record's date wraps across
  two lines; everything remains reachable and nothing truncates. Any change below must keep that.

## 3. What reads as not-yet-premium, within D35

These are composition observations, not a re-theme. Each is a candidate to fix; none is a defect.

- **O1. The hairline is the only rule, and it does work that space could do.** `sectionRule`
  (`HardsetRootView.swift:878`) is the single drawn divider on a screen whose rationale is
  "nothing is boxed". It also sits in the same uniform 12 pt rhythm as the label and the block
  (`lastWorkoutSection` uses `.regular` spacing throughout), so it separates less than it seems
  to: it is a rule inside a rhythm that is already even.
- **O2. The record is seven text stops.** Section label, title, date, monument plus unit, caption,
  counts, Worked from, plus a duration and a chevron on the title row. The caption
  and the counts are adjacent, both dim, both small, and say two different things (how the volume
  was derived; what was done), so the eye reads them as one paragraph that lost a line. D35's
  "fewer visible rules" has a type twin here: fewer competing small stops. The facts must all
  survive; the tiers need not.
- **O3. The rhythm groups the wrong pair.** Header to gym is `snug` (8), gym to Start is `block`
  (32), and Start to provenance and provenance to All workouts are `regular` (12). So the title and
  the gym read as one unit, and the Start is walled off from the context that qualifies it by the
  largest step on the page. The top should group the other way: title and gym tight, then a smaller
  step to the Start, then the Start's own lines tight. That is a space change only, and it does more
  for hierarchy than any fill.
- **O4. The same 32 pt step introduces the record, so neither block reads as more significant.**
  The gym-to-Start wall and the Start-group-to-record gap are both `block`; the record then starts
  under a rule at a 12 pt rhythm. The largest gaps therefore say "new section" twice, and the rule
  is left doing the distinguishing. Give the record a genuinely larger separation, or a plane, and
  the two halves stop competing.
- **O5. The record's hierarchy is all left edges and size.** Date, title, monument, caption,
  counts and Worked from share one left edge and differ only in size and dimness, so a 375 pt
  phone gets a tall single column where a two-column ledger (figure left, counts and derivation
  right) would read in one glance without losing a word. At AX sizes any such split must stack.
- **O6. The top block has three left edges.** In the 3× renders the gym line's leading glyph sits
  a few points right of the Start button and the provenance line, likely the plus/pin symbol's
  side bearing rather than a layout margin. Confirm on the device; if it is the bearing, align the
  glyph to the column so the header, the gym and the content share one edge.

What does not need changing: the one accent, Start first in every state, the name on the button,
the provenance sentence, the All workouts menu and its fixed order, the 72 pt monument and its
unit, the honesty caption, the Library word (it is how Volume, Progress and the notes send a
lifter to Library), the gym invitation's full-chalk weight when no gym is set, and the absence of
motion.

## 4. Two directions

| | **A — The Quiet Column** | **B — Two Planes** |
|---|---|---|
| Organizing idea | Space alone: group the top, delete the rule, compress the record's tiers | One depth step: chalk "what to do" above, iron "what you did" below |
| Rules on screen | 0 (the hairline is removed) | 0 (the hairline is replaced by a surface edge) |
| Surfaces | Canvas only | Canvas above, one full-bleed `steel` band below |
| Record layout | Three stacked tiers at one left edge | Horizontal: title/date + duration; monument + ledger column |
| New tokens | None | None (reuses `Color.steel` and `Spacing.section`) |
| `DESIGN.md` impact | Update the "under a hairline" sentence to the new spacing | Amend "nothing is boxed" to describe a plane, not a card |
| Risk | Low; a short record may leave a long quiet column | Medium; the band must read as a plane in light and under Increase Contrast |
| Thumbnail test | Reads the same, looks calmer | Reads the same, looks more composed and more expensive |

### Variant A — The Quiet Column

The screen stays on `canvas`, unboxed, and the change is rhythm and subtraction.

**What changes**

1. **Group the top.** Reduce header-to-gym to `Spacing.snug` (8) and gym-to-Start to
   `Spacing.loose` (16). The header, the gym and the Start then read as one block, and the
   provenance and All workouts hang from it at `regular` (12).
2. **Delete `sectionRule`.** The record is separated by a composed gap of `section` plus `block`
   (56, both existing tokens) instead of a drawn line. No new spacing value is introduced.
3. **Regroup `lastWorkoutContent` from seven stops to three, plus Worked from.** One title row
   (title or date, the other as a dim suffix, duration trailing); one monument row (figure plus
   unit); one dim line carrying counts and derivation together, verbatim, e.g. "1 working set · 8
   reps · Sum of weight × reps.", wrapping at AX. If the derivation reads too quietly when
   combined, keep the caption on its own line and drop the date's second line instead; the
   invariant is that a fact is never removed, only re-tiered.
4. **Keep "Worked from" as its own control** at the block's left edge under the combined line.
   Optional, owner's call: align it trailing on the counts line at ordinary sizes and stack it at
   AX.
5. **Do not change the page margin.** Keeping `Spacing.loose` (16) means the shared `ScreenHeader`
   and every other tab are untouched.

**What stays.** Start remains the first control and the only accent; the button, its label and its
56 pt height are unchanged; the provenance sentence is unchanged; the gym invitation keeps full
`chalk`; the monument stays 72 pt; the copy is verbatim; no motion is added.

**Why it is more premium.** It removes the screen's only rule and two of its small stops without
removing a fact, and it makes the top read as one decision instead of five. It spends nothing but
space and subtraction, which is D35's own definition.

**Costs and risks.** The record loses its drawn boundary, so a very short workout leaves a long
single column; that is the quiet the direction asks for, but it should be judged on the thumbnail.
Combining the caption and the counts reduces the caption's emphasis; the sentence must remain
complete and might need a slightly wider line at 375 pt. No contrast or Dynamic Type risk: all
colors and roles are unchanged.

**AX3, light, Increase Contrast.** The stack is already correct at AX3 and stays so; the combined
line wraps rather than truncating. Light and Increase Contrast are unchanged, because no surface
or color moves.

### Variant B — Two Planes

The top keeps A's grouped rhythm and the current margin. The record moves onto one full-bleed
surface step so the page reads as two planes.

**What changes**

1. **Group the top as in A**, on `canvas`.
2. **Replace the hairline with a full-bleed `steel` band** that starts where the rule is today and
   runs to the bottom safe area, under the floating tab bar. It has no outline, no corner radius
   and no shadow: it is a page plane, not a card. In dark that is `steel` `#1A1B21` against
   `canvas` `#050608`; in light, `#FFFFFF` against `#F2F2F7`.
3. **Widen the record's inset to `Spacing.section` (24)** so the plane has its own margin; the top
   plane keeps `loose` (16). This is the one place the two planes disagree, and it is deliberate:
   the step in the left edge marks the change of plane.
4. **Lay the record out horizontally at ordinary sizes.** Top row: date/title and duration.
   Below: monument plus unit on the left, and a right-aligned ledger column at `label`/`chalkDim`
   ("2 working sets", "16 reps", "Sum of weight × reps."). "Worked from" sits under the monument.
   At accessibility sizes the whole record collapses to A's stack.

**What stays.** Everything A keeps: one accent, Start first, the label, the 56 pt target, the
provenance sentence, the gym weights, the 72 pt monument, the verbatim copy, no motion.

**Why it is more premium.** The page gains a real composition instead of a stack with a divider:
the eye reads "start here" on chalk and "this is what you did" on iron, and the record stops being
an orphaned list. The thumbnail test is the strongest argument for this variant.

**Costs and risks.** It contradicts `DESIGN.md`'s "nothing on it is boxed", so the document must be
amended to describe a full-bleed plane and to say why it is not a card; that is a real cost, not a
detail. Under Increase Contrast, `steel` collapses to `canvas`, so the band disappears and the
hierarchy must survive on space alone (it does, because the grouping is A's). In light the step is
only 1.08:1, so the band may read as a rendering artifact rather than a choice and needs a light
device look. The horizontal ledger must not squeeze at 375 pt or AX3; if it does, it becomes A. The
band behind the glass tab bar needs a device check for the material edge, and the 16→24 pt step at
the plane boundary will read as a mistake to some. None of these is a token risk; all are
judgement risks that only a device pass can settle.

## 5. Recommendation

**Ship A now. Take B's horizontal record layout as the one structural idea worth adopting, but
only after a device pass; hold B's band for a later pass unless that pass says the thumbnail still
reads flat.**

The reasoning is D35's own test: a screenshot should read the same and look more expensive. A
spends nothing but space and subtraction, removes the only rule, and cannot fail the contrast,
Increase Contrast or Dynamic Type gates because it moves no color and no role. B is the stronger
thumbnail, but it buys that with a surface, a `DESIGN.md` contradiction and three device-only
risks for a gain that the owner may not see on a phone. The honest order is to render A, put the
two thumbnails beside the current screen, and only then decide whether the page still needs a
plane.

If the owner wants one direction rather than a sequence, A is the recommendation; B is recorded so
the decision is a choice between named options, not a single proposal.

## 6. Implementation sketch (no code)

- `HardsetRootView.startView` (`:609`): the outer `VStack` spacing and the two paddings around the
  gym line carry the grouping; no structural change to the scroll view.
- `HardsetRootView.gymLine` (`:747`): unchanged as a control; O6's alignment, if confirmed, is a
  leading-glyph adjustment inside its label.
- `HardsetRootView.lastWorkoutSection` (`:817`): delete `sectionRule`; the section becomes the
  label, the block and "Worked from" in one spaced stack.
- `HardsetRootView.lastWorkoutContent` (`:885`): the title row, the monument row and the combined
  line; `ledgerItems` (`:965`) already returns counts and volume separately, so the combined line
  is a formatting change, not a new derivation.
- Variant B only: the band is a background on a full-width container that owns the record, with
  the horizontal padding moved from `startContent` into the two sections so the band can be
  edge-to-edge. The tab bar is system glass above it.
- Tokens: `Spacing.snug/regular/loose/section/block`, `Color.canvas/chalk/chalkDim/steel` — all
  existing. No new spacing, color, radius, type role or motion token is proposed.
- Do not touch: `WorkoutCardsView`'s button style, label, provenance sentence or menu; the header's
  Library word and Settings glyph; the monument's 72 pt `monumentAside`; any receipt, history or
  Volume surface.

## 7. Verification

- **Linux:** `make check` on this docs-only branch passed: 355 Swift files parsed with 0 failures,
  Core 823 tests in 81 suites, Store 638 tests in 51 suites, all 234 contrast pairs at their floor,
  the figure cap and 8 interaction rules. It cannot compile SwiftUI or render a screen, and a
  docs-only diff moves no app file, so it proves nothing about the variants.
- **macOS CI:** the first proof of either variant is a branch run of `iOS build and screens`,
  read from its own artifact: `train-saved-{dark,light,dark-ax3}`, `root-start-{dark,light,dark-ax3}`,
  `kit-workoutcards-{rotation,empty,start-failed}`, the contrast variants, and the startup/preparing
  captures. Check: no truncation at AX3, the combined line wraps, light and Increase Contrast band
  behavior for B, and the arrival still lands without moving the header.
- **Device:** the phone checklist owns reach to Start with the new top rhythm, the gym line's
  44 pt target, B's band edge under the glass tab bar, and O6's left-edge alignment. None of these
  is verifiable on Linux.
- **Not claimed:** no visual, device or performance result for either variant has been produced.
  The renders cited are the current screen at `b50d701`, not a variant.

## 8. Questions for the owner

1. Is the record allowed to lose its hairline in 1.1, or only after the device pass?
2. Is B's full-bleed `steel` plane acceptable as "depth only where it clarifies hierarchy", or does
   it need a numbered ruling before it can be built?
3. Should "Worked from" share the counts line at ordinary sizes, or stay a separate control under
   the block as it is today?
