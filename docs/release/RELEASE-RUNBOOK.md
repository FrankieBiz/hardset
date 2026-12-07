# Hardset — release runbook (owner-only steps)

This is the ordered list of things only the owner can do. Everything that can be done
without an Apple Developer Program membership is in `site/`, `docs/release/APP-STORE-METADATA.md`
and `docs/release/screenshots/`. The steps below need the membership, the Apple account,
the signing key, the bank/tax details, and the legal declarations. Do them in order; each
step names what to write down so the next person does not derive it again.

The app code and tests are not changed by this kit. Where a step requires a code change
(the product identifier, if the account already has a different one), it says so and
stops; that change belongs on the release branch, not in this documentation PR. The Apple
Health removal is already in the tree (§3).

---

## 0. Values to fill in once, then reuse

| Value | Where it comes from | Write it here |
| --- | --- | --- |
| Apple Developer Team ID | `developer.apple.com` → Membership | **PLACEHOLDER** |
| App Store Connect Apple ID (the app's numeric ID) | App Store Connect → App Information | **PLACEHOLDER** |
| Bundle ID (app) | `Hardset.xcodeproj/project.pbxproj` | `com.francisbisignano.hardset` |
| Bundle ID (widget) | same | `com.francisbisignano.hardset.widget` |
| SKU | owner choice; this kit proposes one | `HARDSET-IOS-1` |
| App name | App Store Connect | `Hardset` |
| Subtitle | `docs/LAUNCH-PLAN.md` §1 | `The log that won't lie to you` |
| Version / build | project | `1.0` / `1` (increment build on every upload) |
| Minimum iOS | project | `26.1` |
| Devices | project | iPhone only, portrait |
| In-App Purchase type | decision D17 | Non-consumable |
| In-App Purchase product ID | `LifetimeAccess.productID` | `com.hardset.app.lifetime` |
| Launch price | decision D17 | **$19.99** |
| Standing price after launch | decision D17 | **$29.99** |
| Marketing, Support and Privacy URLs | `docs/release/APP-STORE-METADATA.md` §8 | The three URLs are in §8; that table is the source. |
| Review contact phone | owner; not stored in this repository | App Review phone: on file with the owner, entered in App Store Connect at submission |
| EU trader status | 1.0 does not distribute in the EU | EU storefronts are deselected. Open and answer the account-level Digital Services Act section in App Store Connect (Business → Agreements → Compliance) as §11 describes. Record only the declared status here; never put personal addresses or phone numbers in this repository. |

The site is published by `.github/workflows/pages.yml`; the owner-facing publish procedure
is in `site/README.md`. That file is the only place the procedure is written down.

Exact code locations, so nobody greps twice:

- The single constant the app reads: `LifetimeAccess.productID` in
  `Packages/HardsetKit/Sources/HardsetFeature/LifetimeAccess.swift` (line 37 on
  `31f7c45`), value `com.hardset.app.lifetime`.
- The bundle identifier: `PRODUCT_BUNDLE_IDENTIFIER = com.francisbisignano.hardset` in
  `Hardset.xcodeproj/project.pbxproj` (the app target; the widget and test targets have
  their own suffixes).
- Version: `MARKETING_VERSION = 1.0`, `CURRENT_PROJECT_VERSION = 1` in the same file.
- Minimum iOS: `IPHONEOS_DEPLOYMENT_TARGET = 26.1`.
- Apple Health: absent from 1.0. `Hardset/Hardset.entitlements` is an empty dictionary and
  `Hardset/Info.plist` carries no `NSHealth*` usage string; §3 has the checks.

---

## 1. Buy the Apple Developer Program membership

1. Go to `https://developer.apple.com/programs/` and enroll. The individual membership is
   **$99/year**. An organization enrollment needs a D-U-N-S number and legal-entity
   verification and takes longer.
2. Choose **Individual** or **Organization** deliberately. An individual seller name is
   the person's legal name; an organization shows the company. The site and privacy policy
   currently name **Frankie Bisignano** as the operator. If the App Store seller becomes a
   company, update the operator line in `site/privacy.html`, `site/support.html`,
   `site/index.html`, and this runbook before submitting.
3. Complete the enrollment purchase and wait for the confirmation email. Record the
   **Team ID** in §0.
4. Sign in to `https://appstoreconnect.apple.com` with the same Apple Account. Accept any
   pending agreements.

**Do not proceed until the membership is active.** A personal team cannot create a
distribution certificate, a production provisioning profile, or a real In-App Purchase.

---

## 2. Accept the paid-app agreements and complete tax and banking

An In-App Purchase cannot be tested or sold until this is done.

1. App Store Connect → **Business** (or **Agreements, Tax, and Banking**).
2. Accept the **Paid Applications Agreement**.
3. Complete **Tax** and **Banking** for the countries where the owner is tax-resident.
   Apple will not pay out until these are approved.
4. Wait for the status to show **Active** for the Paid Applications Agreement.

This is also where the account-level **Digital Services Act** (trader status) section lives, under
**Compliance** on the **Agreements** tab. 1.0 does not distribute in the EU, so the EU storefronts
are deselected; open that section and answer it as §11 describes.

---

## 3. Apple Health — removed for 1.0, and checked here

Decision D25 removed Apple Health from 1.0, and the removal has landed: commit `1112e31`
(merge of PR #32, 23 November 2026). The public site, the description and the App Privacy
answer in this kit describe a 1.0 that does not connect to Apple Health, and the build now
matches them. This step is complete; submission is not held on it.

Re-check the same evidence on the exact tree you are about to archive:

```bash
cat Hardset/Hardset.entitlements                        # <dict></dict>: no HealthKit key
rg -n 'NSHealth' Hardset/Info.plist                     # no matches
rg -n -i 'health' Hardset.xcodeproj/project.pbxproj     # no matches
rg -n 'HardsetHealth' Packages/HardsetKit/Package.swift # no matches
rg -n 'deviceHealthSamples' \
  Packages/HardsetKit/Sources/HardsetStore/Migrations.swift
```

- **The entitlement file is empty.** `Hardset/Hardset.entitlements` is a `<dict>` with no
  keys, so the build carries no `com.apple.developer.healthkit`.
- **No usage string remains.** Neither `NSHealthShareUsageDescription` nor
  `NSHealthUpdateUsageDescription` is in `Hardset/Info.plist`, so the app has nothing that
  would let it prompt for Health access.
- **No Health target exists.** `HardsetHealth` and `HealthSettingsSection` are gone:
  `Packages/HardsetKit/Sources/` holds only `HardsetAlarm`, `HardsetCore`, `HardsetFeature`,
  `HardsetStore` and `HardsetUI`, and the project file names no Health target. Settings has
  no Apple Health row.
- **`deviceHealthSamples` is retained deliberately.** `Migrations.swift` still creates the
  table, with a comment saying it stays because the schema is permanent and devices that
  ran a pre-1.0 Health build still carry rows in it. Nothing in the app reads or writes
  those rows, and the table is excluded from the sync registration. Do not drop it.

The App Privacy answer stays **Data Not Collected**: local access to Health data was never
collection, and 1.0 has no Hardset server to send anything to.

---

## 4. Register the App IDs and capabilities

1. `developer.apple.com` → **Certificates, Identifiers & Profiles** → **Identifiers**.
2. Create an App ID for `com.francisbisignano.hardset` (explicit, not wildcard).
3. Enable only the capabilities the 1.0 build uses:
   - **In-App Purchase** (enabled by default for an explicit App ID).
   - **HealthKit**: do not enable. The 1.0 build has no Health entitlement and no Health
     usage string (§3).
   - **Push Notifications**: not needed. The `Info.plist` declares
     `UIBackgroundModes` `remote-notification` for an iCloud build that does not ship in
     1.0; it is not an App ID capability and does not require an entitlement.
   - **iCloud**: **do not enable**. 1.0 is local-only (D7). No CloudKit container.
   - **Live Activities**: the widget uses ActivityKit; the app declares
     `NSSupportsLiveActivities`. If Xcode's Signing & Capabilities adds a Live Activities
     capability, keep it; it is not a server capability.
   - **AlarmKit**: no entitlement and no capability. It needs the
     `NSAlarmKitUsageDescription` string, which is already present.
4. Create the widget App ID `com.francisbisignano.hardset.widget` if the project requires
   a separate identifier, and enable only what the widget uses (no Health, no iCloud).
5. Record the App ID prefixes and any capability changes in §0.

**Check the entitlements after archiving** in §7. A missing required entitlement fails at
runtime; an extra one invites a review question.

---

## 5. Create the app record

1. App Store Connect → **My Apps** → **+** → **New App**.
2. Platform: **iOS**. Name: `Hardset`. Primary language: **English (U.S.)**. Bundle ID:
   `com.francisbisignano.hardset`. SKU: the value in §0. User access: full.
3. Record the numeric **Apple ID** in §0.
4. Do not fill the metadata yet; `docs/release/APP-STORE-METADATA.md` has every field.

---

## 6. Create the In-App Purchase — and close the product-ID trap (BLOCKING)

The app reads exactly one product identifier: `com.hardset.app.lifetime`
(`LifetimeAccess.productID`). The bundle identifier is
`com.francisbisignano.hardset`. A product identifier does **not** have to be prefixed by
the bundle ID, so this is legal, but it is the single most likely reason a purchase will
fail in review. Make the account and the code agree before the archive.

1. App Store Connect → the Hardset app → **Monetization** → **In-App Purchases**.
2. Look for **any** existing product. Write down every product identifier you find:
   **PLACEHOLDER**.
3. Choose one of these two paths and record which:
   - **Path A (recommended, no code change):** create the product with the exact ID the
     app reads, `com.hardset.app.lifetime`. This matches `LifetimeAccess.productID`
     with no edit.
   - **Path B (code change):** if a product already exists under a different identifier
     and cannot be recreated, change `LifetimeAccess.productID` to that exact string on
     the release branch, rebuild, and re-run the purchase tests. Do not create a second
     product for 1.0.
4. Create the product:
   - Type: **Non-Consumable**.
   - Reference name: `Hardset Lifetime` (internal).
   - Product ID: the exact value from §0 / Path A.
   - Price: **$19.99** for launch (D17). Set the standing **$29.99** after the launch
     period; changing a non-consumable's price does not remove the entitlement from
     people who already bought it.
   - Availability: all territories where the app is sold; 1.0 excludes every EU storefront
     (see §11).
   - Localization (English U.S.): display name `Hardset Lifetime`; description
     `Unlocks muscle history. One purchase, no subscription.`
   - Review screenshot: use `docs/release/screenshots/6.9/04-muscle-history.png`, or a capture of
     Settings → Hardset Lifetime. App Review needs to see what the purchase unlocks.
   - Tax category: the default for an app unlock; confirm with the owner's tax adviser.
   - **Cleared for sale**: yes.
5. Attach the In-App Purchase to the 1.0 version when you submit. A first IAP can be
   submitted with the app version; it does not need a separate app.
6. Verify the match before archiving:
   - Read the constant: `rg -n 'productID =' Packages/HardsetKit/Sources/HardsetFeature/LifetimeAccess.swift`
   - Read the account: App Store Connect shows the product ID exactly.
   - They must be byte-for-byte identical. Case matters.

**If they do not match, stop. Do not archive.** A mismatch shows the app's own message,
"The lifetime purchase isn't available right now. Logging, history and exports stay
free.", and the paid feature can never be bought.

---

## 7. Signing, build, and archive

1. Open `Hardset.xcodeproj` in the Xcode version the project's CI uses (26.6 at the time
   of writing). Select the **Hardset** target → **Signing & Capabilities**:
   - Team: the Team ID from §0.
   - Automatically manage signing: on, unless the owner uses manual profiles.
   - Bundle Identifier: `com.francisbisignano.hardset`.
   - Confirm the capabilities from §4. Do not add iCloud.
2. Select the **HardsetWidget** target and set the same team.
3. Set the version and build in the app target's General tab: `1.0` / `1`. Every upload
   needs a new build number.
4. Choose **Any iOS Device (arm64)** as the run destination.
5. **Product → Archive**. Do not archive a simulator build.
6. In the Organizer, select the archive → **Validate App**. Fix anything it reports
   before uploading.
7. Inspect the archive's entitlements and signing profile before upload:

   ```bash
   APP=$(find ~/Library/Developer/Xcode/Archives -name 'Hardset.app' -path '*.xcarchive/*' | tail -1)
   codesign -d --entitlements :- "$APP"
   if [ -f "$APP/embedded.mobileprovision" ]; then
     security cms -D -i "$APP/embedded.mobileprovision" | rg -n "ProvisionedDevices|ProvisionsAllDevices|get-task-allow" || true
   fi
   ```

   - The entitlements must contain only what §4 approves: **no**
     `com.apple.developer.icloud-*` and **no** `com.apple.developer.healthkit` (§3). That is
     the pass or fail of this step.
   - The signing profile is information, not a gate. A local `.xcarchive` is signed before
     distribution, so it can carry a development profile (it lists `ProvisionedDevices` and
     has `get-task-allow` true) or a distribution profile, depending on the signing settings.
     Do not stop an upload because `embedded.mobileprovision` is present in the archive:
     Organizer's **Distribute App** to App Store Connect re-signs for App Store distribution,
     and the app that TestFlight and the App Store install has no `embedded.mobileprovision`.
   - What the profile does decide is how the app behaves on a phone.
     `LifetimeAccess.detectDevelopmentBuild()` returns `true` on the simulator and on any
     install that has `embedded.mobileprovision`, which unlocks muscle history and shows the
     development note. So a local Xcode, development or ad-hoc install of this archive says
     nothing about the paywall. Validate the paywall only on the installed **TestFlight**
     build (§8, §9), which is the first install that is App Store distribution-signed.
8. Confirm the product ID inside the signed build one more time:
   `strings "$APP/Hardset" | grep 'com.hardset.app.lifetime'` should print the ID. (The
   Swift string is in the binary; this is a smoke check, not a substitute for §6.)

---

## 8. Upload and TestFlight

1. Organizer → **Distribute App** → **App Store Connect** → **Upload**. Use Xcode's
   upload, not a script with an app-specific password in shell history.
2. Answer the export-compliance question. The app uses no encryption beyond Apple's
   standard OS and StoreKit transport; use the standard exemption (see
   `APP-STORE-METADATA.md` §7).
3. Wait for processing in App Store Connect → **TestFlight**. Processing can take from
   minutes to an hour.
4. Add the owner as an internal tester, install the TestFlight build on a physical
   iPhone, and run §9. This is where the paywall is checked. TestFlight installs are App Store
   distribution-signed and have no `embedded.mobileprovision`, so
   `LifetimeAccess.detectDevelopmentBuild()` returns `false`, muscle history starts locked, and
   the development note must not appear. If the note appears, the phone is running a local
   development or ad-hoc build; install from TestFlight and repeat. If it appears on the
   TestFlight install itself, stop and treat it as a finding.
5. If the build is missing an entitlement or crashes at launch, fix it and upload a new
   build; do not reuse the build number.

---

## 9. Purchase test matrix (physical iPhone, TestFlight build)

Use a **sandbox Apple Account** for purchases. On the test iPhone: Settings → App Store →
Sandbox Account (or sign out of the media account and let the purchase prompt offer the
sandbox environment). Do not use the owner's real Apple Account for test purchases.

For every row, record the date, the build number, the result, and a screenshot if it
failed.

| # | Test | Steps | Expected result |
| --- | --- | --- | --- |
| 1 | Fresh purchase | Settings → Hardset Lifetime → Unlock Lifetime · price → confirm with Face ID/password | "Lifetime access is active." Muscle history opens; Settings shows "Lifetime access active" and hides Unlock and Restore purchases. Relaunch: still unlocked. The transaction is finished, so it is not re-offered. |
| 2 | Cancel the payment sheet | Tap Unlock, then cancel at Apple's sheet | No purchase, no error message, muscle history stays locked, the offer is still available. |
| 3 | Pending / Ask to Buy | Use an account with Ask to Buy, or a purchase that Apple marks pending | "Purchase is pending approval." No unlock yet. After approval, the transaction listener unlocks muscle history without a reinstall; if it does not, relaunch and confirm. |
| 4 | Restore after reinstall | Delete the app, reinstall from TestFlight with the buying sandbox Apple Account, and open Settings → Hardset Lifetime (and Muscle history) | Launch reads `Transaction.currentEntitlements` and normally auto-restores: muscle history is unlocked, Settings shows "Lifetime access active", and `Restore purchases` is hidden while verified. If it starts locked (for example before StoreKit's local cache syncs), tap `Restore purchases` to run `AppStore.sync()`: "Lifetime access restored." appears, muscle history unlocks, and no charge occurs. |
| 5 | Restore with no purchase | Use a sandbox account that never bought it → Settings → Hardset Lifetime → Restore purchases | "No lifetime purchase was found for this Apple Account." Muscle history stays locked. No crash. |
| 6 | Refund / revocation | Request a refund through Apple for the sandbox purchase; wait for Apple to revoke it, then relaunch the app | `Transaction.currentEntitlements` no longer contains a valid transaction; muscle history locks again. No crash. If the change has not propagated, relaunch and recheck; record how long it took. |
| 7 | Offline launch with a cached entitlement | After a successful purchase, enable Airplane Mode, force-quit, relaunch | The entitlement is read from the device; muscle history stays unlocked, Settings shows "Lifetime access active", and no storefront load error is shown. |
| 8 | Storefront fetch failed vs. product unavailable | On a fresh/unpurchased install: (a) block the network so the storefront read fails (`Product.products(for:)` throws; StoreKit may answer from a cache, and if the product still loads, the failure path was not exercised); (b) test a build whose product ID does not exist in the account (storefront responds empty). | (a) Offline/failed fetch shows `"Could not load the lifetime purchase. Check your connection and try again."` (b) Missing/unavailable product shows `"The lifetime purchase isn't available right now. Logging, history and exports stay free."` In both cases: no crash, `Restore purchases` and `Try again` stay offered, and free logging, history, import, and export work. |
| 9 | Free path | On a fresh account with no purchase, log a set, finish, read History, export JSON/CSV, import the JSON | All free features work. Muscle history is the only gated feature. |
| 10 | Development-build sanity | Install a development build with an embedded provisioning profile | Muscle history is included and the app says "Development build: muscle history is included. Nothing was purchased." This is expected and must not be used to judge the App Store paywall. |

Notes:

- The restore path is deliberately available even when the product fails to load.
  `LifetimeAccess.restore()` calls `AppStore.sync()` and checks current entitlements, so a
  product outage does not strand a buyer.
- A purchase made on another device with the same Apple Account arrives through
  `Transaction.updates`; test it if a second device is available.
- If a test fails, capture the app's own message and the Xcode/Console log. The messages
  are defined in `LifetimeAccess.swift`; quote the exact string in the bug report.

---

## 10. Submit the version

1. App Store Connect → the app → the 1.0 version.
2. Paste the metadata from `docs/release/APP-STORE-METADATA.md`: name, subtitle,
   promotional text, description, keywords, categories, age rating, App Privacy, URLs and
   review notes. Enter the App Review phone from the owner's file directly in App Store
   Connect; do not write the number in this repository.
3. Upload the screenshots from `docs/release/screenshots/6.9/` (required) and
   `6.5/` (if App Store Connect asks for the older size). Do not upscale a smaller image
   and call it native; regenerate with `Tools/render_store_screenshots.sh` instead.
4. Attach the TestFlight build that passed §9.
5. Attach the In-App Purchase from §6. Confirm it shows **Ready to Submit** and is
   included with this version.
6. Set the price: free app, $19.99 IAP. Set availability: deselect every EU storefront so
   1.0 does not distribute in the EU. Open and answer the account-level Digital Services
   Act section (§11). Limit any other territory now, not after approval.
7. Answer **Export compliance** and **Content rights**.
8. **Add for Review** → **Submit to App Review**.
9. Record the submission ID and date in §0.

After approval:

- Release manually if the owner wants a chosen launch moment; otherwise automatic.
- The launch price is $19.99. Change the IAP price to $29.99 after the launch period
  (D17). Existing buyers keep the entitlement.
- Watch the first reviews and the purchase failure messages. A product-ID mismatch shows
  up as "The lifetime purchase isn't available right now"; a missing entitlement shows up
  as an immediate lock after purchase.

---

## 11. EU trader status (Digital Services Act)

**Decision for 1.0: do not distribute in the EU.** In App Store Connect → **Pricing and
Availability**, deselect every EU country and region before submission. The app is not
offered in EU storefronts in 1.0, so no EU App Store product page is published.

**What Apple's guidance says, and where it is unclear.** As read on 2026-12-07, Apple's page
"Manage European Union Digital Services Act trader requirements" says two things that it does not
reconcile:

- Its introduction says that even a developer who does not distribute apps in the EU still needs
  to declare a trader status.
- Its self-assessment section says that a developer who does not distribute on the App Store in
  the EU (its examples include distributing only outside the EU, or only through TestFlight) is
  not acting as a trader on the App Store.

Apple also says it cannot decide for the owner: the owner assesses whether they are a trader for
EU law purposes. Nothing on that page says that selling an In-App Purchase makes someone a trader
by itself. So this runbook does not assume either answer. Open the section below before
submission, answer what App Store Connect asks, and treat a prompt you cannot answer as a reason
to ask Apple or an adviser, not as a reason to guess. Re-read Apple's page on the day, because it
may have changed.

1. Account level: App Store Connect → **Business** → **Agreements** tab → **Compliance** →
   **Digital Services Act** → **Complete Compliance Requirements**. Only the Account Holder or
   an Admin can do this. Apple also keeps a per-app setting under the app's **App Compliance**
   page, and says an unconfirmed status is asked for again at the next app submission.
2. Answer from the owner's actual circumstances. The DSA's test is whether the person acts for
   purposes relating to their trade, business, craft or profession. Do not select
   **non-trader** only to avoid giving contact details if the honest answer is trader.
3. What each answer means once an app is offered in the EU:
   - **Trader:** Apple collects and verifies a postal address (an individual may give an
     address or P.O. Box), a phone number and an email address, asks for supporting documents,
     and publishes the contact details on the product page in the EU storefronts. An
     individual should decide before declaring whether a business address or a P.O. Box is
     preferable to a home address.
   - **Non-trader:** EU consumers are told that consumer rights under consumer protection law
     do not apply to contracts with the developer.
4. With every EU storefront deselected, 1.0 publishes no EU product page, so nothing is
   displayed in the EU. If a later version adds EU storefronts, confirm the declaration is
   complete and verified before that version is submitted.
5. Record only the declared status and the date in §0. Keep the confirmation email and any
   personal address or phone number in the owner's private records. **Never** write them in
   this repository, which is public.

This is not legal advice. If the owner is unsure how the DSA applies to them, ask a qualified
adviser before declaring.

---

## 12. After submission: what can still go wrong

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| "The lifetime purchase isn't available right now." | The storefront answered but had no such product: product ID mismatch, product not cleared for sale, or the Paid Applications Agreement is not active. | Close §6; check the product's status and the agreement. |
| "Could not load the lifetime purchase. Check your connection and try again." | The storefront read itself failed, for example offline or a StoreKit outage. This is a different message from the one above and is not a product-setup fault. | Check the connection and tap `Try again`. `Restore purchases` stays available meanwhile. |
| Purchase succeeds but muscle history stays locked. | `Transaction.currentEntitlements` has not refreshed yet, the transaction is `.unverified` or `.pending`, or a different sandbox Apple Account is active. | Check the status message in Settings → Hardset Lifetime; background and foreground the app (`returnedToForeground()`) or relaunch; tap `Restore purchases` if visible. |
| Muscle history opens without buying and shows the development note. | The installed app is a local development or ad-hoc build carrying `embedded.mobileprovision`, so `LifetimeAccess.detectDevelopmentBuild()` returned `true`. | Delete it and install from **TestFlight** (§8): that build is App Store distribution-signed and has no `embedded.mobileprovision`. If the TestFlight install shows the note, stop and treat it as a finding. |
| Restore finds nothing. | Wrong Apple Account, or the product was never bought on that account. | Use the buying account; Apple's purchase history is authoritative. |
| App Review cannot find the paid feature. | Review notes do not say where the map is, or the IAP is not attached to the version. | Update the notes; attach the IAP. |
| App Review asks about Health access. | The archived build is not the 1.0 tree. | Check §3's evidence on the tree you archived; 1.0 has no HealthKit and no Health prompt to explain. |
| Privacy label rejected. | The App Privacy answer and the manifest disagree. | Check `APP-STORE-METADATA.md` §9; the manifest is the machine-readable source. |
| Screenshots rejected. | Wrong pixel size. | Re-run `Tools/render_store_screenshots.sh`; it verifies 1320x2868 and 1242x2688. |

---

## 13. The short version

1. Buy the membership; accept the paid-app agreement; complete tax and banking.
2. Confirm Apple Health is absent from the 1.0 build (§3).
3. Register the App ID, no iCloud.
4. Create the app record.
5. Create the non-consumable `com.hardset.app.lifetime`; make the code and account agree.
6. Archive an App Store build, validate it, upload it, test it on a physical iPhone.
7. Run all ten purchase tests.
8. Paste the metadata, upload the native screenshots, attach the IAP, submit.
9. Deselect every EU storefront so 1.0 does not distribute in the EU; open and answer the
   account-level Digital Services Act section (§11), keeping personal contact details
   outside this repository.
10. Release the Lifetime at $19.99; move it to $29.99 after the launch period.
