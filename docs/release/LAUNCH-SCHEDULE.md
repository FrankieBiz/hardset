# Hardset launch schedule

This is the working calendar from the day the Apple Developer Program membership is active to
the first week after release. It is written relative to T0 so it does not go stale. T0 is the
only date to fill.

**T0 = ______________________________** (the day the membership purchase is confirmed and the
account can sign in; for an individual enrollment that is normally the purchase day, and a pending
enrollment is not T0)

The schedule is deliberately tight: five working days from an active account to submission. It
assumes the existing release documents (`RELEASE-RUNBOOK.md`, `APP-STORE-METADATA.md`,
`LAUNCH-KIT.md`) are prepared, as they are at `b87ec51`. If a gate is not met, move the later
gates; do not submit with an open blocker.

## Rules

- Every T+n is a working day, Monday to Friday. Weekends are skipped. If T0 is a Friday, T0+1 is
  Monday. T0+5 is always the same weekday as T0.
- A public holiday is the owner's call. If one falls on the path, shift the later gates by one
  working day; do not compress the purchase tests to make the date.
- Apple's review clock is not a working-day clock and is not controlled by this schedule. The
  review window below is a planning window, not a promise.
- The sources of truth are `docs/release/RELEASE-RUNBOOK.md` for the Apple steps,
  `docs/release/APP-STORE-METADATA.md` for paste text, `docs/release/LAUNCH-KIT.md` for post copy,
  and `docs/release/PRESS-CONTACTS.md` for outreach. This file only orders them.
- Do not announce a release date, send press pitches, or post publicly before the listing is live.

## Calendar at a glance

| Gate | When | Output |
| --- | --- | --- |
| Account, app record, In-App Purchase | T0 | Membership active; paid agreements active; app record; `com.hardset.app.lifetime` created and matched to the code |
| Archive and TestFlight | T0+1 | App Store-signed build processed, installed on the physical iPhone, paywall locked |
| Purchase tests and device checklist, first pass | T0+2 | Tests 1-5 and 9 recorded; refund for test 6 started; device checklist first pass |
| Purchase tests and device checklist, second pass | T0+3 | Tests 6-8 and 10 recorded; device checklist blockers fixed and rechecked |
| Fixes, metadata, final preflight | T0+4 | Every test passing; version page complete; IAP attached; App Review phone entered; EU deselected; code frozen |
| Submit | T0+5 | Submission ID recorded; status Waiting for Review |
| Review window | T0+6 to T0+10 | Approved, rejected, or still waiting; no launch date announced |
| Release and launch posts | R | Version live; day-one posts live; first-wave press emails sent |
| Week-1 follow-up | R+1 to R+7 | Replies, one press follow-up, channel tally, keep/kill decisions |

## T0: account, app record, In-App Purchase

**Done when:** the membership is active, the Paid Applications Agreement is Active, the app
record exists, and the Lifetime product exists under the exact identifier the app reads.

1. Buy the Apple Developer Program membership. Choose Individual or Organization deliberately:
   the seller name on the App Store is the person's legal name for an individual, and the
   operator line in the site and privacy policy currently names Frankie Bisignano. Record the
   Team ID in `RELEASE-RUNBOOK.md` §0 (`RELEASE-RUNBOOK.md` §1).
2. Accept the Paid Applications Agreement and complete tax and banking. Wait until the agreement
   shows **Active**. An In-App Purchase cannot be tested or sold before this (`RELEASE-RUNBOOK.md`
   §2).
3. Register the App ID `com.francisbisignano.hardset` and the widget ID
   `com.francisbisignano.hardset.widget`. Enable In-App Purchase and the widget's existing
   capabilities. Do not enable HealthKit or iCloud (`RELEASE-RUNBOOK.md` §4).
4. Create the app record in App Store Connect. Platform iOS, name `Hardset`, primary language
   English (U.S.), the bundle ID above, SKU `HARDSET-IOS-1`. Record the
   numeric Apple ID in §0 (`RELEASE-RUNBOOK.md` §5).
5. Create the non-consumable In-App Purchase with product ID `com.hardset.app.lifetime`. Use Path
   A in `RELEASE-RUNBOOK.md` §6: create the product with the exact ID the app reads, so no code
   change is needed. If any existing product uses a different ID and cannot be recreated, stop and
   use Path B; do not create a second product for 1.0.
6. Set the launch price to the decision of record, **$19.99** (D17), and the standing **$29.99**
   after the launch period. The app displays the store price, so a different launch price is a
   one-field change in App Store Connect plus the metadata strings that quote it; if the owner
   changes it, make both changes before the archive so the listing and the posts agree.
7. Verify the match before leaving T0:

   ```bash
   rg -n 'productID =' Packages/HardsetKit/Sources/HardsetFeature/LifetimeAccess.swift
   ```

   The value must be byte-for-byte `com.hardset.app.lifetime` in the account. Case matters. If it
   does not match, stop. Do not archive (`RELEASE-RUNBOOK.md` §6).

## T0+1: archive and TestFlight

**Done when:** an App Store-signed build is processed in TestFlight, installed on the physical
iPhone, and shows muscle history locked with no development note.

1. Set the team, bundle ID and version in Xcode. The version is `1.0`; the build is `1` for the
   first upload (`RELEASE-RUNBOOK.md` §7).
2. Archive for **Any iOS Device (arm64)**, run Organizer **Validate App**, and inspect the
   archive's entitlements (`RELEASE-RUNBOOK.md` §7): confirm **no** `com.apple.developer.icloud-*`
   and **no** `com.apple.developer.healthkit`. A local `.xcarchive` can carry a development or a
   distribution profile before App Store distribution re-signing; that is not a failure and does
   not stop the upload. The product ID must be present in the binary (`RELEASE-RUNBOOK.md` §7).
3. Upload to App Store Connect, wait for processing, add the owner as an internal tester, and
   install the TestFlight build on the physical iPhone (`RELEASE-RUNBOOK.md` §8).
4. Open the TestFlight install. This is the paywall check, and the archive is not: TestFlight and
   App Store installs are App Store distribution-signed and have no `embedded.mobileprovision`, so
   `LifetimeAccess.detectDevelopmentBuild()` returns `false`. Muscle history must start locked, and
   the development note must not appear. If it says "Development build: muscle history is included.
   Nothing was purchased.", the install on the phone is a local development or ad-hoc build and not
   the TestFlight one; delete it, install from TestFlight and repeat. If the TestFlight install
   itself shows the note, stop: that is a real finding.
5. Record the build number, upload time and processing time in §0.

## T0+2: purchase tests 1-5 and 9, device checklist first pass

**Done when:** each test has a recorded result, every failure has a screenshot or log, and the
device checklist has a first pass with no crash, data-loss or accessibility blocker.

Use a sandbox Apple Account, not the owner's real Apple Account (`RELEASE-RUNBOOK.md` §9).

- Run tests 1-5 and 9 from the ten-test matrix:
  1. Fresh purchase.
  2. Cancel the payment sheet.
  3. Pending / Ask to Buy.
  4. Restore after reinstall.
  5. Restore with no purchase.
  9. Free path.
- After test 1 succeeds, request the sandbox refund that test 6 needs. Refund processing runs on
  Apple's clock; starting it today gives it two more working days to propagate.
- Start the device checklist in `docs/OWNER-DEVICE-CHECKLIST.md`: first launch, then the daily app
  in gym lighting. Record pass or fail against each line. Do not replace a physical-device check
  with a simulator render.

## T0+3: purchase tests 6-8 and 10, device checklist second pass

**Done when:** tests 6-8 and 10 have recorded results, and every device-checklist blocker found on
T0+2 is fixed and rechecked.

- Test 6, refund / revocation: recheck the entitlement. When Apple revokes the transaction, muscle
  history must lock again without a crash. If the change has not propagated, record the time and
  recheck on T0+4; record how long it took.
- Test 7, offline launch with a cached entitlement: after a successful purchase, enable Airplane
  Mode, force-quit and relaunch. The paid feature must stay unlocked.
- Test 8, storefront fetch failed vs. product unavailable: on a fresh/unpurchased install, (a) block
  the network so the storefront read fails (StoreKit may answer from a cache; if the product still
  loads, this path was not exercised) and confirm the app says "Could not load the lifetime
  purchase. Check your connection and try again." (with `Restore purchases` and `Try again`
  offered), and (b) use a test build whose product ID does not exist in the account and confirm it
  says "The lifetime purchase isn't available right now. Logging, history and exports stay free."
  Do not ship the wrong-ID build.
- Test 10, development-build sanity: install a development build and confirm it includes muscle
  history and says "Development build: muscle history is included. Nothing was purchased." This
  build must not be used to judge the App Store paywall.
- Finish the device checklist. Fix what fails, then recheck the exact line on the phone. A
  reproducible crash, a lost write, or a paywall that unlocks without a purchase blocks T0+4.

## T0+4: fixes, metadata, final preflight

**Done when:** all ten purchase tests pass, the device checklist has no open blocker, the version
page is complete, the IAP is attached, the App Review phone is entered in App Store Connect, the
EU storefronts are deselected, and the code is frozen.
A pending refund/revocation test is not a pass; if Apple has not propagated it by this gate, shift
submission by one working day and recheck rather than submitting with an unverified revocation
path.

1. Fix anything that failed. If the binary changes, upload a new build number and re-run the
   affected purchase tests. Do not reuse a build number.
2. Paste the metadata from `docs/release/APP-STORE-METADATA.md`: name, subtitle, promotional text,
   description, keywords, categories, age rating, App Privacy, URLs, review notes and contact.
3. Upload the screenshots from `docs/release/screenshots/6.9/` and, if App Store Connect asks for
   the older size, `6.5/`. Do not upscale a smaller image; regenerate it with
   `Tools/render_store_screenshots.sh` (`RELEASE-RUNBOOK.md` §10).
4. Attach the In-App Purchase to the 1.0 version and confirm it shows **Ready to Submit**. Set the
   app price to free, confirm the IAP price, set availability, and answer export compliance and
   content rights.
5. Enter the **App Review phone** in App Store Connect from the owner's file. Do not write the
   number in this repository; it is public. In **Pricing and Availability**, deselect every EU
   storefront so 1.0 does not distribute in the EU. Open and answer the account-level Digital
   Services Act section in App Store Connect, without storing personal trader contact details in
   this repository (`RELEASE-RUNBOOK.md` §11).
6. Run the preflight list below.
7. Freeze the code. After this gate, only a review rejection justifies a change.

### Preflight list

- [ ] The T0 line above is filled, and every later gate has been moved if T0 moved.
- [ ] CI is green on the release commit, including the macOS/Xcode build and screenshot job.
      `make check` has passed on the Linux tree being archived; Linux cannot build or sign the iOS
      app, so the macOS result is the one that counts for the archive.
- [ ] `git diff --check` is clean.
- [ ] `LifetimeAccess.productID` and the App Store Connect product ID are identical.
- [ ] The archive has no iCloud entitlement and no HealthKit entitlement, and the installed
      TestFlight build starts with muscle history locked and no development note.
- [ ] The marketing, support and privacy URLs load: `https://frankiebiz.github.io/hardset/`,
      `https://frankiebiz.github.io/hardset/support.html`,
      `https://frankiebiz.github.io/hardset/privacy.html`.
- [ ] The screenshots are the native sizes App Store Connect asks for, not upscaled.
- [ ] App Privacy is **Data Not Collected** and matches `Hardset/PrivacyInfo.xcprivacy`.
- [ ] The review notes say where Hardset Lifetime is and how to test it.
- [ ] The price in the listing, the IAP and any launch post agree.
- [ ] The App Review phone is entered in App Store Connect and the number is not in the
      repository. Every EU storefront is deselected (1.0 does not distribute in the EU), the
      account-level Digital Services Act section in App Store Connect is answered as
      `RELEASE-RUNBOOK.md` §11 describes, and no personal trader contact details are stored in
      the repository.

## T0+5: submit

**Done when:** the submission ID and date are recorded and the version shows **Waiting for
Review**.

1. Add for Review, then Submit to App Review.
2. Record the submission ID and date in `RELEASE-RUNBOOK.md` §0.
3. Do not upload a different binary while this one is in review. If a metadata field is wrong, fix
   it in App Store Connect if the state allows it; otherwise withdraw and resubmit.

## T0+6 to T0+10: review window

This is a five-working-day planning window. Many reviews are faster and some are slower; the
window is not a promise and not a reason to change the app.

- Check the status once each working morning, not hourly.
- If the status is still **Waiting for Review** after T0+10, keep waiting. Do not email Apple
  without a real blocker such as a stuck binary or a payment problem.
- **Metadata rejected:** fix the field, answer in the Resolution Center if needed, and resubmit. No
  new build unless Apple asks for one.
- **Binary rejected:** fix the cause, rebuild with a new build number, re-run every purchase test
  the change could affect, and resubmit. Do not argue with the reviewer about behaviour that the
  build actually has; quote the app's own message or show the screen.
- **Approved:** go to R. Do not move R earlier than the approval, and do not announce it earlier.
- **Still waiting:** the launch posts, press emails and community drafts stay unsent. A launch
  without a live listing is worse than a late launch (`LAUNCH-KIT.md` gate 1).

## R: release and launch posts

R is the day the release button is pressed, normally the approval day. If approval arrives after
the owner's working day, R is the next working morning; the launch posts follow within an hour of
release. Do not post before the listing is live.

**Done when:** the product page is live in the storefront the owner checked, the purchase sheet
loads, and the day-one posts are live.

1. Release the version. Use manual release if the owner wants a chosen moment; otherwise automatic
   release is the same day (`RELEASE-RUNBOOK.md` §10).
2. Open the App Store product page on a phone signed out of the sandbox. Check the name, subtitle,
   screenshots, price, Lifetime display, privacy link and support link. If the page is wrong, stop
   and fix it before posting.
3. Publish the day-one launch posts: the owner-account announcement with the 30-second demo clip,
   and the first community post only if that place's current rules allow it. Use the drafts in
   `LAUNCH-KIT.md` §2 and the script in §3; do not rewrite them from memory. The other two
   community drafts wait for R+2 and R+4.
4. Send the first-wave press emails from `docs/release/PRESS-CONTACTS.md`, one tailored email per
   person, with the live link. No attachments, no BCC, no list.
5. Reply to every comment for 48 hours, including the hostile ones. Concede points that are right.

## Week 1 after release

R+1 to R+7 are owner working days; weekends are skipped for the follow-up actions. Apple's review
clock and the store are not paused for the weekend.

| Day | Action | Done when |
| --- | --- | --- |
| R+1 | Answer every comment. Send the five day-7 questions to testers whose week has ended. If inviting App Store reviews, send the same neutral, optional note equally to all testers who finished the week (never filtered by their answers, matching `ReviewPromptPolicy`); accept any honest review or a no. Check for purchase failures. | All comments answered; questions sent; no unresolved purchase failure |
| R+2 | Post 2 in a general fitness self-promotion thread if the current rules allow it. One post, one place. | Post live; replies monitored |
| R+3 | Send one press follow-up to non-responders. No more than one. | Follow-up sent; no mass mail |
| R+4 | Post 3 in a forum or Discord about training logs if the rules allow it. Publish the honest tester notes if they are ready. | Post live; notes published or scheduled |
| R+5 | Tally the week: installs by campaign link, replies, reviews, paid unlocks, purchase errors. | Ledger filled in `FIRST-1000.md` |
| R+7 | Week-1 review: keep, change or kill each channel using `FIRST-1000.md`. | Decision recorded |

Week 1 is also the first honest test of the product claim: if a tester found a number that did not
match their own arithmetic, stop promotion and fix it before the next post
(`LAUNCH-KIT.md` §5).

## Slip rules

Move the later gates, not just the failed one, when any of these is true:

- The membership is not active or the Paid Applications Agreement is not Active on T0.
- The product ID in the account does not match `LifetimeAccess.productID`.
- The archive carries an iCloud entitlement or a HealthKit entitlement, or the installed
  TestFlight build shows the development note.
- Any of the ten purchase tests fails, including a refund that does not revoke the entitlement.
- The device checklist has an open crash, lost write, or paywall that unlocks without a purchase.
- The metadata, screenshots, review notes or App Review phone is not ready, an EU storefront
  is still selected, or the account-level Digital Services Act section in App Store Connect is
  unanswered.
- App Review rejects the build. R moves to the approval day; it is never invented.

If T0 is a Friday, the working-day path looks like this:

| Gate | Day |
| --- | --- |
| T0 | Friday |
| T0+1 | Monday |
| T0+2 | Tuesday |
| T0+3 | Wednesday |
| T0+4 | Thursday |
| T0+5 | Friday |

The same pattern holds for any T0 weekday: T0+5 is the same weekday one week later, and the
weekend is never counted as a working gate.
