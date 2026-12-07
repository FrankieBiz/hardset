# Hardset: the first 1,000 users

A no-paid-spend plan for the first 90 days after launch. The target is 1,000 installs, with a
quality check that the people who install can actually log a set. The plan is built from
`docs/release/LAUNCH-KIT.md` and the 2026-12-02 market memo, and it treats distribution as the
product's bottleneck, not another feature.

Budget: **$0** for media, creators, placement and review schemes. The $99 Apple Developer Program
membership is a prerequisite for shipping (`LAUNCH-SCHEDULE.md` T0), not a marketing spend.

## What 1,000 means

Hardset has no account, no analytics and no server. That is the product, and this plan does not
add any of them to measure growth. So "1,000 users" has to be defined in a way the owner can
actually count:

- **Primary count:** 1,000 App Store installs in the first 90 days, split by campaign link. App
  Store Connect reports app units and campaign attribution; the owner keeps the weekly ledger.
- **Quality check:** a TestFlight cohort of 20-30 people uses the app for real training for seven
  days and answers five questions. Their answers show whether installs become people who log
  sets, which the install count cannot show.
- **Strict definition:** 1,000 people who logged at least one set. This cannot be measured without
  analytics, so the plan does not claim it. The 1,000 is an install target with a tested cohort,
  and every report says so.

The 90 days start on R, the day the App Store listing goes live (`LAUNCH-SCHEDULE.md`). The plan
assumes the owner has about 8 hours a week, the ceiling in `LAUNCH-KIT.md` §5. It spends no money
on ads, influencers, placement or review schemes.

## The honest starting point

The 2026-12-02 memo is blunt about the market: Health & Fitness is concentrated, the median
earning app makes about $643 a month, and Hardset is narrower than every competitor in the
teardown. Its only hard-to-copy claim is the certainty label. The memo's base case is 300-800
units in year one, not 1,000 in 90 days.

That makes 1,000 a stretch target, not a forecast. The plan is designed to reach it if App Store
search lands near the top of its estimate and one community post or one press mention travels.
If that does not happen, the day-30 and day-60 checkpoints below say so early, and the response is
to concentrate on the channel that is working, not to add a sixth channel.

The memo's decision is A + C: ship the wedge, then spend 90 days on distribution, not features.
This plan is C. It does not add a feature, a subscription or a growth SDK. The coaching pivot stays
behind the memo's gate of 1,000 paying users or 5,000 monthly actives; 1,000 installs does not open
that gate.

## The five channels

| # | Channel | What to post | Cadence | Metric | Kill condition |
| --- | --- | --- | --- | --- | --- |
| 1 | App Store search and listing | The metadata and screenshots already in `APP-STORE-METADATA.md`; no new claims | Set at launch, then one 30-minute review a week for four weeks; change one variable at a time | Impressions, product-page views, installs, view-to-install rate; campaign `aso` | After 30 days and 1,000 impressions, if view-to-install is under 10% and search terms show no relevant queries, stop weekly tuning; keep the listing as the landing page |
| 2 | Evidence-based community replies | Answers to existing threads about logs, volume counting and machine changes; the comment frameworks in `LAUNCH-PLAN.md` §4; disclose when linking | Three replies a week, one community post a week at most; read the current rules first | Eight replies in 30 days that get a human answer; 10 installs via `community`; zero moderator removals | One removal or ban, or four weeks with fewer than three replies, stops that place; do not repost |
| 3 | Launch posts and the demo clip | `LAUNCH-KIT.md` Post 1, Post 2 and Post 3; the 30-second clip from §3 | One post a week for three weeks, on different days; reply for 48 hours; reuse the clip, do not refilm | Each post gets at least five substantive replies and 10 installs via its own campaign link; the clip post gets more replies than the same post without it | A post with fewer than two replies and fewer than five installs after 72 hours is not reposted or rewritten; move on |
| 4 | TestFlight cohort and review engine | The invitation and five questions in `LAUNCH-KIT.md` §4; an optional, neutral App Store review note sent equally to all testers who finish the cohort (never filtered by their answers) | Recruit in week 1; questions on day 7; optional neutral review note in launch week; no incentives | 15 testers install; eight return all five answers; four choose (a) or (b); five honest reviews | Fewer than eight answers means recruitment, not the app: stop promotion and recruit. A question-3 mismatch stops everything until it is fixed |
| 5 | Earned media and creators | One tailored email per person from `PRESS-CONTACTS.md`, using the facts in `PRESS-ONE-PAGER.md`; live link; demo clip on request | Five first-wave emails on R; one follow-up on R+3; second five on R+7 only if the first wave shows a signal | 10 pitches, at least one reply, at least one mention or piece, installs via `press` | Ten pitches and one follow-up each with no reply stops the channel; no paid coverage, no mass mail, no second wave without a signal |

### 1. App Store search and listing

This is not a channel to measure on its own; it is where every other channel lands. It is also the
only channel that works while the owner sleeps. The metadata is already written in
`APP-STORE-METADATA.md`: name, subtitle, keywords, description, screenshots and the Lifetime
description. Do not rewrite it during the 90 days; change one variable at a time and give it a
week.

The search terms to watch are the ones already in the keyword string: "workout log",
"hypertrophy", "lifting log", "gym tracker", "weightlifting", "bodybuilding", "RPE" and "rep max".
The listing will not win the head terms against Hevy or Strong. The winnable long tail is
the method: "volume tracker", "sets per muscle", "workout log no subscription", "local only
workout log", "machine specific lifting log". Those phrases are not all in the keyword field; the
description and site copy already carry the method, so use the weekly review to see which phrase
the listing actually surfaces for, not to rewrite the claims.

Cadence: at launch, check that the page loads and the first screenshot is the one in
`APP-STORE-METADATA.md`. Then once a week for four weeks, read the search terms and the
view-to-install rate. Change one thing: the subtitle, the first screenshot, or the keyword order.
Never change all three in the same week, or the result tells you nothing.

The metric is the conversion from product-page view to install, not raw impressions. A page with
1,000 impressions and 30 installs is a 3% conversion; a page with 100 views and 30 installs is a
30% conversion, and the second is the one to fix the traffic for. The campaign link for this
channel is `aso`.

Kill condition: after 30 days and 1,000 impressions, if conversion is under 10% and the search
terms show no relevant queries, stop the weekly tuning. Keep the listing as the landing page, but
spend the time on channels 2 and 3. Do not add keywords that the app does not support to chase
traffic.

### 2. Evidence-based community replies

The places named in `LAUNCH-PLAN.md` are r/naturalbodybuilding, r/weightroom, the Stronger By
Science forum or Discord, and 3D Muscle Journey. The current rules of each place decide whether a
post is allowed; the owner reads the sidebar, pinned post or channel topic before posting. This
plan does not assume permission.

What to post: answers, not announcements. A lifter asking why their volume count disagrees with
another app is the opening. The useful reply is the arithmetic: a completed working set credits
1.0 to each direct muscle and 0.5 to each indirect one; the app says the 0.5 is an adopted
convention; tap a count to see the sets behind it; there is no target line because no weekly set
target is established. If the reply needs a link, disclose "I made this" in the same comment. If
the place forbids links, do not link; the answer still has to be useful.

Cadence: three replies a week across the set, at most one post a week in a place that explicitly
allows tool posts. Do not cross-post the same text. Do not reply to a thread that is more than a
few days old unless it is still active. Do not argue with a moderator.

The metric is not "posts published". It is eight replies in 30 days that get a human response, 10
installs through the `community` campaign link, and zero removals. A reply that gets no answer is
not a failure by itself; a reply that gets a moderator removal is.

Kill condition: one removal or ban stops that place. Do not repost, do not use a new account, do
not ask a friend to post it. Four weeks with fewer than three replies means the place is not
working; stop it and put the time into the place that is. If two places remove a post, stop the
channel and re-read the rules before trying a third.

### 3. Launch posts and the demo clip

The three drafts are in `LAUNCH-KIT.md` §2. They are drafts for the owner to make true, not scripts
to paste. The first-person lines ("I count weekly sets in a spreadsheet", "my log used to show
me") must be rewritten to what actually happened, or cut. A community that checks numbers will
check a story.

Post 1 is the evidence-based lifting thread: the arithmetic, the 0.5 convention, the "no target
line" decision, and a question that can be answered by criticising the app. Post 2 is the general
fitness self-promotion thread: the two-gym problem and the separate machine histories. Post 3 is
the forum or Discord: the estimated 1RM and the certainty labels. One post per place. On launch
day, publish the owner-account announcement with the 30-second demo clip; the first community post
goes out only if that place allows it that day. Post 2 waits for R+2 and Post 3 for R+4.

The clip is the one asset to film once and reuse. It is 30 seconds, portrait, no voiceover, no
device frame, and the thesis moment is the record notice followed by "Worked from". Do not speed
up the sheet so it cannot be read. Do not show a fabricated history as the lifter's own training;
the gallery images are fixture data and must be labelled as such.

Cadence: one post a week for three weeks, each on a different day, with replies for 48 hours. The
clip goes on the owner's own accounts on R and is reused in the posts; it is not refilmed for each
place.

The metric is per post: at least five substantive replies and 10 installs through that post's
campaign link. The clip post should get more replies than the same post without it, or at least
one share from someone who is not the owner. Those are small numbers on purpose; a niche app with
no audience does not get a thousand replies from one post.

Kill condition: a post with fewer than two replies and fewer than five installs after 72 hours is
not reposted, not rewritten and not boosted. Move to the next place. If a moderator declines a
post, that is information; do not repost it elsewhere to compensate. If a post produces a
substantive criticism that is right, fix the app or the copy before the next post.

### 4. TestFlight cohort and review engine

This is the quality gate, not the growth channel. The invitation and the five questions are in
`LAUNCH-KIT.md` §4. Send the invitation only to people who asked, replied, or know the owner. Do
not mass-mail. Do not offer a reward for feedback or a review; it distorts the answers and the
product's whole claim is that it does not buy its numbers.

Recruit 20-30 testers in the first week. The target is 15 installs, eight complete answers, and
four people who choose (a) or (b) on question 5 ("I would use this as my main log next month" or
"I would use it alongside something else") as an internal product signal. At launch, do not filter
review asks by question 5 or by sentiment: if you invite App Store reviews, send the same neutral,
optional note equally to all testers who finished the seven-day cohort, matching the in-app
`ReviewPromptPolicy` (which asks neutrally after three finished workouts without sentiment
gating). Accept any honest review or a no. Five honest reviews is the target. A five-star review
from someone who did not use the app is worse than no review.

The five questions measure four things the install count cannot: whether the app gets in the way
(1 and 2), whether its numbers match the tester's own arithmetic (3), whether the machine split
matches how they think about training (4), and whether they would keep it (5). The answers go into
one table, one row per tester, one column per question. The pattern matters more than the average.

Kill condition: fewer than eight answers means recruitment is the problem, not the app. Stop
promotion and spend the week on channels 2 and 3, not on new channels. A question-3 mismatch (a
number a tester checked did not match) stops all promotion until it is understood and fixed. That
is the one failure this product cannot afford.

### 5. Earned media and creators

The list and the rules are in `docs/release/PRESS-CONTACTS.md`. Ten people, one tailored email
each, no attachments, no BCC, no list. The email uses the facts in `PRESS-ONE-PAGER.md`, not a
press release. The ask is to try the app or ask a method question, not for a review or a date.

Cadence: five first-wave emails on R, one follow-up on R+3, and the second five on R+7 only if the
first wave produces a reply, a mention or a clear signal that the story lands. If the first wave
is silent, the second wave is more inbox noise; spend the week on the community channels instead.

The metric is 10 pitches, at least one reply of any kind, at least one mention or piece, and
installs through the `press` campaign link. Expect none; the first honest press pitch from an
unknown developer usually gets no reply. A reply that says "not for me" is still a signal that the
email was read.

Kill condition: 10 pitches and one follow-up each with no reply stops the channel. Do not buy
coverage, do not offer payment, do not send a second follow-up, and do not pitch a journalist who
covers a competitor as if the conflict did not exist. If someone writes about the app, do not ask
to review the copy; offer to check technical facts.

## The 90-day operating rhythm

| Period | Focus | Actions | What to read |
| --- | --- | --- | --- |
| Days 0-7 | Launch and learn | TestFlight recruit; launch post 1 and the clip; first-wave press; three community replies; answer every comment | Installs by channel, replies, tester questions, purchase errors |
| Days 8-14 | First evidence | Day-7 tester questions; launch post 2; one press follow-up; three replies; optional neutral review note to all cohort testers | Tester answers, first reviews, installs by channel |
| Days 15-21 | Second post | Launch post 3; tester notes; three replies; read the App Store search terms | Replies per post, installs per post, question-3 matches |
| Days 22-30 | First checkpoint | Tally the month; change one listing variable; decide which two channels get the next month | 30-day total and cost per install in hours |
| Days 31-60 | Concentrate | Three replies a week; one post or one pitch a week; Friday ledger; second press wave only if the first worked | 60-day total, conversion to paid, review quality |
| Days 61-90 | Prove or stop | Same cadence; publish the honest "what testers said" write-up; day-90 review against the memo's kill criteria | 90-day total, paid unlocks, listing views, channel-level return |

The weekly ledger is one table with these columns:

| Week | Channel | Actions | Installs | Replies | Reviews | Paid unlocks | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- |

Fill it on Friday. Do not fill it from memory at the end of the month. The ledger is the only
place where the channels are compared, and it is deliberately manual because the app has no
analytics.

## Path to 1,000

These are hypotheses chosen to be falsifiable, not forecasts. The numbers are point estimates
because the channel returns are unknown; the first 30 days replace them with measurements.

| Channel | Day 30 | Day 60 | Day 90 | What has to be true |
| --- | ---: | ---: | ---: | --- |
| App Store search and listing | 60 | 150 | 300 | The long-tail terms rank; the first screenshot converts |
| Evidence-based community replies | 50 | 120 | 220 | Three replies a week; at least one post lands |
| Launch posts and demo clip | 50 | 100 | 160 | Two of the three posts get a real thread |
| TestFlight cohort and reviews | 25 | 40 | 60 | Eight complete answers; five honest reviews |
| Earned media and creators | 15 | 50 | 260 | One mention travels; the rest are quiet |
| **Cumulative** | **200** | **460** | **1,000** | |

The table assumes the channels compound: the listing accumulates, a community thread lands, and
one press mention arrives late. A flat run rate does not reach 1,000. If the first 30 days produce
200 installs, the first month is the base, not the peak: the next 60 days need 800, so at least one
channel has to travel. If they produce 100, 1,000 is not reachable with this mix; cut the two
weakest channels, double the best, and reset the 90-day target to 300-500, with the memo's 300-800
year-one band as the longer view. If they produce less than 50, the problem is the offer or the
listing, not the cadence; stop posting and read the first tester answers before changing anything.

The day-30 checkpoint is the important one. It is early enough to change the plan and late enough
to have real numbers.

## Measurement without analytics

- **Campaign links.** Use one App Store campaign link per channel: `aso`, `community`, `post1`,
  `post2`, `post3`, `testflight`, `press`. Apple's parameter names are `pt` (provider) and `ct`
  (campaign); confirm the current format in App Store Connect before generating them, because
  Apple can change it. The links go in the posts and emails, not in the app.
- **TestFlight.** Count invitations accepted and testers who return all five answers. TestFlight
  is the only place where the plan can see someone actually using the app for a week.
- **Community.** Count replies posted, human responses received, removals, and installs through
  the `community` link. A reply that gets a reply is the unit, not a view.
- **Press.** Count pitches, replies, mentions and installs through `press`. A mention without a
  link cannot be attributed; record it anyway and note that it is unattributed.
- **Reviews.** Count honest reviews and read them. Do not run a review campaign, do not ask for
  five stars, do not gate or filter review requests by positive sentiment, and do not offer
  anything for a review.
- **Paid unlocks.** App Store Connect's Sales and Trends reports units and proceeds by product, so
  the owner can count Lifetime units. It cannot show which install produced a unit without a
  server. Use the unit count for the total and label any channel attribution an estimate.

Do not add an analytics SDK, a login, a waitlist or a tracking pixel to make the numbers cleaner.
The absence of those things is the product, and the launch copy says so.

## What not to do

- **No paid advertising.** No budget, no analytics on the site, and a $19.99 optional unlock
  cannot be shown to pay for itself on this timescale (`LAUNCH-KIT.md` §5).
- **No Product Hunt or launch-site spike.** The audience there is not people who log training, and
  a spike of the wrong people is worse than none.
- **No influencer sponsorship or paid mention.** A paid mention in a niche that prizes honesty
  needs a disclosure that undercuts the point.
- **No review swaps, incentivised reviews, or asking friends for five stars.** Ruled out. One
  discovered act would cost more than every review it bought.
- **No cross-posting the same text.** One place done properly beats five done thinly.
- **No fake accounts, no vote manipulation, no moderator workarounds.** A ban is permanent and the
  product's claim is that it does not lie.
- **No new features during the 90 days.** The memo's decision is distribution, not features. Fix
  a wrong number or a crash; do not add a Watch app, sync or a coaching plan.

## Business checkpoints

The 90-day plan is about installs, but the memo's business gates still apply:

- **Day 90, listing views and unlocks.** Fewer than 10 paid unlocks with at least 1,000 listing
  views means either the wedge or the channel is wrong. Stop adding features and re-interview 10
  lifters (2026-12-02 memo).
- **Apple Gym Strength.** If Apple's Gym Strength ships publicly and the free-install-to-paid
  conversion is below 1% after 1,000 listing views, the wedge is not working. The memo says
  trial-to-paid; Hardset has no trial, so this uses free-install-to-paid. The memo calls this the
  point where the coaching pivot becomes the only remaining path; it needs outside distribution,
  which this plan does not provide.
- **The coaching gate.** The memo's gate for direction B is 1,000 paying users or 5,000 monthly
  actives. This plan targets 1,000 installs and does not meet that gate. Do not use the 1,000
  installs to justify a pivot.
- **Price.** The repository's decision of record is $19.99 launch and $29.99 standing (D17). The
  2026-12-02 memo recommends $49.99. The app displays the App Store price, so the channel
  mechanics do not change, but the paid-unlock checkpoints do. As an illustration, not a forecast:
  at 1,000 installs and 2-5% conversion, 20-50 unlocks is $400-$2,500 gross depending on the
  price. Settle the price before T0, because the In-App Purchase is created then; do not quote one
  price in the listing and another in a post.
