import XCTest

/// Drives the real app on the simulator, screen by screen.
///
/// The package's snapshot suite renders views without an app host, so it cannot draw what the
/// system composites: Liquid Glass in the tab bar and the workout accessory, sheet toolbars, the
/// keyboard. This suite launches the actual app and walks the journey a lifter takes -- add a gym,
/// start a workout, add a movement, type a set on the keypad, log it, finish -- saving a screenshot
/// of each screen and running Apple's accessibility audit on it.
///
/// Audit issues are recorded rather than failing the run, so one finding cannot hide the screens
/// after it; the report is written next to the screenshots. With `HARDSET_UI_SHOT_DIR` set (CI
/// passes it through `TEST_RUNNER_`), screenshots and the report land in that directory.
///
/// Every journey launches the app with an empty store (`HARDSET_STORE=reset`) and checks that it
/// got one, so none depends on what another left behind and they pass in any order. A journey that
/// needs data makes it through the real screens first.
final class AppScreensUITests: XCTestCase {
  private var auditReport: [String] = []
  /// What a coverage journey could not drive and why, written beside the screenshots so a state that
  /// is missing from the captures is explained there and not by its absence.
  private var coverageNotes: [String] = []
  /// Set when a certainty popover would not close and the app was relaunched to get past it, so the
  /// segment that opened it can put its own screen back before going on.
  private var relaunchedAfterPopover = false
  /// The certainty disclosure's Done button (`CertaintyDetail.doneIdentifier`); a UI test target cannot
  /// import the kit's internals, so the identifier is written here too.
  private static let certaintyDoneIdentifier = "certainty-detail-done"

  /// AX3 uses the actual bound row inside a full-screen logger. Exercise the native presentation,
  /// hit targets, correction, quick steps and Log set rather than relying on a component render.
  @MainActor
  func testAccessibilityLoggerDark() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    launch(app)
    guard waitForStartScreen(app) else { return }
    app.buttons["Start workout"].tap()
    guard addMovement(app, named: "Barbell Bench Press"),
      typeAndLogPendingSet(app, weight: ["1", "0", "0"], reps: ["8"], loggedCount: 1)
    else { return }

    app.terminate()
    launch(app, keepsStore: true, contentSize: "UICTContentSizeCategoryAccessibilityXL")
    // A first-ever movement has one set; unsaved extra rows are deliberately not persisted.
    // Create the next set after recovery, before testing whether correction preserves it.
    guard tapScrolling(app.buttons["Add set"], app, "Add the second set", maxSwipes: 5) else { return }
    let pending = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Set 2,' AND NOT (label CONTAINS ', logged')")
    ).firstMatch
    XCTAssertTrue(pending.waitForExistence(timeout: 5), "The second set must exist before correction.")
    let saved = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Set 1,' AND label CONTAINS ', logged'")
    ).firstMatch
    XCTAssertTrue(saved.waitForExistence(timeout: 30))
    guard scrollUntilHittable(saved, in: app, maxSwipes: 5) else {
      XCTFail("The saved row must be reachable before correction.")
      return
    }
    let originalFrame = saved.frame
    let viewport = app.scrollViews.firstMatch.frame.intersection(app.frame)
    let savedSeal = saved.buttons["Logged"]
    XCTAssertTrue(savedSeal.exists, "The saved row must contain its real logged control.")
    let sealFrame = savedSeal.frame
    XCTAssertTrue(viewport.contains(sealFrame), "The logged control must be visible before the press.")
    recordFrameReadings(
      ["saved row: \(originalFrame)", "session viewport: \(viewport)",
       "logged control used for the context menu: \(sealFrame)"], for: "AX3 correction entry")
    capture(app, "179-session-before-correction-ax3")
    // After adding Set 2 the saved row can be partly above the screen: isHittable means some
    // of it is visible, not that a fixed fraction of its whole frame is. The scroll view's AX
    // frame also includes the status bar. Press the real logged control's measured center,
    // where the parent row offers its context menu, without moving the session or retrying.
    savedSeal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2)
    let edit = app.buttons["Edit set"]
    XCTAssertTrue(edit.waitForExistence(timeout: 5), "The real saved row must offer its correction action.")
    edit.tap()

    let logger = app.scrollViews["accessibility-set-logger"]
    XCTAssertTrue(logger.waitForExistence(timeout: 5), "AX3 must use the full-screen logger.")
    let loggerRows = logger.descendants(matching: .any).matching(identifier: "logger-set-row")
    let loggerRow = loggerRows.firstMatch
    XCTAssertTrue(loggerRow.waitForExistence(timeout: 5))
    XCTAssertEqual(loggerRows.count, 1, "There must be exactly one real row in the logger.")
    XCTAssertTrue(app.frame.contains(loggerRow.frame), "The whole row must open on screen.")
    XCTAssertTrue(logger.frame.contains(loggerRow.frame), "The row must be inside the pad presentation.")
    XCTAssertTrue(loggerRow.isHittable, "The actual row must be tappable inside the logger.")
    XCTAssertTrue(logger.frame.height >= app.frame.height * 0.85, "AX3 must cover the screen.")
    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Correcting'")).firstMatch.exists)
    capture(app, "180-fullscreen-logger-correction-ax3")

    func tapKey(_ label: String) {
      // The real row and the keypad both offer Log set. Match the footer explicitly so the
      // row's off-screen check cannot make a reachable footer look unhittable.
      let button = logger.buttons[label == "Log set" ? "numeric-pad-log-set" : label]
      if label == "Log set" {
        XCTAssertEqual(logger.buttons.matching(identifier: "numeric-pad-log-set").count, 1)
        XCTAssertTrue(button.isEnabled, "A complete draft must enable the pad's Log set action.")
      }
      for _ in 0..<6 {
        if button.exists && button.isHittable { break }
        logger.swipeUp()
      }
      XCTAssertTrue(button.exists && button.isHittable, "The logger must make '\(label)' reachable.")
      if label == "Log set" {
        XCTAssertTrue(app.frame.contains(button.frame), "The whole footer control must be on screen.")
        recordFrameReadings(["Log set footer: \(button.frame)"], for: "AX3 log commit")
        capture(app, "182-fullscreen-logger-log-set-ax3")
      }
      button.tap()
      XCTAssertFalse(app.keyboards.firstMatch.exists, "The logger must never open a system keyboard.")
      if label == "Next field" {
        let repsDisplay = logger.descendants(matching: .any).matching(
          NSPredicate(format: "identifier == 'numeric-pad-display' AND label BEGINSWITH 'Reps,'")
        ).firstMatch
        XCTAssertTrue(repsDisplay.waitForExistence(timeout: 3), "Next must retarget the actual pad to reps.")
      }
    }

    for key in ["1", "0", "5"] { tapKey(key) }
    tapKey("Next field")
    tapKey("9")
    XCTAssertFalse(logger.buttons["Log set"].exists, "Correction must not offer to log a second set.")
    XCTAssertFalse(logger.buttons["numeric-pad-log-set"].exists)
    tapKey("Done")
    XCTAssertTrue(waitUntilGone(logger))
    XCTAssertTrue(saved.label.contains("105 ") && saved.label.contains(", 9 reps"))
    XCTAssertEqual(saved.frame.minY, originalFrame.minY, accuracy: 1, "Done must preserve session scroll position.")

    guard scrollUntilHittable(pending, in: app, maxSwipes: 5) else {
      XCTFail("The next real set must remain reachable after correction.")
      return
    }
    let pendingFrame = pending.frame
    let weightPoint = CGPoint(
      x: pendingFrame.minX + pendingFrame.width * 0.25,
      y: pendingFrame.minY + pendingFrame.height * 0.45)
    XCTAssertTrue(
      app.scrollViews.firstMatch.frame.intersection(app.frame).contains(weightPoint),
      "The pending row's weight must be in the visible session before it is tapped.")
    recordFrameReadings(
      ["pending row: \(pendingFrame)", "weight tap: \(weightPoint)"], for: "AX3 logging entry")
    pending.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45)).tap()
    XCTAssertTrue(logger.waitForExistence(timeout: 5))
    XCTAssertTrue(logger.descendants(matching: .any).matching(
      NSPredicate(format: "identifier == 'numeric-pad-display' AND label BEGINSWITH 'Weight,'")
    ).firstMatch.waitForExistence(timeout: 3), "The real weight field must open the pad on weight.")
    XCTAssertTrue(loggerRow.waitForExistence(timeout: 5))
    XCTAssertTrue(app.frame.contains(loggerRow.frame))
    XCTAssertTrue(logger.frame.contains(loggerRow.frame))
    XCTAssertTrue(loggerRow.isHittable)
    capture(app, "181-fullscreen-logger-ax3")
    for key in ["1", "0", "0"] { tapKey(key) }
    let quickStep = logger.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Plus 2.5 '")).firstMatch
    XCTAssertTrue(quickStep.exists, "The pad must retain its load quick steps in the display unit.")
    tapKey(quickStep.label)
    XCTAssertTrue(loggerRow.label.contains("102.5 "), "Quick steps must edit the same real draft.")
    tapKey("Next field")
    tapKey("8")
    tapKey("Log set")
    XCTAssertTrue(waitUntilGone(logger), "A successful write must close the logger.")
    let logged = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Set 2,' AND label CONTAINS ', logged'")
    ).firstMatch
    XCTAssertTrue(logged.waitForExistence(timeout: 5))
    XCTAssertTrue(logged.label.contains("102.5 ") && logged.label.contains(", 8 reps"))
  }

  /// Item 48. At AX3 the header, the machine line and the pinned stack leave little of the list, so
  /// after a set is logged the next one has to be on screen and tappable without the lifter
  /// scrolling for it. The snapshot harness could not read a scroll offset after a log, so this logs
  /// through the real log control in the real app and measures the rows where the system put them.
  /// No rest is chosen, so the stack is the finish control and whatever the log adds to it.
  @MainActor
  func testNextSetReachableAfterLogAX3Dark() throws {
    continueAfterFailure = false
    driveNextSetAfterLogAX3(restRunning: false, before: "183-before-log-ax3", after: "184-after-log-ax3")
  }

  /// Item 48, the everyday case: a rest was chosen before Set 1, so the rest bar is pinned over the
  /// list when Set 1 is logged and when the list follows to Set 2. It is the case in which the
  /// one-time correction tip, when it was pinned at accessibility sizes, arrived at the end of the
  /// rest over the set the list had just brought into view.
  @MainActor
  func testNextSetReachableAfterLogRestingAX3Dark() throws {
    continueAfterFailure = false
    driveNextSetAfterLogAX3(
      restRunning: true, before: "185-before-log-resting-ax3", after: "186-after-log-resting-ax3")
  }

  /// The journey both item 48 cases share.
  ///
  /// The stack's top is the top of the session's pinned bottom inset itself, read by its
  /// accessibility identifier (`session-bottom-stack`), so whatever is drawn in it, today or later,
  /// counts. The first version listed the controls it expected and missed the correction tip, so it
  /// measured the top of Finish while the tip sat about 140 pt above it. Set 1's check is placed just
  /// above the stack before it is tapped, so Set 2 starts under the stack and only the app's own move
  /// after the log can bring it into view. Nothing scrolls between the log and the assertions: the
  /// only wait is for the app's own scroll to finish. Until that move, Set 1's logged control must
  /// still be in view above the stack: the stamp is not covered. It is checked against where the log
  /// control was, because no query is quick enough to land before the move.
  ///
  /// Every tap lands at a point read from the row's frame and held inside the visible list, below the
  /// status bar and above the stack. A stacked row is about a third of the screen, so "hittable"
  /// (some of it visible) said nothing about where a fraction of it was: the first version tapped
  /// Set 1 at 45% of a row that started above the screen, which put the tap in the status bar.
  @MainActor
  private func driveNextSetAfterLogAX3(restRunning: Bool, before: String, after: String) {
    let app = XCUIApplication()
    launch(app, contentSize: "UICTContentSizeCategoryAccessibilityXL")
    guard waitForStartScreen(app) else { return }
    app.buttons["Start workout"].tap()
    guard addMovement(app, named: "Barbell Bench Press") else { return }
    // One more row, so there is a next set to be found after Set 1 is logged.
    guard tapScrolling(app.buttons["Add set"], app, "Add the second set", maxSwipes: 5) else { return }

    if restRunning {
      // No rest has been chosen for this movement, so the card's control is a menu of lengths.
      // Three minutes, so the rest is still running, and its bar pinned, when Set 1 is logged; the
      // log then starts the same length again.
      guard tapScrolling(app.buttons["Start rest"], app, "Start a rest", maxSwipes: 5) else { return }
      let threeMinutes = app.buttons["3 minutes"]
      guard threeMinutes.waitForExistence(timeout: 5) else {
        XCTFail("The 'Start rest' menu did not offer 3 minutes.")
        return
      }
      threeMinutes.tap()
      answerAlarmPermission(app)
      let resting = app.descendants(matching: .any).matching(
        NSPredicate(format: "label BEGINSWITH 'Resting' OR label BEGINSWITH 'Rest paused'")
      ).firstMatch
      guard resting.waitForExistence(timeout: 10) else {
        XCTFail("Choosing 3 minutes did not pin the rest bar.")
        return
      }
    }

    func row(_ ordinal: Int, logged: Bool) -> XCUIElement {
      let format = logged
        ? "label BEGINSWITH 'Set \(ordinal),' AND label CONTAINS ', logged'"
        : "label BEGINSWITH 'Set \(ordinal),' AND NOT (label CONTAINS ', logged')"
      return app.descendants(matching: .any).matching(NSPredicate(format: format)).firstMatch
    }
    let window = app.windows.firstMatch
    let stack = app.descendants(matching: .any)["session-bottom-stack"]
    /// The denied-alarms caveat, drawn above every tab once a rest has found alarms off. It is pinned
    /// at the top, so the list the lifter can see starts under it.
    let alarmCaveat = app.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS 'Rest alerts are off'")
    ).firstMatch

    /// The top edge of everything pinned over the list: the inset container's own frame.
    func stackTop() -> CGFloat? {
      guard stack.exists, !stack.frame.isEmpty, stack.frame.minY.isFinite else { return nil }
      return stack.frame.minY
    }
    /// Below the status bar and the Dynamic Island, with room to spare, and below the alarm caveat
    /// when one is drawn: this is the top of the list the lifter can see.
    func visibleTop() -> CGFloat {
      var top = window.frame.minY + 120
      if alarmCaveat.exists, !alarmCaveat.frame.isEmpty {
        top = max(top, alarmCaveat.frame.maxY + 8)
      }
      return top
    }

    /// Drags the list until `y()` is within 24 pt of `target`, holding still at the end of every drag
    /// so nothing flings. A drag starts in the middle of the window, inside the list.
    func move(_ what: String, _ y: () -> CGFloat?, to target: () -> CGFloat?) -> Bool {
      let origin = window.coordinate(withNormalizedOffset: .zero)
      let x = window.frame.width * 0.85
      let startY = window.frame.midY
      for _ in 0..<8 {
        guard let current = y(), let goal = target(), current.isFinite, goal.isFinite else {
          XCTFail("\(what) could not be measured.")
          return false
        }
        let delta = goal - current
        if abs(delta) <= 24 { return true }
        let step = max(-280, min(280, delta))
        origin.withOffset(CGVector(dx: x, dy: startY))
          .press(
            forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: x, dy: startY + step)),
            withVelocity: .slow, thenHoldForDuration: 0.3)
      }
      XCTFail("\(what) could not be moved to its place.")
      return false
    }

    let first = row(1, logged: false)
    XCTAssertTrue(first.waitForExistence(timeout: 10), "Set 1 must be waiting to be logged.")
    XCTAssertTrue(
      row(2, logged: false).waitForExistence(timeout: 5), "Set 2 must exist before Set 1 is logged.")
    XCTAssertTrue(stack.waitForExistence(timeout: 5), "The pinned stack must be found by its identifier.")
    guard scrollUntilHittable(first, in: app, maxSwipes: 5) else {
      XCTFail("Set 1 must be reachable before it is logged.")
      return
    }

    // Weight and reps on the full-screen logger's own pad, then Done: the row is left ready, and
    // the check on the row is what logs it. The weight is at 45% of the stacked row; that point is
    // put in the middle of the visible list before it is tapped.
    func weightY() -> CGFloat? { first.exists ? first.frame.minY + first.frame.height * 0.45 : nil }
    guard
      move(
        "Set 1's weight", weightY,
        to: { stackTop().map { (visibleTop() + $0) / 2 } })
    else { return }
    guard let tapY = weightY(), let bottom = stackTop(), tapY > visibleTop(), tapY < bottom else {
      XCTFail("Set 1's weight must be inside the visible list before it is tapped.")
      return
    }
    recordFrameReadings(
      ["set 1 row: \(first.frame)", "weight tap y: \(tapY)", "stack top: \(bottom)",
       "rest running: \(restRunning)"],
      for: "AX3 next set: weight entry")
    first.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45)).tap()
    let logger = app.scrollViews["accessibility-set-logger"]
    guard logger.waitForExistence(timeout: 5) else {
      capture(app, "\(before)-weight-did-not-open-logger")
      XCTFail("The weight did not open the AX3 logger.")
      return
    }
    func press(_ label: String) {
      let key = logger.buttons[label]
      for _ in 0..<6 {
        if key.exists && key.isHittable { break }
        logger.swipeUp()
      }
      XCTAssertTrue(key.exists && key.isHittable, "The logger must make '\(label)' reachable.")
      key.tap()
    }
    for key in ["1", "0", "0"] { press(key) }
    press("Next field")
    press("8")
    press("Done")
    XCTAssertTrue(waitUntilGone(logger), "Done must close the logger.")

    // Set 1's check goes just above the stack, where a lifter working down the list meets it, so
    // Set 2 is under the stack when Set 1 is logged.
    let check = first.buttons["Log set"]
    guard check.waitForExistence(timeout: 5) else {
      XCTFail("Set 1's own log control must exist once it holds weight and reps.")
      return
    }
    guard
      move(
        "Set 1's log control", { check.exists ? check.frame.midY : nil },
        to: { stackTop().map { $0 - 60 } })
    else { return }
    let pending = row(2, logged: false)
    guard let topBefore = stackTop(), check.isHittable, check.frame.maxY <= topBefore,
      check.frame.minY >= visibleTop()
    else {
      XCTFail("Set 1's log control \(check.frame) must be in the visible list above the stack.")
      return
    }
    recordFrameReadings(
      ["set 1 log control: \(check.frame)", "set 2 row: \(pending.frame)", "stack top: \(topBefore)",
       "set 2 starts under the stack: \(pending.frame.maxY > topBefore)", "rest running: \(restRunning)"],
      for: "AX3 next set: before the log")
    capture(app, before)
    // Where the seal will be stamped: the log control's place, which the list keeps until the follow.
    let stampFrame = check.frame
    check.tap()
    let saved = row(1, logged: true)
    XCTAssertTrue(saved.waitForExistence(timeout: 10), "Set 1 must be saved.")

    // The seal just stamped is not covered before the follow. A query here cannot be made to land
    // before the follow (the first run read Set 1 after it had moved: element queries take longer
    // than the 0.45 s the follow waits), so this is proved from what does not depend on timing: the
    // list holds still until the follow, so the seal is stamped where the log control was, which was
    // in the visible list above the stack (asserted before the tap), and what the log adds to the
    // stack must not reach up to that place. The follow then only moves the seal up, so it is never
    // under the stack after it either; it may leave the top of the list, which is the follow working.
    let seal = saved.buttons["Logged"]
    XCTAssertTrue(seal.exists, "The saved row must carry its logged control.")
    let sealFrame = seal.frame
    let topAtLog = stackTop()
    recordFrameReadings(
      ["set 1 stamped at: \(stampFrame)", "set 1 logged control now: \(sealFrame)",
       "stack top: \(topAtLog.map { "\($0)" } ?? "none")"],
      for: "AX3 next set: at the log")
    guard let topAtLog else {
      XCTFail("The pinned stack could not be located after the log.")
      return
    }
    XCTAssertLessThanOrEqual(
      stampFrame.maxY, topAtLog,
      "The stack after the log (top \(topAtLog)) must not cover where Set 1's seal was stamped, \(stampFrame).")
    XCTAssertLessThanOrEqual(
      sealFrame.maxY, topAtLog,
      "Set 1's logged control \(sealFrame) must not be under the stack, which starts at \(topAtLog).")

    // No scrolling from here. The next set is the row the lifter logs next.
    let next = row(2, logged: false)
    XCTAssertTrue(next.waitForExistence(timeout: 5), "Set 2 must still be on the screen after the log.")

    // The app's own scroll waits for the log moment to settle and then animates, so the
    // measurement is retried until the row stops moving, and then asserted once.
    let nextCheck = next.buttons["Log set"]
    var lastMinY = CGFloat.nan
    var settled = false
    let deadline = Date().addingTimeInterval(6)
    while Date() < deadline {
      Thread.sleep(forTimeInterval: 0.5)
      guard next.exists, let top = stackTop() else { continue }
      let minY = next.frame.minY
      let clear = next.frame.maxY <= top && nextCheck.exists && nextCheck.isHittable
      if clear && minY == lastMinY { settled = true; break }
      lastMinY = minY
    }
    let top = stackTop()
    capture(app, after)
    recordFrameReadings(
      ["next row: \(next.frame)", "next row log control: \(nextCheck.frame)",
       "pinned stack top: \(top.map { "\($0)" } ?? "none")",
       "visible top: \(visibleTop())", "window: \(window.frame)", "settled: \(settled)",
       "rest running: \(restRunning)"],
      for: "AX3 next set after log")
    guard let top else {
      XCTFail("The pinned stack could not be located by its identifier.")
      return
    }
    if restRunning {
      XCTAssertTrue(
        app.descendants(matching: .any).matching(
          NSPredicate(format: "label BEGINSWITH 'Resting' OR label BEGINSWITH 'Rest paused'")
        ).firstMatch.exists,
        "The rest bar must still be pinned when the next set is measured.")
    }
    XCTAssertLessThanOrEqual(
      next.frame.maxY, top,
      "After a log at AX3 the next set row \(next.frame) must sit above the pinned stack, which starts at \(top).")
    // The list starts under the alarm caveat when one is drawn: it is a top inset of the root.
    let listTop = alarmCaveat.exists && !alarmCaveat.frame.isEmpty
      ? alarmCaveat.frame.maxY : window.frame.minY
    XCTAssertGreaterThanOrEqual(
      next.frame.minY, listTop, "The next set row must not be scrolled off the top of the list.")
    XCTAssertTrue(nextCheck.exists, "The next set row must carry its own log control.")
    XCTAssertTrue(
      nextCheck.isHittable, "The next set's log control \(nextCheck.frame) must be hittable above the stack.")
    XCTAssertLessThanOrEqual(nextCheck.frame.maxY, top, "The log control must be above the pinned stack.")
  }

  /// The start screen, Settings and the two other tabs, in dark mode.
  @MainActor
  func testStartAndTabsDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app)

    guard waitForStartScreen(app) else { return }
    capture(app, "01-start")
    audit(app, screen: "start")

    // Settings, over the start screen: the sheet's toolbar is system glass.
    app.buttons["Settings"].tap()
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
    capture(app, "02-settings")
    audit(app, screen: "settings")
    // A build signed without iCloud opens local-only and says so here, rather than stranding the
    // lifter on the startup failure screen. CI's build carries no iCloud container, as a
    // personal-team device build does not, so reaching this line is that regression check.
    let syncStatus = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS 'Saved on this iPhone only'")).firstMatch
    XCTAssertTrue(syncStatus.waitForExistence(timeout: 5))
    app.swipeUp()
    capture(app, "02b-settings-data")
    app.buttons["Done"].tap()

    openTab(app, "Volume")
    capture(app, "03-volume")
    audit(app, screen: "volume")
    openTab(app, "History")
    capture(app, "04-history")
    audit(app, screen: "history")

    writeAuditReport(named: "accessibility-audit-start-and-tabs")
  }

  /// A workout from start to finish, without choosing a gym first: start, add a movement, type a
  /// set on the keypad, log it, finish, and see it on the start screen and in history.
  @MainActor
  func testWorkoutJourneyDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app)

    guard waitForStartScreen(app) else { return }
    app.buttons["Start workout"].tap()
    let addMovement = app.buttons["Add movement"]
    XCTAssertTrue(addMovement.waitForExistence(timeout: 5))
    capture(app, "10-session-empty")
    audit(app, screen: "empty session")
    addMovement.tap()
    let bench = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Barbell Bench Press'"))
      .firstMatch
    XCTAssertTrue(bench.waitForExistence(timeout: 5))
    capture(app, "11-movement-picker")
    // The first audit is of the picker as the lifter meets it, keyboard up. Rows behind the keyboard
    // were reported for contrast measured on the keyboard's pixels, not their own, so the audit that
    // judges the picker is the second, with the keyboard down and every row in view.
    audit(app, screen: "movement picker (keyboard up)")
    dismissKeyboard(app)
    capture(app, "11b-movement-picker-keyboard-down")
    audit(app, screen: "movement picker")
    bench.tap()

    // A set, typed on the keypad. The row is one accessibility element, so its fields are reached
    // by position: weight sits at about 44% of the row's width, the log control at the end.
    let row = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH 'Set 1'")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    capture(app, "12-session-movement")
    audit(app, screen: "session with a movement")
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.5)).tap()
    XCTAssertTrue(app.buttons["Next field"].waitForExistence(timeout: 5))
    // The single-thumb pad traversal: weight and reps are typed on the logger's own keypad, so the
    // system keyboard never comes up, with the weight open, after Next, or on the reps.
    XCTAssertFalse(
      app.keyboards.firstMatch.exists, "The weight keypad is the logger's own; no system keyboard.")
    for key in ["1", "0", "0"] { app.buttons[key].tap() }
    capture(app, "13-keypad-weight")
    audit(app, screen: "keypad")
    // One press moves from weight to reps: no cursor to place, no second tap on the reps field.
    // The audit temporarily changes text sizes and UIKit can still be ignoring touch events
    // after its animation-idle reply. Wait for a stable hit region, then send exactly one tap.
    guard tapStableControl(app.buttons["Next field"], named: "Next field", in: app) else { return }
    // The same keypad, retargeted: its display now names reps.
    let repsDisplay = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier == 'numeric-pad-display' AND label BEGINSWITH 'Reps,'"))
      .firstMatch
    XCTAssertTrue(repsDisplay.waitForExistence(timeout: 3))
    XCTAssertFalse(
      app.keyboards.firstMatch.exists, "Next retargets the pad in place; no system keyboard.")
    app.buttons["8"].tap()
    XCTAssertFalse(
      app.keyboards.firstMatch.exists, "The reps keypad is the logger's own; no system keyboard.")
    capture(app, "13b-keypad-reps")
    app.buttons["Done"].tap()
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    let loggedRow = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH 'Set 1,' AND label CONTAINS ', logged'"))
      .firstMatch
    XCTAssertTrue(loggedRow.waitForExistence(timeout: 5), "The entered set must actually be saved.")
    let savedLabel = loggedRow.label
    XCTAssertTrue(savedLabel.contains("100 "), "The saved load must match the keypad entry.")
    XCTAssertTrue(savedLabel.contains(", 8 reps"), "The saved reps must match the keypad entry.")
    capture(app, "14-session-logged")

    // Recovery must read the committed set from disk, with its values and logged state intact.
    // Relaunching a real app exercises the startup and view wiring that Store tests cannot.
    app.terminate()
    launch(app, keepsStore: true)
    let recoveredRows = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label == %@", savedLabel))
    XCTAssertTrue(recoveredRows.firstMatch.waitForExistence(timeout: 30))
    XCTAssertEqual(recoveredRows.count, 1, "Relaunch must recover exactly one copy of the saved set.")
    XCTAssertFalse(app.buttons["Start workout"].exists, "A live workout must resume before offering a new one.")
    capture(app, "14b-session-resumed")

    // Finish asks once, then the workout is on the start screen and in history.
    let finish = app.buttons["Finish workout"]
    if finish.waitForExistence(timeout: 5) {
      finish.tap()
      // No manual scroll: the expanded confirmation brings itself into view above the tab bar.
      // An earlier build needed a swipe here, which hid that its buttons opened off screen.
      XCTAssertTrue(app.buttons["Finish"].waitForExistence(timeout: 5))
      capture(app, "15-finish-confirm")
      app.buttons["Finish"].tap()
    }
    XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5))
    // Finishing opens the workout's receipt over the start screen, by design, and it stays up until
    // it is closed. This journey never closed it, so the pictures and audits below that are named for
    // the start screen, History and Volume were all of the receipt (main's own 17-history-with-workout
    // and 18-volume-with-workout show it). It is audited here for what it is, then closed, so that
    // what follows is those screens.
    let receiptDone = app.buttons["Done"]
    XCTAssertTrue(receiptDone.waitForExistence(timeout: 10), "Finishing a workout opens its receipt")
    capture(app, "15b-workout-receipt")
    audit(app, screen: "workout receipt")
    receiptDone.tap()
    XCTAssertTrue(waitUntilGone(receiptDone), "Done closes the receipt")
    capture(app, "16-start-last-workout")
    openTab(app, "History")
    capture(app, "17-history-with-workout")
    audit(app, screen: "history with a workout")
    openTab(app, "Volume")
    capture(app, "18-volume-with-workout")
    audit(app, screen: "volume with a workout")
    // The first audit saw the top of the list. The muscle rows below it were reported as sitting
    // behind the map button and the tab bar, so the list is audited again scrolled to them.
    app.swipeUp()
    capture(app, "18b-volume-with-workout-scrolled")
    audit(app, screen: "volume with a workout, scrolled")

    writeAuditReport(named: "accessibility-audit-workout")
  }

  /// Mistakes are reversible: a logged set is undone from its long-press menu, a movement is
  /// removed from its card menu, and an accidental workout is discarded from the header menu,
  /// leaving nothing in History.
  @MainActor
  func testCorrectionsAndDiscardDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app)

    guard waitForStartScreen(app) else { return }
    app.buttons["Start workout"].tap()
    let addMovement = app.buttons["Add movement"]
    XCTAssertTrue(addMovement.waitForExistence(timeout: 5))
    addMovement.tap()
    let bench = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Barbell Bench Press'"))
      .firstMatch
    XCTAssertTrue(bench.waitForExistence(timeout: 5))
    bench.tap()

    // Log one set, as the journey does.
    let row = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH 'Set 1'")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.5)).tap()
    XCTAssertTrue(app.buttons["Next field"].waitForExistence(timeout: 5))
    for key in ["6", "0"] { app.buttons[key].tap() }
    app.buttons["Next field"].tap()
    app.buttons["5"].tap()
    app.buttons["Done"].tap()
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    capture(app, "40-correction-logged")

    // A saved figure is corrected where it is: the weight opens the keypad on the saved set, the
    // first digit replaces it, and the correction is written when the keypad moves on. The set
    // stays logged throughout, with the same reps.
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.5)).tap()
    XCTAssertTrue(
      app.buttons["Next field"].waitForExistence(timeout: 5),
      "A saved weight must open the keypad so it can be corrected.")
    for key in ["7", "0"] { app.buttons[key].tap() }
    capture(app, "40a-correcting-saved-weight")
    app.buttons["Next field"].tap()
    app.buttons["Done"].tap()
    let corrected = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH 'Set 1,' AND label CONTAINS ', logged'"))
      .firstMatch
    XCTAssertTrue(corrected.waitForExistence(timeout: 5), "A corrected set must stay logged.")
    XCTAssertTrue(corrected.label.contains("70 "), "The correction must be what is shown.")
    XCTAssertTrue(corrected.label.contains(", 5 reps"), "Correcting the weight must keep the reps.")
    capture(app, "40b-correction-saved")

    // Removing a movement that holds a saved set asks first. The question is an alert, so "Keep it" is in
    // the accessibility tree: as a confirmation dialog it can be drawn as a popover with no Cancel row.
    let optionsWithSet = app.buttons["Barbell Bench Press options"]
    XCTAssertTrue(optionsWithSet.waitForExistence(timeout: 5))
    optionsWithSet.tap()
    let removeWithSet = app.buttons["Remove movement"]
    XCTAssertTrue(removeWithSet.waitForExistence(timeout: 5))
    removeWithSet.tap()
    if cancelAlert(
      app, titledPrefix: "Remove this movement?", cancelLabel: "Keep it",
      captureAs: "40c-remove-movement-confirm")
    {
      XCTAssertTrue(
        corrected.exists, "Keep it must leave the movement and its saved set where they were")
    }

    // Undo it from the row's long-press menu. The menu intermittently does not open on the first
    // press under automation, so this one press is retried once; see `longPressForMenu`.
    let undo = app.buttons["Undo log"]
    longPressForMenu(row, items: [undo])
    XCTAssertTrue(undo.waitForExistence(timeout: 5))
    capture(app, "41-set-corrections-menu")
    audit(app, screen: "set corrections menu")
    undo.tap()
    capture(app, "42-set-undone")

    // Remove the movement from its card menu. With nothing logged it goes without a question.
    let movementMenu = app.buttons["Barbell Bench Press options"]
    XCTAssertTrue(movementMenu.waitForExistence(timeout: 5))
    movementMenu.tap()
    let remove = app.buttons["Remove movement"]
    XCTAssertTrue(remove.waitForExistence(timeout: 5))
    capture(app, "43-movement-menu")
    remove.tap()
    XCTAssertTrue(addMovement.waitForExistence(timeout: 5))
    XCTAssertFalse(row.waitForExistence(timeout: 2))
    capture(app, "44-movement-removed")

    // Discard the workout from the header menu, confirmed.
    let workoutMenu = app.buttons["Workout options"]
    XCTAssertTrue(workoutMenu.waitForExistence(timeout: 5))
    workoutMenu.tap()
    capture(app, "45-workout-menu")
    app.buttons["Discard workout"].firstMatch.tap()
    let confirm = app.buttons.matching(NSPredicate(format: "label == 'Discard workout'")).firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    capture(app, "46-discard-confirm")
    // Keep workout is the way out, and it must leave the workout open. Then the question is asked again
    // and answered.
    if cancelAlert(app, titledPrefix: "Discard this workout?", cancelLabel: "Keep workout") {
      XCTAssertTrue(addMovement.waitForExistence(timeout: 5), "Keep workout must leave the workout open")
      XCTAssertFalse(app.buttons["Start workout"].exists, "Keep workout must not discard the workout")
      workoutMenu.tap()
      app.buttons["Discard workout"].firstMatch.tap()
      XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    }
    confirm.tap()
    XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5))
    capture(app, "47-start-after-discard")
    openTab(app, "History")
    capture(app, "48-history-after-discard")

    writeAuditReport(named: "accessibility-audit-corrections")
  }

  /// The gym picker and adding a gym, on their own: the first runs saw the app exit as this sheet
  /// presented, and a separate test keeps that from hiding every screen after it.
  @MainActor
  func testGymPickerDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app)

    guard waitForStartScreen(app) else { return }
    let card = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'gym'")).firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 5))
    card.tap()
    let addGym = app.buttons["Add a gym"]
    XCTAssertTrue(addGym.waitForExistence(timeout: 10))
    capture(app, "20-gym-picker")
    audit(app, screen: "gym picker")
    addGym.tap()
    let name = app.textFields.firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 5))
    capture(app, "21-name-entry")
    name.typeText("Metroflex Gym")
    app.buttons["Add"].tap()
    XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5))
    capture(app, "22-start-with-gym")

    // Removing a gym asks first, as an alert. Cancel must leave the gym where it was.
    app.buttons["Settings"].tap()
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10), "Settings opens")
    let manageGyms = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rename or remove'")).firstMatch
    if scrollUntilHittable(manageGyms, in: app, maxSwipes: 8) {
      manageGyms.tap()
      let removeGym = app.buttons.matching(
        NSPredicate(format: "label BEGINSWITH 'Remove Metroflex Gym'")
      ).firstMatch
      if removeGym.waitForExistence(timeout: 10) {
        removeGym.tap()
        if cancelAlert(
          app, titledPrefix: "Remove Metroflex Gym?", captureAs: "23-gym-remove-confirm")
        {
          XCTAssertTrue(removeGym.exists, "Cancel must leave the gym on the list")
        }
      } else {
        XCTFail("The gyms list did not offer to remove the gym that was added")
      }
    } else {
      XCTFail("Settings did not offer 'Rename or remove' for gyms and machines")
    }
    dismissSheets(app)

    writeAuditReport(named: "accessibility-audit-gym")
  }

  /// Every sheet the live workout opens, one after another from the same screen: the gym picker
  /// (with the gym added from inside it), the machine picker (with a machine added from inside it,
  /// then its load step) and a movement's load history. They share one presentation, so each must
  /// open, show its own content and close back to the workout, with the one before it gone.
  @MainActor
  func testSessionSheetsDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app)

    guard waitForStartScreen(app) else { return }
    app.buttons["Start workout"].tap()
    let addMovement = app.buttons["Add movement"]
    XCTAssertTrue(addMovement.waitForExistence(timeout: 5))

    // The workout's gym, from the header chip, with the add-gym sheet nested inside the picker.
    let setGym = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Set gym'")).firstMatch
    XCTAssertTrue(setGym.waitForExistence(timeout: 5), "A workout with no gym offers to set one")
    setGym.tap()
    let addGym = app.buttons["Add a gym"]
    XCTAssertTrue(addGym.waitForExistence(timeout: 10), "The workout's gym picker opens")
    capture(app, "80-session-gym-picker")
    addGym.tap()
    let gymName = app.textFields.firstMatch
    XCTAssertTrue(gymName.waitForExistence(timeout: 5), "Add a gym opens its name sheet over the picker")
    gymName.typeText("Journey Gym")
    app.buttons["Add"].tap()
    let gymChip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Journey Gym'")).firstMatch
    XCTAssertTrue(gymChip.waitForExistence(timeout: 10), "The new gym is set and both sheets close")
    XCTAssertTrue(waitUntilGone(addGym), "The gym picker closed with the name sheet")

    // The movement picker, then a *machine* movement with a gym set, so its card offers a
    // machine. A barbell movement has no machine, and since A9 its card offers no chip at all.
    addMovement.tap()
    let press = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chest Press'"))
      .firstMatch
    XCTAssertTrue(press.waitForExistence(timeout: 5))
    press.tap()

    // The machine picker, with a machine named from inside it and chosen at once.
    let chooseMachine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose machine'"))
      .firstMatch
    XCTAssertTrue(chooseMachine.waitForExistence(timeout: 10), "With a gym set, the card offers a machine")
    chooseMachine.tap()
    let addMachine = app.buttons["Add a machine"]
    XCTAssertTrue(addMachine.waitForExistence(timeout: 10), "The machine picker opens")
    capture(app, "81-session-machine-picker")
    addMachine.tap()
    let machineName = app.textFields.firstMatch
    XCTAssertTrue(machineName.waitForExistence(timeout: 5), "Add a machine opens its name sheet over the picker")
    machineName.typeText("Hammer Strength")
    app.buttons["Add"].tap()
    // The card's chip, not a row of the picker still closing: only the chip says "Change machine".
    let machineChip = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH 'Hammer Strength' AND label ENDSWITH 'Change machine.'")
    ).firstMatch
    XCTAssertTrue(machineChip.waitForExistence(timeout: 10), "The new machine is chosen and the picker closes")
    XCTAssertTrue(waitUntilGone(addMachine), "The machine picker closed with the name sheet")

    // Its load step, from the picker's second nested sheet.
    machineChip.tap()
    let loadStep = app.buttons["Set this machine\u{2019}s load step"]
    XCTAssertTrue(loadStep.waitForExistence(timeout: 10), "The chosen machine offers its load step")
    loadStep.tap()
    let saveStep = app.buttons["Save load step"]
    XCTAssertTrue(saveStep.waitForExistence(timeout: 5), "The load-step editor opens over the machine picker")
    capture(app, "82-session-load-step")
    for key in ["1", "0"] { app.buttons[key].tap() }
    saveStep.tap()
    XCTAssertTrue(waitUntilGone(saveStep), "Saving the step closes the editor")
    XCTAssertTrue(loadStep.waitForExistence(timeout: 5), "and returns to the machine picker")
    app.buttons["Cancel"].tap()
    let steppedChip = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH 'Hammer Strength,' AND label CONTAINS 'steps'")
    ).firstMatch
    XCTAssertTrue(steppedChip.waitForExistence(timeout: 10), "The saved step shows on the card's machine chip")

    // The movement's load history, from its name.
    let history = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH 'Chest Press. Show load history'")
    ).firstMatch
    XCTAssertTrue(history.waitForExistence(timeout: 5))
    history.tap()
    let done = app.buttons["Done"]
    XCTAssertTrue(done.waitForExistence(timeout: 10), "The load history opens")
    capture(app, "83-session-history")
    done.tap()
    XCTAssertTrue(waitUntilGone(done), "Done closes the load history")
    XCTAssertTrue(addMovement.waitForExistence(timeout: 5), "and the workout is where it was left")

    // Removing a machine asks first, as an alert. A selected machine cannot be removed, so a second one is
    // added and chosen, and the first is asked about from the picker's long-press menu.
    steppedChip.tap()
    XCTAssertTrue(addMachine.waitForExistence(timeout: 10), "The machine picker opens again")
    addMachine.tap()
    let secondName = app.textFields.firstMatch
    XCTAssertTrue(secondName.waitForExistence(timeout: 5))
    secondName.typeText("Second Press")
    app.buttons["Add"].tap()
    let secondChip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Second Press'")).firstMatch
    XCTAssertTrue(secondChip.waitForExistence(timeout: 10), "The second machine is chosen and the picker closes")
    XCTAssertTrue(waitUntilGone(addMachine))
    secondChip.tap()
    let firstMachine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hammer Strength'")).firstMatch
    let removeMachine = app.buttons["Remove machine"]
    if firstMachine.waitForExistence(timeout: 10) {
      longPressForMenu(firstMachine, items: [removeMachine], dx: 0.5)
      if removeMachine.waitForExistence(timeout: 5) {
        removeMachine.tap()
        if cancelAlert(
          app, titledPrefix: "Remove Hammer Strength", captureAs: "84-machine-remove-confirm")
        {
          XCTAssertTrue(firstMachine.exists, "Cancel must leave the machine on the list")
        }
      } else {
        XCTFail("A long press on a machine did not offer 'Remove machine'")
      }
    } else {
      XCTFail("The machine picker did not list the first machine")
    }
    dismissSheets(app)
  }

  /// A saved workout's own deletion, from its editor. Its confirmation is an alert, so Cancel is in the
  /// accessibility tree, and cancelling must leave the workout and the editor where they were.
  @MainActor
  func testSavedWorkoutDeleteCancelDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app)

    guard waitForStartScreen(app) else { return }
    guard openAllWorkouts(app) else { return }
    let newSaved = app.buttons["New saved workout"]
    guard newSaved.waitForExistence(timeout: 5) else {
      XCTFail("Train's 'All workouts' did not offer 'New saved workout'")
      return
    }
    newSaved.tap()
    let name = app.textFields.firstMatch
    guard name.waitForExistence(timeout: 10) else {
      XCTFail("'New saved workout' did not open the editor with a name field")
      return
    }
    name.tap()
    name.typeText("Push day")
    let keyboardReturn = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'return'")).firstMatch
    if keyboardReturn.exists { keyboardReturn.tap() }
    guard addMovement(app, named: "Barbell Bench Press") else { return }
    let save = app.buttons["Save workout"]
    guard scrollUntilHittable(save, in: app, maxSwipes: 6) else {
      XCTFail("The editor did not offer 'Save workout' once it had a name and a movement")
      return
    }
    save.tap()
    // Saved, it is the up-next workout, so the primary Start names it.
    guard app.buttons["Start Push day"].waitForExistence(timeout: 10) else {
      XCTFail("The saved workout did not appear on Train as the primary Start")
      return
    }
    guard openAllWorkouts(app) else { return }
    let edit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit Push day'")).firstMatch
    guard edit.waitForExistence(timeout: 10) else {
      XCTFail("Train's 'All workouts' did not offer an Edit control for the saved workout")
      return
    }
    edit.tap()
    let delete = app.buttons["Delete workout"]
    guard scrollUntilHittable(delete, in: app, maxSwipes: 8) else {
      XCTFail("A saved workout's editor did not offer 'Delete workout'")
      dismissSheets(app)
      return
    }
    delete.tap()
    if cancelAlert(
      app, titledPrefix: "Delete this workout?", captureAs: "85-saved-workout-delete-confirm")
    {
      XCTAssertTrue(delete.exists, "Cancel must leave the editor open on the saved workout")
    }
    dismissSheets(app)
    XCTAssertTrue(
      app.buttons["Start Push day"].waitForExistence(timeout: 5),
      "Cancelling the deletion must leave the saved workout on Train")
  }

  /// The main screens again in light mode, over a finished workout it makes for itself, so the
  /// start screen's last workout, History and Volume are drawn with data rather than empty.
  @MainActor
  func testScreensInLightMode() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app)

    guard waitForStartScreen(app) else { return }
    finishOneWorkout(app)
    XCTAssertTrue(app.buttons["Start workout"].exists, "The start screen lost its start action")
    capture(app, "30-light-start")
    audit(app, screen: "light start")
    openTab(app, "Volume")
    XCTAssertTrue(
      app.staticTexts["Volume"].firstMatch.waitForExistence(timeout: 5),
      "The Volume screen did not draw its header")
    capture(app, "31-light-volume")
    openTab(app, "History")
    XCTAssertTrue(
      app.staticTexts["History"].firstMatch.waitForExistence(timeout: 5),
      "The History screen did not draw its header")
    capture(app, "32-light-history")
    openTab(app, "Train")
    app.buttons["Settings"].tap()
    XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5), "Settings did not open")
    capture(app, "33-light-settings")
    app.buttons["Done"].tap()

    writeAuditReport(named: "accessibility-audit-light")
  }

  /// The first launch as a fresh install sees it: load a plate on the Welcome bar, through the
  /// three pitches, Setup and into the app, saving a screenshot of each page.
  ///
  /// It pins what the model tests cannot: that a swipe on the bar loads a plate instead of turning
  /// the page, that the last pitch leads straight to Setup with no tour, and that every page can
  /// be reached and completed.
  @MainActor
  func testOnboardingJourneyDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app, showsOnboarding: true)

    // Welcome.
    XCTAssertTrue(app.staticTexts["Hardset"].waitForExistence(timeout: 30))
    XCTAssertFalse(app.buttons["Skip"].exists, "the welcome page has no skip")
    capture(app, "40-onboarding-welcome")
    audit(app, screen: "onboarding welcome")

    let bar = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH 'Barbell'")).firstMatch
    XCTAssertTrue(bar.waitForExistence(timeout: 5))
    let unloaded = bar.label
    app.buttons["20 kilogram plate"].tap()
    XCTAssertNotEqual(bar.label, unloaded, "tapping a plate loads it")
    XCTAssertTrue(app.staticTexts["That\u{2019}s a set logged in one tap."].waitForExistence(timeout: 5))
    capture(app, "41-onboarding-welcome-loaded")

    // A swipe across the bar belongs to the bar: the page does not turn.
    bar.swipeLeft()
    XCTAssertTrue(app.staticTexts["Hardset"].exists, "swiping the bar must not turn the page")
    XCTAssertFalse(app.buttons["Skip"].exists)

    app.buttons["Start"].tap()

    // Pitch 1: one tap per set.
    XCTAssertTrue(app.staticTexts["One tap per set."].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Skip"].exists, "skip is offered from the second page on")
    capture(app, "42-onboarding-pitch-1")
    assertPitchProgress(app, page: 1)
    audit(app, screen: "onboarding pitch 1")
    app.buttons["Log set"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Logged"].waitForExistence(timeout: 5), "the pitch row logs")
    capture(app, "43-onboarding-pitch-1-logged")
    app.buttons["Next"].tap()

    // Pitch 2: honest numbers.
    XCTAssertTrue(app.staticTexts["Honest numbers."].waitForExistence(timeout: 5))
    capture(app, "44-onboarding-pitch-2")
    assertPitchProgress(app, page: 2)
    let fifteen = app.buttons["15 reps"].firstMatch
    XCTAssertTrue(fifteen.waitForExistence(timeout: 5))
    fifteen.tap()
    capture(app, "45-onboarding-pitch-2-unevaluated")
    app.buttons["Next"].tap()

    // Pitch 3: rest that keeps time.
    XCTAssertTrue(app.staticTexts["Rest that keeps time."].waitForExistence(timeout: 5))
    capture(app, "46-onboarding-pitch-3")
    assertPitchProgress(app, page: 3)
    app.buttons["Next"].tap()
    // The last pitch leads straight to Setup: there is no tour page after it.
    XCTAssertTrue(
      app.staticTexts["Before your first set."].waitForExistence(timeout: 10),
      "the third pitch's Next lands on Setup")
    capture(app, "46b-onboarding-after-pitch-3-next")

    // Setup, then the app.
    XCTAssertTrue(app.buttons["Kilograms"].exists)
    XCTAssertTrue(app.buttons["Pounds"].exists)
    XCTAssertFalse(app.buttons["Skip"].exists, "Setup is where skip leads")
    capture(app, "60-onboarding-setup")
    audit(app, screen: "onboarding setup")
    app.buttons["Go to Train"].tap()
    guard waitForStartScreen(app) else { return }
    capture(app, "61-onboarding-done")

    writeAuditReport(named: "accessibility-audit-onboarding")
  }

  /// The first-launch pages at an accessibility text size. The audit's "text may be clipped at larger
  /// sizes" reports are a prediction; this draws the pages at one of those sizes, keeps the pictures
  /// to look at, and checks that the welcome line, the report's first example, is wholly on screen.
  @MainActor
  func testOnboardingAccessibilitySizeDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app, showsOnboarding: true, contentSize: "UICTContentSizeCategoryAccessibilityXL")

    let tagline = app.staticTexts["A calibrated log for the lifts you actually do."]
    XCTAssertTrue(tagline.waitForExistence(timeout: 30))
    capture(app, "90-onboarding-ax-welcome")
    let window = app.windows.firstMatch.frame
    XCTAssertTrue(
      window.contains(tagline.frame),
      "The welcome line runs off the screen at an accessibility size: \(tagline.frame) in \(window)")
    audit(app, screen: "onboarding welcome (accessibility size)")
    app.buttons["Start"].tap()

    XCTAssertTrue(app.staticTexts["One tap per set."].waitForExistence(timeout: 5))
    capture(app, "91-onboarding-ax-pitch-1")
    audit(app, screen: "onboarding pitch 1 (accessibility size)")
    app.buttons["Next"].tap()

    XCTAssertTrue(app.staticTexts["Honest numbers."].waitForExistence(timeout: 5))
    capture(app, "92-onboarding-ax-pitch-2")
    audit(app, screen: "onboarding pitch 2 (accessibility size)")
    app.buttons["Next"].tap()

    XCTAssertTrue(app.staticTexts["Rest that keeps time."].waitForExistence(timeout: 5))
    capture(app, "93-onboarding-ax-pitch-3")
    audit(app, screen: "onboarding pitch 3 (accessibility size)")

    writeAuditReport(named: "accessibility-audit-onboarding-ax")
  }

  // MARK: - Coverage wave 1

  /// The screens a lifter meets first that no journey had driven, only seen as component renders:
  /// Progress, Muscle history, Library, the live rest bar and its issue details, and a finished
  /// workout's receipt in correcting and removing mode. History's month jump and Settings' data
  /// transfer are added where they cost one tap.
  ///
  /// History is made through the real screens, as the other journeys make theirs: Bench Press four
  /// times (the first by hand, the next three by "Repeat last workout", so the movement has the four
  /// sessions a "No record in 3 sessions" row needs), then a workout with a Back Squat at 100 for 8 and
  /// a Deadlift at 140 for 1, so the board holds an estimated row and a measured one. Every set is
  /// logged today, so no row has a six-week change; what that leaves undriven is written to the
  /// coverage notes beside the screenshots.
  ///
  /// Each state is its own segment. A segment that cannot reach its screen fails with what it was
  /// looking for and goes back to the start screen, so one missing control does not hide every
  /// capture after it.
  @MainActor
  func testCoverageWaveOneScreensDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    launch(app)

    guard waitForStartScreen(app) else { return }
    guard seedCoverageHistory(app) else {
      writeCoverageNotes(named: "coverage-wave1-notes")
      return
    }

    driveProgress(app)
    driveMuscleHistory(app)
    driveLibrary(app)
    driveHistoryAndReceipt(app)
    driveSettingsData(app)
    driveLiveRest(app)

    writeAuditReport(named: "accessibility-audit-coverage-wave1")
    writeCoverageNotes(named: "coverage-wave1-notes")
  }

  /// Five finished workouts: Bench Press 100 for 8 four times, then Back Squat 100 for 8 and
  /// Conventional Deadlift 140 for 1 in one. Returns false when a step could not be taken, with the
  /// failure recorded, because every segment after it reads this history.
  @MainActor
  private func seedCoverageHistory(_ app: XCUIApplication) -> Bool {
    finishOneWorkout(app)
    guard app.buttons["Start workout"].exists else {
      XCTFail("The first seeded workout did not return to the start screen")
      return false
    }
    // Three more of the same, started from "Repeat last workout". The row opens prefilled from last
    // time ("Set 1, 100 lb, 8 reps, last time 100 lb for 8, next to log"), so one tap on its check
    // logs it; typing over a prefilled row is ambiguous, because its reps figure is itself a button
    // labelled "8" beside the keypad's key.
    for index in 2...4 {
      guard let again = allWorkoutsItem(app, "Repeat last workout") else {
        XCTFail("Seeded workout \(index): 'Repeat last workout' was not offered")
        return false
      }
      again.tap()
      guard typeAndLogPendingSet(
        app, weight: ["1", "0", "0"], reps: ["8"], loggedCount: 1, usesPrefill: true),
        finishWorkout(app)
      else { return false }
    }

    let start = app.buttons["Start workout"]
    guard start.waitForExistence(timeout: 10) else {
      XCTFail("Seeded workout 5: the start screen did not offer 'Start workout'")
      return false
    }
    start.tap()
    guard addMovement(app, named: "Barbell Back Squat"),
      typeAndLogPendingSet(app, weight: ["1", "0", "0"], reps: ["8"], loggedCount: 1),
      addMovement(app, named: "Conventional Deadlift"),
      typeAndLogPendingSet(app, weight: ["1", "4", "0"], reps: ["1"], loggedCount: 2),
      finishWorkout(app)
    else { return false }
    return true
  }

  // MARK: Progress

  /// The board with a measured row, an estimated row and a "No record in 3 sessions" row, then the
  /// movement's chart and the working behind its estimated max.
  @MainActor
  private func driveProgress(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Progress")
    let rows = app.descendants(matching: .any)
    let stalled = rows.matching(
      NSPredicate(
        format: "label BEGINSWITH 'Barbell Bench Press' AND label CONTAINS 'No record in 3 sessions'")
    ).firstMatch
    let estimated = rows.matching(
      NSPredicate(
        format: "label BEGINSWITH 'Barbell Back Squat' AND label CONTAINS 'Estimated max'")
    ).firstMatch
    let measured = rows.matching(
      NSPredicate(
        format:
          "label BEGINSWITH 'Conventional Deadlift' AND label CONTAINS 'Max \u{00B7} no 6-week comparison' AND NOT (label CONTAINS 'Estimated max')"
      )
    ).firstMatch
    guard stalled.waitForExistence(timeout: 20) else {
      capture(app, "50-progress-board")
      XCTFail("Progress did not draw a Bench Press row that says 'No record in 3 sessions'")
      return
    }
    XCTAssertTrue(estimated.exists, "Progress did not draw an estimated row for the Back Squat")
    XCTAssertTrue(
      measured.exists, "Progress did not draw a measured row ('Max', not 'Estimated max') for the Deadlift")
    capture(app, "50-progress-board")
    audit(app, screen: "progress board")

    // "Worked from" on a row needs a six-week change, which needs a session 5 to 7 weeks before the
    // latest. Every set here is logged today, so none can have one.
    let rowWorking = rows.matching(
      NSPredicate(format: "label BEGINSWITH 'Worked from,' AND label CONTAINS ' change'"))
    if rowWorking.count == 0 {
      note(
        "Progress row 'Worked from': not drawn. A row offers it only with a six-week change, which needs a "
          + "session 5 to 7 weeks before the latest; the app cannot log a set into the past, so a UI test "
          + "cannot make one. The movement chart's own 'Worked from' (the estimated max) is captured instead "
          + "as 52-progress-worked-from.")
    }

    stalled.tap()
    let legend = rows.matching(NSPredicate(format: "label CONTAINS 'latest estimate on'")).firstMatch
    guard legend.waitForExistence(timeout: 15) else {
      capture(app, "51-progress-chart")
      XCTFail("The movement's chart did not draw its estimated-max figure")
      dismissSheets(app)
      return
    }
    capture(app, "51-progress-chart")
    audit(app, screen: "progress chart")
    scrollIntoView(legend, named: "Progress chart legend", in: app, maxSwipes: 4)
    legend.tap()
    guard app.navigationBars["Worked from"].waitForExistence(timeout: 10) else {
      XCTFail("The estimated max's 'Worked from' did not open")
      dismissSheets(app)
      return
    }
    capture(app, "52-progress-worked-from")
    audit(app, screen: "progress worked from")
    tapDone(app, in: "Worked from")
    dismissSheets(app)

    // Scrolled to its end, the last row's certainty phrase must sit clear of the floating tab bar.
    openTab(app, "Progress")
    for _ in 0..<5 { app.swipeUp() }
    capture(app, "50b-progress-board-end")
    let lastCertainty = app.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS 'High confidence'")
    ).firstMatch
    let tabBar = app.tabBars.firstMatch
    if lastCertainty.exists, tabBar.exists {
      XCTAssertLessThanOrEqual(
        lastCertainty.frame.maxY, tabBar.frame.minY + 1,
        "The last Progress row's certainty phrase is still under the tab bar at the end of the list")
    } else {
      XCTFail("Progress's end-of-list check could not find the Deadlift row's certainty phrase or the tab bar")
    }
  }

  // MARK: Muscle history

  /// The paid sheet, unlocked because the simulator is a development build, then one account.
  @MainActor
  private func driveMuscleHistory(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Volume")
    let open = app.buttons["Muscle history"]
    guard open.waitForExistence(timeout: 20) else {
      capture(app, "53-muscle-history")
      XCTFail("Volume did not offer 'Muscle history' with a week of logged sets behind it")
      return
    }
    open.tap()
    let working = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Worked from,' AND label ENDSWITH 'last four weeks'")
    ).firstMatch
    if !working.waitForExistence(timeout: 20) {
      // The first opening is the assertion: a lifter meets the sheet once, cold, and a spinner that
      // never resolves is the defect. Runs 46162292237 and 46171610969 both stalled here.
      capture(app, "53-muscle-history-stalled")
      XCTFail(
        "Muscle history stayed on 'Reading your history…' for 20 seconds on its first opening, with "
          + "five finished workouts behind it")
      note("Muscle history: the first opening stalled on 'Reading your history…' (53-muscle-history-stalled).")
      // DIAGNOSTIC ONLY, not a pass. Close the sheet and open it again, so the run says whether the
      // stall is the first opening alone, and so the captures after it can still be taken. The test
      // has already failed above and stays failed whatever the second opening does.
      tapDone(app, in: "Muscle history")
      _ = waitUntilGone(app.navigationBars["Muscle history"])
      guard open.waitForExistence(timeout: 10) else {
        note("Muscle history diagnostic: Volume lost 'Muscle history' after the sheet closed.")
        return
      }
      open.tap()
      guard working.waitForExistence(timeout: 20) else {
        capture(app, "53b-muscle-history-stalled-again")
        note("Muscle history diagnostic: the second opening stalled too (53b-muscle-history-stalled-again).")
        dismissSheets(app)
        return
      }
      note("Muscle history diagnostic: the second opening drew; only the first stalled.")
    }
    capture(app, "53-muscle-history")
    audit(app, screen: "muscle history")
    // The row's figure line says the earlier window held none; the sentence under it must not say it again.
    XCTAssertFalse(
      app.staticTexts.matching(NSPredicate(format: "label == 'None in the 4 weeks before.'")).firstMatch.exists,
      "A muscle with sets now and none before must not repeat 'None in the 4 weeks before.' under its figure")
    scrollIntoView(working, named: "Worked from, last four weeks", in: app, maxSwipes: 6)
    // The two links to the working are either side by side on one line each or stacked: never one of them
    // wrapped to two lines beside the other.
    let lifetimeWorking = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Worked from,' AND label ENDSWITH 'lifetime'")
    ).firstMatch
    if lifetimeWorking.exists {
      XCTAssertEqual(
        working.frame.height, lifetimeWorking.frame.height, accuracy: 1,
        "'Worked from: lifetime' wrapped beside a one-line 'Worked from: last 4 weeks'")
    } else {
      XCTFail("A muscle row offered 'Worked from' for four weeks but not for its lifetime")
    }
    capture(app, "53c-muscle-history-link-row")
    working.tap()
    guard app.navigationBars["Worked from"].waitForExistence(timeout: 10) else {
      XCTFail("Muscle history's 'Worked from' did not open")
      dismissSheets(app)
      return
    }
    capture(app, "54-muscle-history-worked-from")
    audit(app, screen: "muscle history worked from")
    tapDone(app, in: "Worked from")
    tapDone(app, in: "Muscle history")
    XCTAssertTrue(
      waitUntilGone(app.navigationBars["Muscle history"]), "Done closes Muscle history")
  }

  // MARK: Library

  /// The Library from Train: the grouped list, and the editor its plus opens.
  @MainActor
  private func driveLibrary(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Train")
    let library = app.buttons["Library"]
    guard library.waitForExistence(timeout: 10) else {
      XCTFail("Train did not offer 'Library'")
      return
    }
    library.tap()
    let newMovement = app.buttons["New movement"]
    guard newMovement.waitForExistence(timeout: 15) else {
      capture(app, "55-library")
      XCTFail("The Library did not open with its 'New movement' control")
      return
    }
    capture(app, "55-library")
    audit(app, screen: "library")
    newMovement.tap()
    let cancel = app.buttons["Cancel"]
    guard cancel.waitForExistence(timeout: 10) else {
      capture(app, "56-library-movement-editor")
      XCTFail("'New movement' did not open the movement editor")
      return
    }
    capture(app, "56-library-movement-editor")
    audit(app, screen: "movement editor")
    cancel.tap()
    XCTAssertTrue(waitUntilGone(cancel), "Cancel closes the movement editor")
    // The Library is pushed onto Train, so its bar's first button is the way back.
    let back = app.navigationBars["Library"].buttons.element(boundBy: 0)
    if back.exists { back.tap() }
    XCTAssertTrue(
      app.buttons["Start workout"].waitForExistence(timeout: 10), "Back returns to the start screen")
  }

  // MARK: History month jump and the receipt

  /// History's month jump, then the newest workout's receipt: correcting mode, one set corrected
  /// through the keypad, and the remove-a-set confirmation, which is cancelled so nothing is lost.
  @MainActor
  private func driveHistoryAndReceipt(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "History")

    let jump = app.buttons["Jump to a month"]
    if jump.waitForExistence(timeout: 15) {
      jump.tap()
      if app.navigationBars["Jump to a month"].waitForExistence(timeout: 10) {
        capture(app, "76-history-month-jump")
        audit(app, screen: "history month jump")
        let cancelJump = app.buttons["Cancel"]
        if cancelJump.waitForExistence(timeout: 5) {
          cancelJump.tap()
        } else {
          XCTFail("The month jump offered no Cancel")
        }
        XCTAssertTrue(
          waitUntilGone(app.navigationBars["Jump to a month"]), "Cancel closes the month jump")
      } else {
        XCTFail("The calendar button did not open the month jump")
        dismissSheets(app)
      }
    } else {
      XCTFail("History did not offer 'Jump to a month'")
    }

    let row = app.buttons.matching(NSPredicate(format: "label CONTAINS ' volume'")).firstMatch
    guard row.waitForExistence(timeout: 15) else {
      XCTFail("History did not list the seeded workouts")
      return
    }
    row.tap()
    let corrections = app.buttons["Correct"]
    guard corrections.waitForExistence(timeout: 15) else {
      XCTFail("The receipt did not open with its 'Correct' menu")
      dismissSheets(app)
      return
    }
    corrections.tap()
    let correctASet = app.buttons["Correct a set"]
    guard correctASet.waitForExistence(timeout: 5) else {
      XCTFail("The 'Correct' menu did not offer 'Correct a set'")
      dismissSheets(app)
      return
    }
    correctASet.tap()
    let pencil = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Correct set,'")).firstMatch
    guard pencil.waitForExistence(timeout: 10) else {
      XCTFail("Correcting mode did not put a pencil beside any set")
      dismissSheets(app)
      return
    }
    capture(app, "57-receipt-correcting")
    audit(app, screen: "receipt correcting")

    pencil.tap()
    let next = app.buttons["Next"]
    guard next.waitForExistence(timeout: 10) else {
      XCTFail("The pencil did not open the set correction sheet")
      dismissSheets(app)
      return
    }
    XCTAssertFalse(
      app.keyboards.firstMatch.exists, "The correction sheet's keypad is the logger's own; no system keyboard.")
    for key in ["1", "0", "5"] { app.buttons[key].tap() }
    capture(app, "58-receipt-correction-keypad")
    audit(app, screen: "receipt correction keypad")
    next.tap()
    let save = app.buttons["Save correction"]
    guard save.waitForExistence(timeout: 5) else {
      XCTFail("'Next' did not move the correction keypad to the reps with 'Save correction'")
      dismissSheets(app)
      return
    }
    save.tap()
    XCTAssertTrue(waitUntilGone(save, timeout: 10), "Saving the correction closes the sheet")
    let corrected = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH 'Correct set,' AND label CONTAINS '105'")
    ).firstMatch
    XCTAssertTrue(
      corrected.waitForExistence(timeout: 10), "The receipt must show the corrected weight, 105")
    capture(app, "59-receipt-corrected")

    // Removing is the other mode; the menu switches to it, and the confirmation is read, not taken.
    guard app.buttons["Correct"].waitForExistence(timeout: 5) else {
      XCTFail("The receipt lost its 'Correct' menu after a correction")
      dismissSheets(app)
      return
    }
    app.buttons["Correct"].tap()
    let removeASet = app.buttons["Remove a set"]
    guard removeASet.waitForExistence(timeout: 5) else {
      XCTFail("The 'Correct' menu did not offer 'Remove a set'")
      dismissSheets(app)
      return
    }
    removeASet.tap()
    let minus = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete set,'")).firstMatch
    guard minus.waitForExistence(timeout: 10) else {
      XCTFail("Removing mode did not put a minus beside any set")
      dismissSheets(app)
      return
    }
    minus.tap()
    let confirmDelete = app.buttons["Delete set"]
    guard confirmDelete.waitForExistence(timeout: 5) else {
      XCTFail("The minus did not ask 'Delete this set?'")
      dismissSheets(app)
      return
    }
    capture(app, "59b-receipt-remove-confirm")
    // The confirmation is an alert, so Cancel is in the accessibility tree. As a confirmation dialog
    // inside this sheet it was a popover with no Cancel row (run 46162292237, 59b).
    let cancelDelete = app.buttons["Cancel"]
    guard cancelDelete.waitForExistence(timeout: 5) else {
      XCTFail("'Delete this set?' offered no Cancel")
      return
    }
    cancelDelete.tap()
    XCTAssertTrue(waitUntilGone(confirmDelete), "Cancel closes the confirmation")
    XCTAssertTrue(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete set,'")).firstMatch.exists,
      "Cancelling must leave the set where it was")

    // The first Done ends the mode. The workout's own deletion is read next, from the bottom of the
    // receipt, and cancelled: it is the same kind of confirmation as the set's.
    tapDone(app, in: "Workout receipt")
    let deleteWorkout = app.buttons["Delete workout"]
    if scrollUntilHittable(deleteWorkout, in: app, maxSwipes: 8) {
      deleteWorkout.tap()
      let cancelWorkout = app.buttons["Cancel"]
      if cancelWorkout.waitForExistence(timeout: 5) {
        capture(app, "59c-receipt-delete-workout-confirm")
        cancelWorkout.tap()
        XCTAssertTrue(waitUntilGone(cancelWorkout), "Cancel closes the confirmation")
      } else {
        capture(app, "59c-receipt-delete-workout-confirm")
        XCTFail("'Delete this workout?' offered no Cancel")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.6)).tap()
      }
    } else {
      XCTFail("The receipt did not offer 'Delete workout'")
    }
    // The second Done closes the receipt.
    tapDone(app, in: "Workout receipt")
    XCTAssertTrue(
      waitUntilGone(app.navigationBars["Workout receipt"]), "Done closes the receipt")

    // A workout's deletion from its card's long-press menu: an alert, with a Cancel that leaves the card.
    let card = app.buttons.matching(NSPredicate(format: "label CONTAINS ' volume'")).firstMatch
    guard card.waitForExistence(timeout: 10) else {
      XCTFail("History did not list a workout after its receipt closed")
      return
    }
    let deleteItem = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete workout'")).firstMatch
    longPressForMenu(card, items: [deleteItem], dx: 0.5)
    if deleteItem.waitForExistence(timeout: 5) {
      deleteItem.tap()
      if cancelAlert(
        app, titledPrefix: "Delete this workout?", captureAs: "59d-history-delete-confirm")
      {
        XCTAssertTrue(card.exists, "Cancel must leave the workout in History")
      }
    } else {
      XCTFail("A long press on a History card did not offer 'Delete workout'")
    }
  }

  // MARK: Settings, data transfer

  /// The export options, one export made, and the import section. The import preview needs a file
  /// chosen in the system's Files picker; see the notes written below for why that is not driven.
  @MainActor
  private func driveSettingsData(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Train")
    let settings = app.buttons["Settings"]
    guard settings.waitForExistence(timeout: 10) else {
      XCTFail("Train did not offer Settings")
      return
    }
    settings.tap()
    guard app.buttons["Done"].waitForExistence(timeout: 10) else {
      XCTFail("Settings did not open")
      return
    }
    let exportCSV = app.buttons["Export CSV"]
    guard scrollUntilHittable(exportCSV, in: app, maxSwipes: 10) else {
      capture(app, "77-settings-data-export")
      XCTFail("Settings' data transfer section did not offer 'Export CSV'")
      dismissSheets(app)
      return
    }
    capture(app, "77-settings-data-export")
    audit(app, screen: "settings data export")
    exportCSV.tap()
    let shareLink = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Save or share'")
    ).firstMatch
    if shareLink.waitForExistence(timeout: 20) {
      if !shareLink.isHittable { _ = scrollUntilHittable(shareLink, in: app, maxSwipes: 3) }
      capture(app, "78-settings-data-export-ready")
    } else {
      capture(app, "78-settings-data-export-ready")
      XCTFail("'Export CSV' did not produce a file to save or share")
    }

    let choose = app.buttons["Choose workout file"]
    guard scrollUntilHittable(choose, in: app, maxSwipes: 8) else {
      XCTFail("Settings did not offer 'Choose workout file'")
      dismissSheets(app)
      return
    }
    capture(app, "79-settings-data-import")
    audit(app, screen: "settings data import")
    // Opening the picker is as far as a test can go: it is the system's, out of process, and the
    // simulator's Files holds no workout CSV that a test could put there.
    choose.tap()
    let pickerCancel = app.buttons["Cancel"]
    // Whether the picker was seen, cancelled and is gone. Anything less leaves it unaccounted for:
    // it is out of process and can present later than any look the test takes at it.
    var pickerClosed = false
    if pickerCancel.waitForExistence(timeout: 8) {
      capture(app, "79b-settings-file-picker")
      pickerCancel.tap()
      pickerClosed = waitUntilGone(pickerCancel)
      note(
        "Data transfer import preview: not driven. 'Choose workout file' opens the system's Files picker "
          + "(captured as 79b-settings-file-picker), and the simulator's Files holds no workout CSV; a UI "
          + "test cannot create a file there, and the picker is out of process, so no fixture could be "
          + "selected and the preview, its duplicate state, the commit and the undo stay undriven.")
    } else {
      note(
        "Data transfer import preview: not driven. 'Choose workout file' did not put a picker with a "
          + "Cancel control in front of the test within 8 seconds, so no fixture could be selected.")
    }
    note(
      "'Undo last import?': its Cancel row is not asserted. The alert is only raised after an import has "
        + "been committed, which needs a file chosen in the Files picker (see above). It is the same alert "
        + "shape as the six that are asserted.")
    // Run 46541098495: the picker had not appeared inside the 8 seconds above, so nothing was
    // cancelled, `dismissSheets` (which can only reach the app's own Done and Cancel) closed nothing,
    // and the picker arrived afterwards over the Train screen: 'Start workout' was there, in plain
    // view in the frame, and not hittable. A picker the test did not see and close is not left for
    // the next section to inherit. Ending the app ends the picker with it, and a later presentation
    // has no host to arrive over; the store is kept, so the sections after this one read the same
    // history they would have.
    if !pickerClosed {
      relaunchToClosePicker(app)
      return
    }
    dismissSheets(app)
  }

  // MARK: Live rest

  /// A rest started from the card, the running bar, the next-rest chooser, pause and resume, and,
  /// where the simulator denies alarms, the issue banner and its details sheet at an accessibility
  /// size, where the banner becomes one control that opens them.
  @MainActor
  private func driveLiveRest(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Train")
    let start = app.buttons["Start workout"]
    guard start.waitForExistence(timeout: 10) else {
      XCTFail("Rest: the start screen did not offer 'Start workout'")
      return
    }
    guard tapUnobstructed(start, named: "Start workout", in: app) else { return }
    guard addMovement(app, named: "Barbell Bench Press") else { return }

    // No rest has been chosen for this movement, so the card offers a menu of lengths, not a
    // one-tap rest. Three minutes, so the rest is still running after the relaunch below.
    let startRest = app.buttons["Start rest"]
    guard startRest.waitForExistence(timeout: 10) else {
      XCTFail("Rest: the card did not offer 'Start rest'")
      return
    }
    startRest.tap()
    let threeMinutes = app.buttons["3 minutes"]
    guard threeMinutes.waitForExistence(timeout: 5) else {
      XCTFail("Rest: the 'Start rest' menu did not offer 3 minutes")
      return
    }
    threeMinutes.tap()
    answerAlarmPermission(app)

    let resting = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Resting,'")
    ).firstMatch
    guard resting.waitForExistence(timeout: 10) else {
      capture(app, "70-rest-running")
      XCTFail("Rest: choosing 3 minutes did not start the rest bar")
      return
    }
    capture(app, "70-rest-running")
    audit(app, screen: "rest running")
    // Started from the card before any set was logged, so the rest names the movement and no set, and
    // does not say it came "after" one.
    XCTAssertTrue(
      resting.label.contains("for Barbell Bench Press"),
      "A rest before any set names the movement: \(resting.label)")
    XCTAssertFalse(
      resting.label.lowercased().contains("set") || resting.label.contains("after"),
      "A rest before any set must not name a set: \(resting.label)")

    let nextRest = app.buttons["Next rest, 3 minutes"]
    if nextRest.waitForExistence(timeout: 5) {
      nextRest.tap()
      let twoMinutes = app.buttons["2 minutes"]
      if twoMinutes.waitForExistence(timeout: 5) {
        capture(app, "71-rest-chooser")
        twoMinutes.tap()
        XCTAssertTrue(
          app.buttons["Next rest, 2 minutes"].waitForExistence(timeout: 5),
          "Choosing 2 minutes must become the next rest")
      } else {
        XCTFail("Rest: the next-rest row did not open the lengths")
      }
    } else {
      XCTFail("Rest: the bar did not offer 'Next rest, 3 minutes'")
    }

    let pause = app.buttons["Pause rest"]
    if pause.waitForExistence(timeout: 5) {
      pause.tap()
      let resume = app.buttons["Resume rest"]
      if resume.waitForExistence(timeout: 5) {
        capture(app, "72-rest-paused")
        resume.tap()
        XCTAssertTrue(
          app.buttons["Pause rest"].waitForExistence(timeout: 5), "Resume must run the rest again")
      } else {
        XCTFail("Rest: Pause did not become Resume")
      }
    } else {
      XCTFail("Rest: the bar did not offer 'Pause rest'")
    }

    let issueText = app.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS 'Rest alerts are off'")
    ).firstMatch
    guard issueText.waitForExistence(timeout: 5) else {
      note(
        "Rest issue banner and details sheet: not forced. The simulator answered the rest start without "
          + "denying alarms (no permission prompt was denied and no 'Rest alerts are off' banner drew), so "
          + "there was no issue to open.")
      return
    }
    capture(app, "73-rest-issue-banner")
    // At the default size the caveat is one control, not a banner and a button pinning the top of the
    // live session: it must stay a small part of the screen and leave the movement header readable.
    let defaultIssue = app.buttons.matching(
      NSPredicate(format: "label CONTAINS 'Rest alerts are off'")
    ).firstMatch
    if defaultIssue.exists {
      XCTAssertLessThan(
        defaultIssue.frame.height, app.frame.height * 0.1,
        "The denied-alarms caveat still takes too much of the top of the live session")
      XCTAssertTrue(
        app.buttons["Barbell Bench Press options"].isHittable,
        "The movement header is still clipped under the denied-alarms caveat")
      defaultIssue.tap()
      if app.navigationBars["Rest timer"].waitForExistence(timeout: 10) {
        capture(app, "73b-rest-issue-details-default")
        XCTAssertTrue(
          app.buttons["Open Settings"].exists, "The details must still offer 'Open Settings'")
        tapDone(app, in: "Rest timer")
        XCTAssertTrue(waitUntilGone(app.navigationBars["Rest timer"]))
      } else {
        XCTFail("Rest: the compact issue control did not open its details at the default size")
      }
    } else {
      XCTFail("Rest: the denied-alarms caveat was not one control at the default size")
    }

    // At an accessibility size the banner is one control that opens the same words in a sheet. The
    // rest is stored as an absolute deadline, so it is still running after the relaunch.
    app.terminate()
    launch(app, keepsStore: true, contentSize: "UICTContentSizeCategoryAccessibilityXL")
    let compact = app.buttons.matching(
      NSPredicate(format: "label CONTAINS 'Rest alerts are off'")
    ).firstMatch
    guard compact.waitForExistence(timeout: 30) else {
      capture(app, "74-rest-issue-compact-ax")
      XCTFail("Rest: at an accessibility size the issue did not draw as one control after a relaunch")
      return
    }
    capture(app, "74-rest-issue-compact-ax")
    compact.tap()
    guard app.navigationBars["Rest timer"].waitForExistence(timeout: 10) else {
      XCTFail("Rest: the compact issue control did not open the 'Rest timer' details sheet")
      return
    }
    capture(app, "75-rest-issue-details")
    audit(app, screen: "rest issue details (accessibility size)")
    tapDone(app, in: "Rest timer")
    XCTAssertTrue(waitUntilGone(app.navigationBars["Rest timer"]), "Done closes the rest details")
  }

  // MARK: - Coverage wave 2

  /// The screens wave 1 left with no real-app capture, in the order the audit lists them: the launch
  /// and its failure screen, the saved-workout editor, the movement editor, the machine archive,
  /// Settings' equipment list, the methodology, certainty and "Worked from" sheets, and the receipt's
  /// "Save as workout" naming.
  ///
  /// Everything is made through the real screens, as in wave 1. The startup failure is forced by
  /// launching a DEBUG build over a file that is not a database (`HARDSET_STORE=corrupt`), because no
  /// healthy simulator reaches it. The history the sheets read is two Bench Press workouts, the second
  /// 5 lb heavier, so Volume, Progress, the chart and the receipt each have something to explain and
  /// the receipt has a gain and a record.
  ///
  /// Captures are numbered by area: 100s launch, 110s saved-workout editor, 120s movement editor, 130s
  /// machine archive, 140s equipment, 150s the sheets, 170s receipt naming. What cannot be driven is
  /// written to `coverage-wave2-notes.txt` beside them. Each segment that cannot reach its screen fails
  /// with what it was looking for and goes on, so one missing control does not hide the captures after.
  @MainActor
  func testCoverageWaveTwoScreensDark() throws {
    continueAfterFailure = true
    let app = XCUIApplication()
    defer {
      writeAuditReport(named: "accessibility-audit-coverage-wave2")
      writeCoverageNotes(named: "coverage-wave2-notes")
    }
    noteWaveTwoLimits()

    driveStartup(app)
    guard waitForStartScreen(app) else { return }
    driveNewSavedWorkoutEditor(app)
    driveMovementEditor(app)
    driveEquipmentAndSettingsSheets(app)
    guard seedWaveTwoHistory(app) else { return }
    driveVolumeSheets(app)
    driveProgressSheets(app)
    driveTrainSheet(app)
    driveReceiptAndSaveAsWorkout(app)
    driveSavedWorkoutEdit(app)
  }

  /// What is true of every run, said once. The states that depend on what the app drew are noted by
  /// the segment that looked for them.
  @MainActor
  private func noteWaveTwoLimits() {
    note(
      "Already captured elsewhere and not repeated here: the saved workout's delete confirmation "
        + "(85-saved-workout-delete-confirm, testSavedWorkoutDeleteCancelDark), the remove-gym confirmation "
        + "(23-gym-remove-confirm, testGymPickerDark) and the machine picker's remove-machine confirmation "
        + "(84-machine-remove-confirm, testSessionSheetsDark). The blank-name movement editor is "
        + "56-library-movement-editor; wave 2 asserts its Save is disabled and captures the states after it.")
    note(
      "Saved-workout editor save error ('Could not save this workout'): not reachable. Save is disabled "
        + "until the workout has a name and a movement, and says which is missing, so a blank name never "
        + "reaches the store. Wave 2 captures the new editor with Save disabled.")
    note(
      "Receipt correction sheet discard: no discard confirmation exists. Cancel closes the sheet at once and "
        + "only a swipe is blocked while figures are unsaved, so there is no discard/continue alert to "
        + "capture. The discard/continue path that does exist is the 'Save as workout' naming sheet: Cancel "
        + "leaves no editor, Continue opens one, and both are driven.")
    note(
      "Imported-movement editor variant ('Imported movement', fixed name): not driven. A movement is "
        + "imported only by a workout import, which needs a file chosen in the system's Files picker; that "
        + "picker is out of process and the simulator's Files holds no workout CSV (see coverage-wave1-notes).")
    note(
      "Startup failure screen's 'Share error details': drawn and asserted, not tapped. It opens the "
        + "system share sheet, which is out of process.")
    note(
      "Certainty disclosures on the live session (the record notice and a movement card's badge): not "
        + "driven in wave 2. Volume's, Progress's and the receipt's are, and all share CertaintyBadge.")
  }

  // MARK: Launch

  /// The failure screen first, forced, then the opening line of a normal launch. The opening line is
  /// on screen for as long as the database takes to open and migrate, which is brief, so it is taken
  /// with no settle delay and noted when the launch was already past it.
  @MainActor
  private func driveStartup(_ app: XCUIApplication) {
    launch(app, corruptsStore: true)
    let retry = app.buttons["Try again"]
    if retry.waitForExistence(timeout: 30) {
      let failure = app.descendants(matching: .any).matching(
        NSPredicate(format: "label BEGINSWITH 'Could not open Hardset'")
      ).firstMatch
      XCTAssertTrue(failure.exists, "The startup failure screen did not say 'Could not open Hardset'")
      XCTAssertTrue(
        app.descendants(matching: .any).matching(
          NSPredicate(format: "label CONTAINS 'Share error details'")
        ).firstMatch.exists,
        "The startup failure screen did not offer 'Share error details'")
      XCTAssertFalse(
        app.buttons["Start workout"].exists, "A database that will not open must not show the workout UI")
      capture(app, "101-launch-failure")
      audit(app, screen: "startup failure")
      // A retry over the same file fails the same way: the screen must come back, not hang or fall
      // through to the app.
      retry.tap()
      XCTAssertFalse(
        app.buttons["Start workout"].waitForExistence(timeout: 4),
        "'Try again' over a database that still will not open must not reach the workout UI")
      XCTAssertTrue(
        retry.waitForExistence(timeout: 15), "The failure screen did not return after 'Try again'")
      capture(app, "102-launch-failure-after-retry")
    } else {
      capture(app, "101-launch-failure-not-reached")
      XCTFail("A launch over a file that is not a database did not reach the startup failure screen")
      note(
        "Startup failure screen: not reached. The app was launched with HARDSET_STORE=corrupt, which "
          + "writes 4 KB of filler at the database path, and 'Try again' did not appear in 30 seconds "
          + "(101-launch-failure-not-reached shows what did).")
    }

    app.terminate()
    launch(app)
    let opening = app.staticTexts["Opening your workouts\u{2026}"]
    if opening.exists {
      capture(app, "100-launch-opening", settle: 0)
    } else {
      note(
        "Launch opening line ('Opening your workouts…'): not caught. By the time the test could look, "
          + "the database had opened and the start screen was up, so the line, which has no minimum "
          + "duration by design, was already gone. The start screen it gives way to is 01-start.")
    }
  }

  // MARK: Saved-workout editor, new

  /// The editor a new saved workout opens: empty, with Save disabled and the reason under it.
  @MainActor
  private func driveNewSavedWorkoutEditor(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Train")
    guard openAllWorkouts(app) else { return }
    let newSaved = app.buttons["New saved workout"]
    guard newSaved.waitForExistence(timeout: 5) else {
      XCTFail("Train's 'All workouts' did not offer 'New saved workout'")
      return
    }
    newSaved.tap()
    guard app.navigationBars["New saved workout"].waitForExistence(timeout: 10),
      app.textFields.firstMatch.waitForExistence(timeout: 5)
    else {
      XCTFail("'New saved workout' did not open the editor")
      dismissSheets(app)
      return
    }
    let save = app.buttons["Save workout"]
    XCTAssertTrue(save.exists, "The new editor did not draw 'Save workout'")
    XCTAssertFalse(save.isEnabled, "'Save workout' must wait for a name and a movement")
    XCTAssertTrue(
      app.staticTexts["Name the workout."].exists,
      "The new editor did not say what is missing under the disabled Save")
    capture(app, "110-saved-workout-editor-new")
    audit(app, screen: "saved workout editor, new")
    let cancel = app.buttons["Cancel"]
    if cancel.exists {
      cancel.tap()
      XCTAssertTrue(waitUntilGone(cancel), "Cancel closes the empty editor")
    } else {
      XCTFail("The new editor offered no Cancel")
    }
  }

  // MARK: Movement editor

  /// A movement of the lifter's own, made from the Library: name, body part, the muscle the part asks
  /// for, a secondary and the equipment, then saved. Saving the same name again is the one save error
  /// the editor can reach (a blank name never enables Save). The saved movement is opened again to
  /// retag it.
  @MainActor
  private func driveMovementEditor(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Train")
    let library = app.buttons["Library"]
    guard library.waitForExistence(timeout: 10) else {
      XCTFail("Train did not offer 'Library'")
      return
    }
    library.tap()
    let newMovement = app.buttons["New movement"]
    guard newMovement.waitForExistence(timeout: 15) else {
      XCTFail("The Library did not open with its 'New movement' control")
      return
    }

    newMovement.tap()
    let cancel = app.buttons["Cancel"]
    guard cancel.waitForExistence(timeout: 10) else {
      XCTFail("'New movement' did not open the movement editor")
      return
    }
    // The blank state is 56-library-movement-editor; here only its rule is held: no name, no Save.
    let save = app.buttons["Save"]
    XCTAssertTrue(save.exists, "The movement editor did not draw Save")
    XCTAssertFalse(save.isEnabled, "Save must wait for a name and a muscle")
    typeMovementName(app, "Wave Curl")
    tapScrolling(app.buttons["Arms"], app, "The 'Arms' body-part chip")
    XCTAssertTrue(
      app.staticTexts["Choose which muscle it trains most."].waitForExistence(timeout: 5),
      "With Arms chosen and no muscle, the editor must say which muscle is missing")
    capture(app, "120-movement-editor-needs-muscle")
    audit(app, screen: "movement editor, needs a muscle")
    tapScrolling(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Biceps'")).firstMatch, app,
      "The 'Biceps' muscle row")
    tapScrolling(app.buttons["Choose muscles"], app, "'Choose muscles'")
    tapScrolling(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Upper back'")).firstMatch, app,
      "The 'Upper back' secondary chip")
    tapScrolling(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cable'")).firstMatch, app,
      "The 'Cable' equipment chip")
    XCTAssertTrue(save.isEnabled, "With a name and a muscle, Save must be enabled")
    capture(app, "121-movement-editor-filled")
    audit(app, screen: "movement editor, filled")
    guard tapScrolling(save, app, "'Save' on the movement editor") else {
      dismissSheets(app)
      return
    }
    XCTAssertTrue(waitUntilGone(cancel, timeout: 10), "Saving a movement closes the editor")

    // The same name again: the store refuses it, and the editor stays up with everything typed.
    newMovement.tap()
    guard cancel.waitForExistence(timeout: 10) else {
      XCTFail("'New movement' did not open the movement editor a second time")
      return
    }
    typeMovementName(app, "Wave Curl")
    tapScrolling(app.buttons["Arms"], app, "The 'Arms' body-part chip")
    tapScrolling(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Biceps'")).firstMatch, app,
      "The 'Biceps' muscle row")
    if tapScrolling(save, app, "'Save' on the duplicate movement") {
      cancelAlert(
        app, titledPrefix: "Could not save this movement", cancelLabel: "OK",
        captureAs: "122-movement-editor-save-error")
      XCTAssertTrue(cancel.exists, "A refused save must leave the editor up with what was typed")
    }
    if cancel.exists {
      cancel.tap()
      XCTAssertTrue(waitUntilGone(cancel), "Cancel closes the movement editor")
    }

    // Retag: the saved movement opens the same editor on what it says.
    let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Wave Curl'")).firstMatch
    if scrollUntilHittable(row, in: app, maxSwipes: 14) {
      row.tap()
      if cancel.waitForExistence(timeout: 10) {
        XCTAssertTrue(
          app.navigationBars["Movement"].exists, "A lifter's own movement opens the editor titled 'Movement'")
        capture(app, "123-movement-editor-retag")
        audit(app, screen: "movement editor, retag")
        cancel.tap()
        XCTAssertTrue(waitUntilGone(cancel), "Cancel closes the retag editor")
      } else {
        XCTFail("A saved custom movement did not open its editor")
      }
    } else {
      XCTFail("The Library did not list the movement just made, 'Wave Curl'")
    }
    let back = app.navigationBars["Library"].buttons.element(boundBy: 0)
    if back.exists { back.tap() }
    XCTAssertTrue(
      app.buttons["Start workout"].waitForExistence(timeout: 10), "Back returns to the start screen")
  }

  /// Types a name into the movement editor's field and puts the keyboard away, so the chips below it
  /// are reachable and the capture is of the editor.
  @MainActor
  private func typeMovementName(_ app: XCUIApplication, _ name: String) {
    let field = app.textFields.firstMatch
    guard field.waitForExistence(timeout: 5) else {
      XCTFail("The movement editor offered no name field")
      return
    }
    field.tap()
    field.typeText(name)
    hideKeyboard(app)
  }

  // MARK: Machine archive, equipment and the settings sheets

  /// A machine added from the machine picker of a live workout, then, from Settings, the gyms and
  /// machines list: its rename sheets, a machine renamed, and the machine removed through the
  /// confirmation, which is what archives it. The same Settings visit then opens the two methodology
  /// rows.
  @MainActor
  private func driveEquipmentAndSettingsSheets(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Train")
    guard addWaveMachine(app) else { return }

    let settings = app.buttons["Settings"]
    guard settings.waitForExistence(timeout: 10) else {
      XCTFail("Train did not offer Settings")
      return
    }
    settings.tap()
    guard app.navigationBars["Settings"].waitForExistence(timeout: 10) else {
      XCTFail("Settings did not open")
      return
    }
    let manage = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Rename or remove'")).firstMatch
    if tapScrolling(manage, app, "Settings' 'Rename or remove'") {
      driveEquipmentList(app)
      // However far the list segment got, the methodology rows are on Settings itself.
      let listBar = app.navigationBars["Gyms and machines"]
      if listBar.exists { listBar.buttons.element(boundBy: 0).tap() }
      _ = waitUntilGone(listBar)
    }
    driveSettingsMethodology(app)
    dismissSheets(app)
  }

  /// A workout with a gym and a machine, then discarded: the equipment is what is wanted, not the
  /// workout. The gym and the machine are named from inside the live workout's own pickers, as
  /// `testSessionSheetsDark` does.
  @MainActor
  private func addWaveMachine(_ app: XCUIApplication) -> Bool {
    let start = app.buttons["Start workout"]
    guard start.waitForExistence(timeout: 10) else {
      XCTFail("Equipment: the start screen did not offer 'Start workout'")
      return false
    }
    start.tap()
    let setGym = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Set gym'")).firstMatch
    guard setGym.waitForExistence(timeout: 10) else {
      XCTFail("Equipment: a workout with no gym did not offer 'Set gym'")
      return false
    }
    setGym.tap()
    let addGym = app.buttons["Add a gym"]
    guard addGym.waitForExistence(timeout: 10) else {
      XCTFail("Equipment: the gym picker did not open")
      return false
    }
    addGym.tap()
    let gymName = app.textFields.firstMatch
    guard gymName.waitForExistence(timeout: 5) else {
      XCTFail("Equipment: 'Add a gym' did not open its name sheet")
      return false
    }
    gymName.typeText("Wave Gym")
    app.buttons["Add"].tap()
    guard app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Wave Gym'")).firstMatch
      .waitForExistence(timeout: 10)
    else {
      XCTFail("Equipment: the new gym was not set on the workout")
      return false
    }
    guard addMovement(app, named: "Chest Press") else { return false }
    let chooseMachine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose machine'"))
      .firstMatch
    guard chooseMachine.waitForExistence(timeout: 10) else {
      XCTFail("Equipment: with a gym set, the card did not offer a machine")
      return false
    }
    chooseMachine.tap()
    let addMachine = app.buttons["Add a machine"]
    guard addMachine.waitForExistence(timeout: 10) else {
      XCTFail("Equipment: the machine picker did not open")
      return false
    }
    addMachine.tap()
    let machineName = app.textFields.firstMatch
    guard machineName.waitForExistence(timeout: 5) else {
      XCTFail("Equipment: 'Add a machine' did not open its name sheet")
      return false
    }
    machineName.typeText("Wave Press")
    app.buttons["Add"].tap()
    let chip = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH 'Wave Press' AND label ENDSWITH 'Change machine.'")
    ).firstMatch
    guard chip.waitForExistence(timeout: 10) else {
      XCTFail("Equipment: the new machine was not chosen on the card")
      return false
    }
    XCTAssertTrue(waitUntilGone(addMachine), "The machine picker closed with the name sheet")

    let workoutMenu = app.buttons["Workout options"]
    guard workoutMenu.waitForExistence(timeout: 5) else {
      XCTFail("Equipment: the live workout offered no 'Workout options'")
      return false
    }
    workoutMenu.tap()
    let discard = app.buttons["Discard workout"].firstMatch
    guard discard.waitForExistence(timeout: 5) else {
      XCTFail("Equipment: 'Workout options' offered no 'Discard workout'")
      return false
    }
    discard.tap()
    let question = app.alerts.matching(NSPredicate(format: "label BEGINSWITH 'Discard this workout?'"))
      .firstMatch
    guard question.waitForExistence(timeout: 5), question.buttons["Discard workout"].exists else {
      XCTFail("Equipment: 'Discard workout' did not ask for confirmation")
      return false
    }
    question.buttons["Discard workout"].tap()
    guard app.buttons["Start workout"].waitForExistence(timeout: 10) else {
      XCTFail("Equipment: discarding the workout did not return to the start screen")
      return false
    }
    return true
  }

  /// The gyms and machines list, with the gym's rename sheet cancelled, the machine renamed, and the
  /// machine removed through its confirmation.
  @MainActor
  private func driveEquipmentList(_ app: XCUIApplication) {
    let renameMachine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rename Wave Press'"))
      .firstMatch
    guard renameMachine.waitForExistence(timeout: 15) else {
      capture(app, "140-equipment-list-missing-machine")
      XCTFail("The gyms and machines list did not list the machine added from the picker")
      return
    }
    capture(app, "140-equipment-list")
    audit(app, screen: "equipment list")

    // The gym's rename sheet is opened and cancelled; renaming the machine is the saved rename.
    let renameGym = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rename Wave Gym'")).firstMatch
    if renameGym.exists {
      renameGym.tap()
      let bar = app.navigationBars["Rename gym"]
      if bar.waitForExistence(timeout: 10) {
        capture(app, "141-equipment-rename-gym")
        audit(app, screen: "rename gym")
        let cancel = app.buttons["Cancel"]
        if cancel.exists { cancel.tap() } else { XCTFail("The rename-gym sheet offered no Cancel") }
        XCTAssertTrue(waitUntilGone(bar), "Cancel closes the rename-gym sheet")
      } else {
        XCTFail("'Rename Wave Gym' did not open the rename-gym sheet")
      }
    } else {
      XCTFail("The gyms and machines list did not offer to rename the gym")
    }

    renameMachine.tap()
    let machineBar = app.navigationBars["Rename machine"]
    guard machineBar.waitForExistence(timeout: 10), app.textFields.firstMatch.waitForExistence(timeout: 5)
    else {
      XCTFail("'Rename Wave Press' did not open the rename-machine sheet")
      return
    }
    capture(app, "142-equipment-rename-machine")
    audit(app, screen: "rename machine")
    // The sheet opens focused on the name with its caret at the end: delete what is there, then type.
    let field = app.textFields.firstMatch
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
    field.typeText("Wave Rack")
    let save = app.buttons["Save"]
    if save.exists, save.isHittable {
      save.tap()
    } else {
      // Save sits under the keyboard in the sheet's smaller detent. The return key moves from the
      // name to the brand, and its second press saves.
      let returnKey = app.keyboards.buttons.matching(
        NSPredicate(
          format: "label ==[c] 'next' OR label ==[c] 'done' OR label ==[c] 'return'")
      ).firstMatch
      if returnKey.exists {
        returnKey.tap()
        returnKey.tap()
      } else {
        XCTFail("The rename sheet's Save was out of reach and the keyboard offered no return key")
      }
    }
    XCTAssertTrue(waitUntilGone(machineBar, timeout: 10), "Saving the new name closes the rename sheet")
    let renamed = app.buttons["Rename Wave Rack"]
    guard renamed.waitForExistence(timeout: 10) else {
      capture(app, "143-equipment-renamed-missing")
      XCTFail("The renamed machine did not appear in the list as 'Wave Rack'")
      return
    }
    capture(app, "143-equipment-renamed")

    // Removing archives it: the confirmation is an alert, and confirming takes the machine off the list.
    let remove = app.buttons["Remove Wave Rack from the pickers"]
    guard remove.waitForExistence(timeout: 5) else {
      XCTFail("The list did not offer to remove the machine")
      return
    }
    remove.tap()
    let alert = app.alerts.matching(NSPredicate(format: "label BEGINSWITH 'Remove Wave Rack'")).firstMatch
    guard alert.waitForExistence(timeout: 5) else {
      capture(app, "130-machine-archive-confirm-missing")
      XCTFail("'Remove Wave Rack?' was not raised as an alert")
      return
    }
    capture(app, "130-machine-archive-confirm")
    audit(app, screen: "machine archive confirmation")
    let confirm = alert.buttons["Remove"]
    guard confirm.exists else {
      XCTFail("The machine's removal alert offered no 'Remove' row")
      return
    }
    confirm.tap()
    XCTAssertTrue(waitUntilGone(alert), "Confirming closes the removal alert")
    XCTAssertTrue(
      waitUntilGone(renamed, timeout: 10), "A removed machine must leave the gyms and machines list")
    capture(app, "131-machine-archived")
  }

  /// The two disclosures Settings lists under "How the numbers work".
  @MainActor
  private func driveSettingsMethodology(_ app: XCUIApplication) {
    let counting = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fractional set counting'"))
      .firstMatch
    captureSheet(
      app, opening: counting, what: "Settings' 'Fractional set counting'",
      title: "Fractional set counting", as: "158-settings-methodology-set-counting")
    let history = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Load history'")).firstMatch
    captureSheet(
      app, opening: history, what: "Settings' 'Load history'", title: "Load history",
      as: "159-settings-methodology-load-history")
  }

  // MARK: History for the sheets

  /// Two Bench Press workouts, the second at 105 against 100: by hand for the first, then from "Repeat
  /// last workout" with the weight typed over the prefill. Reps are left as the prefill has them,
  /// because the row's reps figure is itself a button labelled with the same number as the key.
  @MainActor
  private func seedWaveTwoHistory(_ app: XCUIApplication) -> Bool {
    dismissSheets(app)
    openTab(app, "Train")
    guard app.buttons["Start workout"].waitForExistence(timeout: 10) else {
      XCTFail("History: the start screen did not offer 'Start workout'")
      return false
    }
    finishOneWorkout(app)
    guard let again = allWorkoutsItem(app, "Repeat last workout") else {
      XCTFail("History: 'Repeat last workout' was not offered after the first workout")
      return false
    }
    again.tap()
    let pending = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Set 1' AND NOT (label CONTAINS ', logged')")
    ).firstMatch
    // Run 46320816556's reverse pass tapped 'Repeat last workout' and, ten seconds later, the failure
    // snapshot was the start screen as it had been: the button still there, no 'Could not start your last
    // workout again' message, no session. A refused start says so on screen, so the tap was not received.
    // The dark pass passed on the same code. The tap is made once more only when that is what is on
    // screen, and the retry is written to the notes so it is not invisible. The control is in "All
    // workouts", so the start screen being unchanged is its menu control still being there.
    if !pending.waitForExistence(timeout: 6), app.buttons["All workouts"].exists {
      capture(app, "180-history-repeat-tap-not-received")
      note(
        "History seed: the first tap on 'Repeat last workout' started nothing (the start screen was "
          + "unchanged, with no start-failure message), so it was tapped once more. See "
          + "180-history-repeat-tap-not-received.")
      allWorkoutsItem(app, "Repeat last workout")?.tap()
    }
    guard pending.waitForExistence(timeout: 10) else {
      capture(app, "181-history-repeat-no-set")
      XCTFail("History: the repeated workout had no set waiting to be logged")
      return false
    }
    pending.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.5)).tap()
    guard app.buttons["Next field"].waitForExistence(timeout: 5) else {
      XCTFail("History: the weight did not open the keypad")
      return false
    }
    for key in ["1", "0", "5"] { app.buttons[key].tap() }
    app.buttons["Next field"].tap()
    app.buttons["Done"].tap()
    pending.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    let logged = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Set 1,' AND label CONTAINS ', logged' AND label CONTAINS '105'"))
    guard logged.firstMatch.waitForExistence(timeout: 10) else {
      XCTFail("History: the 105 set was not saved")
      return false
    }
    return finishWorkout(app)
  }

  // MARK: Volume, Progress and Train sheets

  /// The sheets Volume opens from its real controls, and a muscle's certainty phrase. Controls are
  /// taken top down, because scrolling here only goes on.
  @MainActor
  private func driveVolumeSheets(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Volume")
    let working = app.buttons["Worked from, working sets"]
    guard working.waitForExistence(timeout: 20) else {
      capture(app, "150-volume-missing-worked-from")
      XCTFail("Volume did not offer 'Worked from' beside its working-set count")
      return
    }
    captureSheet(
      app, opening: working, what: "Volume's working-set 'Worked from'", title: "Worked from",
      as: "150-volume-worked-from-total")
    captureSheet(
      app, opening: app.buttons["How sets are counted"], what: "Volume's 'How sets are counted'",
      title: "Fractional set counting", as: "151-volume-how-sets-are-counted")
    let figure = app.buttons.matching(
      NSPredicate(format: "label CONTAINS ' sets, ' AND NOT (label BEGINSWITH 'Worked from')")
    ).firstMatch
    captureSheet(
      app, opening: figure, what: "a muscle's count 'Worked from'", title: "Worked from",
      as: "152-volume-worked-from-muscle")
    let badge = app.buttons.matching(NSPredicate(format: "label CONTAINS 'How this was calculated'"))
      .firstMatch
    capturePopover(
      app, opening: badge, what: "a muscle's certainty phrase",
      as: "153-volume-certainty-disclosure")
  }

  /// A board row's certainty phrase, then the movement's chart: the records' working and "How this is
  /// measured".
  @MainActor
  private func driveProgressSheets(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Progress")
    let badge = app.buttons.matching(NSPredicate(format: "label CONTAINS 'How this was calculated'"))
      .firstMatch
    guard badge.waitForExistence(timeout: 20) else {
      capture(app, "154-progress-missing-certainty")
      XCTFail("Progress did not draw a certainty phrase beside the Bench Press estimate")
      return
    }
    capturePopover(
      app, opening: badge, what: "a Progress row's certainty phrase",
      as: "154-progress-certainty-disclosure", lastLine: "labelled as such")
    if relaunchedAfterPopover {
      relaunchedAfterPopover = false
      openTab(app, "Progress")
    }

    let row = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Barbell Bench Press'")
    ).firstMatch
    guard row.waitForExistence(timeout: 10) else {
      XCTFail("Progress did not draw a Bench Press row to open")
      return
    }
    row.tap()
    let legend = app.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS 'latest estimate on'")
    ).firstMatch
    guard legend.waitForExistence(timeout: 15) else {
      capture(app, "155-progress-chart-missing")
      XCTFail("The Bench Press chart did not open")
      dismissSheets(app)
      return
    }
    let records = app.buttons["Worked from these records"]
    if records.waitForExistence(timeout: 5) {
      captureSheet(
        app, opening: records, what: "the chart's 'Worked from these records'", title: "Worked from",
        as: "155-progress-chart-worked-from-records")
    } else {
      note(
        "Progress chart 'Worked from these records': not drawn. The control appears only when a session on "
          + "the chart set a record, and the seeded 105 against 100 did not mark one.")
    }
    captureSheet(
      app, opening: app.buttons["How this is measured"], what: "the chart's 'How this is measured'",
      title: "Load history", as: "156-progress-chart-how-measured")
  }

  /// Train's last-workout volume, which opens the sets it was summed from.
  @MainActor
  private func driveTrainSheet(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Train")
    let volume = app.buttons["Worked from, volume"]
    guard volume.waitForExistence(timeout: 15) else {
      capture(app, "157-train-missing-worked-from")
      XCTFail("Train did not offer 'Worked from' beside the last workout's volume")
      return
    }
    captureSheet(
      app, opening: volume, what: "Train's volume 'Worked from'", title: "Worked from",
      as: "157-train-worked-from-volume")
  }

  // MARK: Receipt

  /// The newest workout's receipt: its gain's and records' working and its certainty phrase, then
  /// "Save as workout". The naming sheet is cancelled once, which must leave no editor, and then
  /// continued, which opens the editor on the workout's movements; a second movement is added and moved
  /// to the top, and the workout is saved.
  @MainActor
  private func driveReceiptAndSaveAsWorkout(_ app: XCUIApplication) {
    guard openNewestReceipt(app) else { return }

    let gain = app.buttons["Worked from this gain"]
    if gain.waitForExistence(timeout: 5) {
      captureSheet(
        app, opening: gain, what: "the receipt's 'Worked from this gain'", title: "Worked from",
        as: "160-receipt-worked-from-gain")
    } else {
      note(
        "Receipt 'Worked from this gain': not drawn. The scorecard names a biggest gain only when a "
          + "movement beat last time on its machine, and none did.")
    }
    let records = app.buttons["Worked from these records"]
    if records.exists {
      captureSheet(
        app, opening: records, what: "the receipt's 'Worked from these records'", title: "Worked from",
        as: "161-receipt-worked-from-records")
    } else {
      note(
        "Receipt 'Worked from these records': not drawn. The control appears only when a set on the "
          + "receipt made a record.")
    }
    let certainty = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Equipment on these sets'"))
      .firstMatch
    capturePopover(
      app, opening: certainty, what: "the receipt's certainty phrase",
      as: "162-receipt-certainty-disclosure", lastLine: "technique verification is claimed")
    if relaunchedAfterPopover {
      relaunchedAfterPopover = false
      guard openNewestReceipt(app) else { return }
    }

    let saveAs = app.buttons["Save as workout"]
    guard tapScrolling(saveAs, app, "The receipt's 'Save as workout'") else {
      dismissSheets(app)
      return
    }
    let naming = app.navigationBars["Save as workout"]
    guard naming.waitForExistence(timeout: 10) else {
      XCTFail("'Save as workout' did not open its naming sheet")
      dismissSheets(app)
      return
    }
    capture(app, "170-receipt-save-as-workout-naming")
    // The sheet opens with its keyboard up, and its return key submits the name, so the keyboard is
    // not put away here: the audit is of the sheet as the lifter meets it, as the picker's first is.
    audit(app, screen: "save as workout naming (keyboard up)")

    // Discard: Cancel leaves the receipt and opens no editor.
    let cancel = app.buttons["Cancel"]
    if cancel.exists {
      cancel.tap()
      XCTAssertTrue(waitUntilGone(naming), "Cancel closes the naming sheet")
      XCTAssertFalse(
        app.buttons["Save workout"].waitForExistence(timeout: 2),
        "Cancelling the naming sheet must not open the editor")
    } else {
      XCTFail("The naming sheet offered no Cancel")
      dismissSheets(app)
    }

    // Continue: the name the receipt suggests, with a word added so the workout is found below.
    guard tapScrolling(saveAs, app, "The receipt's 'Save as workout', a second time") else {
      dismissSheets(app)
      return
    }
    let field = app.textFields.firstMatch
    guard field.waitForExistence(timeout: 10) else {
      XCTFail("The naming sheet offered no name field")
      dismissSheets(app)
      return
    }
    field.typeText(" Plan")
    let proceed = app.buttons["Continue"]
    guard proceed.waitForExistence(timeout: 5) else {
      XCTFail("The naming sheet offered no 'Continue'")
      dismissSheets(app)
      return
    }
    proceed.tap()
    let editor = app.navigationBars["New saved workout"]
    guard editor.waitForExistence(timeout: 15) else {
      capture(app, "111-saved-workout-editor-missing")
      XCTFail("'Continue' did not open the saved-workout editor")
      dismissSheets(app)
      return
    }
    XCTAssertTrue(
      app.buttons["Move Barbell Bench Press down"].waitForExistence(timeout: 5),
      "The editor must open on the workout's movement, Bench Press")
    capture(app, "111-saved-workout-editor-from-workout")
    audit(app, screen: "saved workout editor, from a workout")

    guard addMovement(app, named: "Wave Curl") else {
      dismissSheets(app)
      return
    }
    let moveUp = app.buttons["Move Wave Curl up"]
    guard moveUp.waitForExistence(timeout: 10) else {
      XCTFail("The editor did not list the added movement, 'Wave Curl'")
      dismissSheets(app)
      return
    }
    capture(app, "112-saved-workout-editor-movement-added")
    guard tapScrolling(moveUp, app, "'Move Wave Curl up'") else {
      dismissSheets(app)
      return
    }
    XCTAssertTrue(
      app.buttons["Move Wave Curl up"].waitForExistence(timeout: 5) && !app.buttons["Move Wave Curl up"].isEnabled,
      "Moved to the top, 'Wave Curl' must have nowhere further up to go")
    let addRange = app.buttons["Add a rep range"].firstMatch
    if addRange.exists, addRange.isHittable { addRange.tap() }
    capture(app, "113-saved-workout-editor-reordered")
    audit(app, screen: "saved workout editor, reordered")

    let save = app.buttons["Save workout"]
    guard tapScrolling(save, app, "'Save workout' on the editor made from a receipt") else {
      dismissSheets(app)
      return
    }
    XCTAssertTrue(waitUntilGone(editor, timeout: 10), "Saving closes the editor")
    let banner = app.descendants(matching: .any).matching(
      NSPredicate(format: "label CONTAINS 'Saved as a workout'")
    ).firstMatch
    if banner.waitForExistence(timeout: 10) {
      capture(app, "171-receipt-saved-as-workout")
    } else {
      XCTFail("The receipt did not say the workout was saved")
    }
    tapDone(app, in: "Workout receipt")
    XCTAssertTrue(
      waitUntilGone(app.navigationBars["Workout receipt"]), "Done closes the receipt")
  }

  /// History's newest workout, opened to its receipt.
  @MainActor
  private func openNewestReceipt(_ app: XCUIApplication) -> Bool {
    dismissSheets(app)
    openTab(app, "History")
    let card = app.buttons.matching(NSPredicate(format: "label CONTAINS ' volume'")).firstMatch
    guard card.waitForExistence(timeout: 15) else {
      XCTFail("Receipt: History did not list the seeded workouts")
      return false
    }
    card.tap()
    guard app.navigationBars["Workout receipt"].waitForExistence(timeout: 15) else {
      XCTFail("Receipt: the card did not open the receipt")
      dismissSheets(app)
      return false
    }
    return true
  }

  /// The workout saved above, opened from Train: the editor on a saved workout, with its delete
  /// control, whose confirmation is `85-saved-workout-delete-confirm`.
  @MainActor
  private func driveSavedWorkoutEdit(_ app: XCUIApplication) {
    dismissSheets(app)
    openTab(app, "Train")
    guard openAllWorkouts(app) else { return }
    let edit = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH 'Edit ' AND label CONTAINS 'Plan'")
    ).firstMatch
    guard tapScrolling(edit, app, "The saved workout's 'Edit' control") else { return }
    guard app.navigationBars["Edit saved workout"].waitForExistence(timeout: 10) else {
      XCTFail("'Edit' did not open the editor on the saved workout")
      dismissSheets(app)
      return
    }
    XCTAssertTrue(
      app.buttons["Move Wave Curl down"].waitForExistence(timeout: 5),
      "The saved workout must open with the movements it was saved with")
    XCTAssertTrue(
      app.buttons["Save changes"].exists, "A saved workout's editor offers 'Save changes'")
    capture(app, "114-saved-workout-editor-existing")
    audit(app, screen: "saved workout editor, existing")
    let delete = app.buttons["Delete workout"]
    if scrollUntilHittable(delete, in: app, maxSwipes: 8) {
      capture(app, "114b-saved-workout-editor-existing-end")
    } else {
      XCTFail("A saved workout's editor did not offer 'Delete workout'")
    }
    dismissSheets(app)
  }

  // MARK: Wave 2 helpers

  /// Taps `element` once it can be tapped, scrolling for it first: up, which is where most controls
  /// are, and then back down for one that was passed. Fails with what was being looked for.
  @discardableResult
  @MainActor
  private func tapScrolling(
    _ element: XCUIElement, _ app: XCUIApplication, _ what: String, maxSwipes: Int = 8
  ) -> Bool {
    _ = element.waitForExistence(timeout: 5)
    var swipes = 0
    while !(element.exists && element.isHittable) && swipes < maxSwipes {
      app.swipeUp()
      swipes += 1
    }
    swipes = 0
    while element.exists && !element.isHittable && swipes < maxSwipes {
      app.swipeDown()
      swipes += 1
    }
    guard element.exists, element.isHittable else {
      XCTFail("\(what) was not offered, or could not be scrolled into reach")
      return false
    }
    element.tap()
    return true
  }

  /// Opens a sheet from its real control, captures it, audits it and closes it with Done.
  ///
  /// - Parameters:
  ///   - what: The control, for the failure message and the audit report.
  ///   - title: The sheet's navigation bar title.
  @discardableResult
  @MainActor
  private func captureSheet(
    _ app: XCUIApplication, opening control: XCUIElement, what: String, title: String,
    as name: String
  ) -> Bool {
    guard tapScrolling(control, app, what) else { return false }
    let bar = app.navigationBars[title]
    guard bar.waitForExistence(timeout: 10) else {
      capture(app, "\(name)-missing")
      XCTFail("\(what) did not open a sheet titled '\(title)'")
      dismissSheets(app)
      return false
    }
    capture(app, name)
    audit(app, screen: what)
    tapDone(app, in: title)
    XCTAssertTrue(waitUntilGone(bar), "Done closes the sheet opened by \(what)")
    return true
  }

  /// Opens a certainty phrase's disclosure, which is a popover at ordinary text sizes, and drives it
  /// three times over: captured, audited and checked for scrolling; closed with its named Done button;
  /// then opened again and closed with a tap outside it, falling back to Done.
  ///
  /// The disclosure's own claims are asserted here: it scrolls, so its last line can be reached;
  /// and Done closes it. Whether a tap outside closes it was intermittent in wave 2 (`162` and `154`
  /// stuck), and is recorded, not asserted, because the system owns that gesture; Done is the way out
  /// that must always work.
  ///
  /// - Parameter lastLine: Words from the last line of the disclosure (its citation, or its method when
  ///   it has none), which must be reachable by scrolling.
  @discardableResult
  @MainActor
  private func capturePopover(
    _ app: XCUIApplication, opening control: XCUIElement, what: String, as name: String,
    lastLine: String? = nil
  ) -> Bool {
    let heading = app.staticTexts["How this is calculated"]
    func open() -> Bool {
      guard tapScrolling(control, app, what) else { return false }
      guard heading.waitForExistence(timeout: 10) else {
        capture(app, "\(name)-missing")
        XCTFail("\(what) did not open its disclosure")
        return false
      }
      return true
    }

    guard open() else { return false }
    capture(app, name)
    let frameBeforeAudit = heading.frame
    if let lastLine { assertDisclosureScrolls(app, lastLine: lastLine, what: what) }
    audit(app, screen: what)
    if heading.exists, heading.frame != frameBeforeAudit {
      capture(app, "\(name)-after-audit")
      note(
        "Certainty disclosure (\(name)): its heading moved from \(frameBeforeAudit) to \(heading.frame) "
          + "during the accessibility audit, so the presentation changed under it. \(name)-after-audit shows it. "
          + "In run 46411100711 this was the popover re-drawn as a sheet; the form is now fixed when it opens.")
    }

    // Done, asserted: the way out that is not a gesture on empty space.
    if !heading.exists {
      note(
        "Certainty disclosure (\(name)): the accessibility audit closed it, so it was opened again to "
          + "check that Done closes it.")
      guard open() else { return false }
    }
    let done = app.buttons.matching(identifier: Self.certaintyDoneIdentifier).firstMatch
    XCTAssertTrue(done.waitForExistence(timeout: 5), "\(what): the disclosure has a Done button")
    XCTAssertEqual(done.label, "Done", "\(what): Done is named for what it shows")
    if done.exists { done.tap() }
    if !waitUntilGone(heading, timeout: 5) {
      capture(app, "\(name)-done-did-not-close")
      XCTFail("\(what): Done did not close the disclosure")
      recoverFromStuckPopover(app, as: name)
      return true
    }

    // The same gesture the wave-2 run found intermittent, recorded.
    guard open() else { return true }
    closePopover(app, as: name)
    return true
  }

  /// Asserts that a disclosure's last line can be reached: the disclosure is in a scroll view, and
  /// after scrolling to the end the line is on screen and can be hit.
  @MainActor
  private func assertDisclosureScrolls(_ app: XCUIApplication, lastLine: String, what: String) {
    let scroll = app.scrollViews.containing(
      NSPredicate(format: "label == 'How this is calculated'")
    ).firstMatch
    XCTAssertTrue(scroll.exists, "\(what): the disclosure's content is in a scroll view")
    // Scoped to the scroll view, so the line is the scrolling copy and nothing else on the screen.
    let last = scroll.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", lastLine)).firstMatch
    var swipes = 0
    while !(last.exists && last.isHittable) && swipes < 4 && scroll.exists {
      scroll.swipeUp()
      swipes += 1
    }
    XCTAssertTrue(
      last.exists && last.isHittable,
      "\(what): the disclosure's last line ('\(lastLine)') can be scrolled into view")
  }

  /// Dismisses a disclosure with a tap outside it, trying the corners in turn: which is free depends
  /// on where it was anchored. A disclosure that is still up afterwards is recorded, with a capture
  /// and its frame, and closed with Done, which is what a lifter who cannot hit empty space does.
  ///
  /// Run 46320816556 showed two things this has to live with. The accessibility audit taken while the
  /// disclosure is open dismissed Volume's by itself and left Progress's up, so one may already be gone.
  /// And run 46331995344 stuck Receipt's in both passes and Progress's in the reverse pass: the capture
  /// is the disclosure drawn as a full-height sheet, with no bubble, no Done and no scroll, which the
  /// popover had become; three outside taps and a swipe could not close that. It now has Done.
  @MainActor
  private func closePopover(_ app: XCUIApplication, as name: String) {
    let heading = app.staticTexts["How this is calculated"]
    let corners = [
      CGVector(dx: 0.05, dy: 0.97), CGVector(dx: 0.05, dy: 0.05), CGVector(dx: 0.95, dy: 0.55),
    ]
    let before = heading.exists ? "\(heading.frame)" : "gone"
    var taps = 0
    for corner in corners where heading.exists {
      app.coordinate(withNormalizedOffset: corner).tap()
      taps += 1
      _ = waitUntilGone(heading, timeout: 3)
    }
    guard heading.exists else {
      if taps > 1 {
        note(
          "Certainty disclosure (\(name)): needed \(taps) taps outside it to close (heading was \(before)).")
      }
      return
    }
    capture(app, "\(name)-outside-tap-failed")
    note(
      "Certainty disclosure (\(name)): \(taps) taps outside it did not close it (heading was \(before), "
        + "now \(heading.frame)). \(name)-outside-tap-failed shows it. Done is tried next.")
    let done = app.buttons.matching(identifier: Self.certaintyDoneIdentifier).firstMatch
    if done.waitForExistence(timeout: 3) {
      done.tap()
      if waitUntilGone(heading, timeout: 5) { return }
    }
    recoverFromStuckPopover(app, as: name)
  }

  /// A disclosure that neither a tap outside it nor Done could close: recorded, and the app is
  /// relaunched on the same store, so the segments after it start from a tab bar and not from under a
  /// dimmed screen. Only a disclosure that traps the lifter lands here, and it fails the test.
  @MainActor
  private func recoverFromStuckPopover(_ app: XCUIApplication, as name: String) {
    capture(app, "\(name)-popover-stuck")
    XCTFail("Certainty disclosure (\(name)) could not be closed by Done or by a tap outside it")
    note(
      "Certainty disclosure (\(name)): could not be closed, so the app was relaunched on the same store "
        + "to carry on. \(name)-popover-stuck shows it.")
    app.terminate()
    launch(app, keepsStore: true)
    _ = app.buttons["Start workout"].waitForExistence(timeout: 30)
    relaunchedAfterPopover = true
  }

  /// Puts the keyboard away with its return key, which is labelled for what it does (return, done,
  /// search), so what follows is the screen and not the keyboard over it.
  @MainActor
  private func hideKeyboard(_ app: XCUIApplication) {
    guard app.keyboards.count > 0 else { return }
    let key = app.keyboards.buttons.matching(
      NSPredicate(
        format:
          "label ==[c] 'return' OR label ==[c] 'done' OR label ==[c] 'go' OR label ==[c] 'search'")
    ).firstMatch
    if key.exists {
      key.tap()
    } else {
      app.swipeUp()
    }
    let deadline = Date().addingTimeInterval(5)
    while app.keyboards.count > 0 && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
  }

  // MARK: Coverage helpers

  /// Asserts that a destructive question was raised as an alert and that its Cancel row is in the
  /// accessibility tree, then taps it and waits for the alert to go. The caller asserts that nothing the
  /// question was about changed. As a confirmation dialog inside a sheet, a question like this one is
  /// drawn as a popover that drops its cancel-role button (run 46162292237, 59b).
  ///
  /// - Parameters:
  ///   - titledPrefix: What the alert's title begins with; some titles name the thing asked about.
  ///   - cancelLabel: The cancel-role button's words, which are not always "Cancel".
  ///   - captureAs: A capture taken while the alert is up.
  /// - Returns: Whether the alert was found and cancelled.
  @discardableResult
  @MainActor
  private func cancelAlert(
    _ app: XCUIApplication, titledPrefix: String, cancelLabel: String = "Cancel",
    captureAs name: String? = nil
  ) -> Bool {
    let alert = app.alerts.matching(NSPredicate(format: "label BEGINSWITH %@", titledPrefix)).firstMatch
    guard alert.waitForExistence(timeout: 5) else {
      if let name { capture(app, name) }
      XCTFail("'\(titledPrefix)' was not raised as an alert")
      return false
    }
    if let name { capture(app, name) }
    let cancel = alert.buttons[cancelLabel]
    guard cancel.exists else {
      XCTFail("'\(titledPrefix)' offered no '\(cancelLabel)' row")
      return false
    }
    cancel.tap()
    XCTAssertTrue(waitUntilGone(alert), "'\(cancelLabel)' must close '\(titledPrefix)'")
    return true
  }

  /// Opens the picker from the live session's "Add movement" and chooses `name`, typing it into the
  /// search field when the row is not already on screen. The catalogue is long, and a row below the
  /// fold is not in the accessibility tree.
  @MainActor
  private func addMovement(_ app: XCUIApplication, named name: String) -> Bool {
    let add = app.buttons["Add movement"]
    guard add.waitForExistence(timeout: 10) else {
      XCTFail("'Add movement' was not offered before choosing \(name)")
      return false
    }
    add.tap()
    let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    if !row.waitForExistence(timeout: 4) {
      let search = app.textFields.firstMatch
      if search.waitForExistence(timeout: 3) {
        search.tap()
        search.typeText(name)
      }
    }
    guard row.waitForExistence(timeout: 8) else {
      XCTFail("The movement picker did not list \(name)")
      return false
    }
    row.tap()
    return true
  }

  /// Types a weight and reps into the first set row that is not yet logged, through the logger's own
  /// keypad as the other journeys do, logs it, and waits until `loggedCount` rows are logged. With
  /// `usesPrefill` the row must already hold the figures (a repeated workout's does) and is logged
  /// by its check alone.
  @MainActor
  private func typeAndLogPendingSet(
    _ app: XCUIApplication, weight: [String], reps: [String], loggedCount: Int,
    usesPrefill: Bool = false
  ) -> Bool {
    let pending = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Set 1' AND NOT (label CONTAINS ', logged')")
    ).firstMatch
    guard pending.waitForExistence(timeout: 10) else {
      XCTFail("No set row was waiting to be logged")
      return false
    }
    if usesPrefill {
      XCTAssertTrue(
        pending.label.contains("\(weight.joined()) ")
          && pending.label.contains(", \(reps.joined()) reps"),
        "A repeated workout's row must open prefilled with last time's set: \(pending.label)")
    } else {
      pending.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.5)).tap()
      guard app.buttons["Next field"].waitForExistence(timeout: 5) else {
        XCTFail("The weight did not open the keypad")
        return false
      }
      for key in weight { app.buttons[key].tap() }
      app.buttons["Next field"].tap()
      for key in reps { app.buttons[key].tap() }
      app.buttons["Done"].tap()
    }
    pending.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    let logged = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH 'Set 1,' AND label CONTAINS ', logged'"))
    let deadline = Date().addingTimeInterval(10)
    while logged.count < loggedCount && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
    guard logged.count >= loggedCount else {
      XCTFail("The typed set was not saved: \(logged.count) logged rows, expected \(loggedCount)")
      return false
    }
    return true
  }

  /// Finishes the live workout and closes its receipt, ending on the start screen.
  @MainActor
  private func finishWorkout(_ app: XCUIApplication) -> Bool {
    let finish = app.buttons["Finish workout"]
    var swipes = 0
    while !finish.exists && swipes < 3 {
      app.swipeUp()
      swipes += 1
    }
    guard finish.waitForExistence(timeout: 5) else {
      XCTFail("The live workout did not offer 'Finish workout'")
      return false
    }
    finish.tap()
    guard app.buttons["Finish"].waitForExistence(timeout: 5) else {
      XCTFail("'Finish workout' did not ask for confirmation")
      return false
    }
    app.buttons["Finish"].tap()
    let receiptDone = app.buttons["Done"]
    guard receiptDone.waitForExistence(timeout: 10) else {
      XCTFail("Finishing a workout did not open its receipt")
      return false
    }
    receiptDone.tap()
    guard waitUntilGone(receiptDone), app.buttons["Start workout"].waitForExistence(timeout: 5) else {
      XCTFail("Done did not close the receipt back to the start screen")
      return false
    }
    return true
  }

  /// Answers the system's alarm permission prompt, if the simulator raises one, by denying it: a
  /// denied alarm is the issue the rest banner exists to state. Returns whether a prompt appeared.
  @discardableResult
  @MainActor
  private func answerAlarmPermission(_ app: XCUIApplication) -> Bool {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let alert = springboard.alerts.firstMatch
    guard alert.waitForExistence(timeout: 6) else {
      note("Alarm permission: no system prompt appeared when the first rest started.")
      return false
    }
    capture(app, "73a-rest-alarm-permission")
    let deny = alert.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Don'")).firstMatch
    (deny.exists ? deny : alert.buttons.element(boundBy: 0)).tap()
    return true
  }

  /// Taps the Done in the navigation bar titled `title`, which is the top sheet's when sheets are
  /// stacked and each has its own Done.
  @MainActor
  private func tapDone(_ app: XCUIApplication, in title: String) {
    let scoped = app.navigationBars[title].buttons["Done"]
    if scoped.waitForExistence(timeout: 3) {
      scoped.tap()
    } else if app.buttons["Done"].firstMatch.waitForExistence(timeout: 2) {
      app.buttons["Done"].firstMatch.tap()
    } else {
      XCTFail("No Done to tap for the sheet titled \(title)")
    }
  }

  /// Closes whatever sheets a segment left open, so the next one starts at a tab bar.
  @MainActor
  private func dismissSheets(_ app: XCUIApplication) {
    for _ in 0..<4 {
      let done = app.buttons["Done"]
      let cancel = app.buttons["Cancel"]
      if done.exists, done.isHittable {
        done.firstMatch.tap()
      } else if cancel.exists, cancel.isHittable {
        cancel.firstMatch.tap()
      } else {
        return
      }
      Thread.sleep(forTimeInterval: 0.6)
    }
  }

  /// Opens Train's "All workouts" menu, which holds every start but the primary one and the saved
  /// workouts' Edit, History and New. Its rows are then buttons the caller looks up by name.
  @MainActor
  private func openAllWorkouts(_ app: XCUIApplication) -> Bool {
    let menu = app.buttons["All workouts"]
    guard menu.waitForExistence(timeout: 10), scrollUntilHittable(menu, in: app, maxSwipes: 4) else {
      capture(app, "00-train-missing-all-workouts")
      XCTFail("Train did not offer 'All workouts'")
      return false
    }
    menu.tap()
    return true
  }

  /// A row of "All workouts", with the menu open on it. The menu is drawn from the saved workouts as
  /// last read, and finishing a workout reads them again, so a menu opened in between can lack
  /// "Repeat last workout": it is closed with a tap on the title, outside it, and opened again.
  @MainActor
  private func allWorkoutsItem(_ app: XCUIApplication, _ label: String) -> XCUIElement? {
    let item = app.buttons[label]
    for _ in 0..<3 {
      guard openAllWorkouts(app) else { return nil }
      if item.waitForExistence(timeout: 3) { return item }
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.12)).tap()
    }
    return nil
  }

  /// Swipes up until the element can be tapped, for a control below the fold of a scroll view or a
  /// sheet. Returns whether it got there.
  @MainActor
  private func scrollUntilHittable(
    _ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int
  ) -> Bool {
    var swipes = 0
    while !(element.exists && element.isHittable) && swipes < maxSwipes {
      app.swipeUp()
      swipes += 1
    }
    return element.exists && element.isHittable
  }

  /// Where an element is, read from its accessibility snapshot.
  private enum FrameReading: CustomStringConvertible {
    /// A real rectangle that overlaps the window, with its midpoint inside it.
    case visible(CGRect)
    /// A real rectangle, but below the fold or above it: scrolling is the remedy.
    case offscreen(CGRect)
    /// No usable rectangle: not there, infinite, NaN or empty. On a loaded runner a snapshot taken
    /// during a transition or a layout pass comes back like this and a moment later is fine.
    case invalid(CGRect?)

    var description: String {
      switch self {
      case .visible(let frame): return "visible \(frame)"
      case .offscreen(let frame): return "offscreen \(frame)"
      case .invalid(let frame): return "invalid \(frame.map { "\($0)" } ?? "absent")"
      }
    }
  }

  /// Reads the element's frame without asking `isHittable`, which records a test failure of its own
  /// when the snapshot's activation point is invalid and cannot be retried. Runs 46490174872 failed
  /// twice that way on a row that sat in plain view in the capture taken seconds before.
  @MainActor
  private func readFrame(of element: XCUIElement, in app: XCUIApplication) -> FrameReading {
    guard element.exists else { return .invalid(nil) }
    let frame = element.frame
    let window = app.windows.firstMatch.frame
    let finite = [frame.minX, frame.minY, frame.width, frame.height].allSatisfy { $0.isFinite }
    guard finite, !frame.isEmpty, window.width.isFinite, !window.isEmpty else { return .invalid(frame) }
    guard frame.intersects(window), window.contains(CGPoint(x: frame.midX, y: frame.midY)) else {
      return .offscreen(frame)
    }
    return .visible(frame)
  }

  /// Brings the element into the window's visible area and says so. An invalid reading is waited out
  /// and read again; an offscreen one is scrolled. Only an element that is still not in view after
  /// all of it fails, and the failure names the frame it had, which is the app-side defect this
  /// check exists to catch: a zero, infinite or offscreen frame on a row that is on screen.
  /// The last reading is attached to the run either way.
  @MainActor
  @discardableResult
  private func scrollIntoView(
    _ element: XCUIElement, named name: String, in app: XCUIApplication, maxSwipes: Int
  ) -> Bool {
    var swipes = 0
    var readings: [String] = []
    while true {
      let deadline = Date().addingTimeInterval(8)
      var reading = readFrame(of: element, in: app)
      while case .invalid = reading, Date() < deadline {
        Thread.sleep(forTimeInterval: 0.5)
        reading = readFrame(of: element, in: app)
      }
      readings.append("after \(swipes) swipes: \(reading)")
      if case .visible = reading {
        recordFrameReadings(readings, for: name)
        return true
      }
      guard swipes < maxSwipes else { break }
      app.swipeUp()
      swipes += 1
    }
    recordFrameReadings(readings, for: name)
    capture(app, "frame-unresolved-\(name.replacingOccurrences(of: " ", with: "-"))")
    XCTFail(
      "'\(name)' is not in the visible window after \(swipes) swipes. Frame readings: "
        + readings.joined(separator: "; "))
    return false
  }

  @MainActor
  private func recordFrameReadings(_ readings: [String], for name: String) {
    let text = "\(name): " + readings.joined(separator: "; ") + "\n"
    NSLog("frame readings for %@", text)
    let attachment = XCTAttachment(string: text)
    attachment.name = "frame-readings"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// Ends the app and opens it again on the same store, which closes a system picker the test never
  /// saw, and waits for the start screen so what follows starts at a tab bar.
  @MainActor
  private func relaunchToClosePicker(_ app: XCUIApplication) {
    app.terminate()
    launch(app, keepsStore: true)
    if !app.buttons["Start workout"].waitForExistence(timeout: 30) {
      capture(app, "00-relaunch-did-not-reach-start")
      XCTFail("After the Files picker section the app did not reach the start screen within 30 seconds")
    }
  }

  /// What is in front of the app's own content, in words, for a failure that would otherwise say only
  /// that something could not be tapped. The Files picker and the share sheet are presented out of
  /// process, so the other processes' states are listed beside the app's own sheets and alerts.
  @MainActor
  private func describeOverlays(_ app: XCUIApplication) -> String {
    func labels(_ query: XCUIElementQuery) -> String {
      query.allElementsBoundByIndex.prefix(4).map { $0.label.isEmpty ? $0.identifier : $0.label }
        .joined(separator: ", ")
    }
    let others = ["com.apple.DocumentsApp", "com.apple.DocumentManagerUICore.Service"]
      .map { "\($0): \(XCUIApplication(bundleIdentifier: $0).state.rawValue)" }
      .joined(separator: ", ")
    return "alerts \(app.alerts.count) [\(labels(app.alerts))], sheets \(app.sheets.count) "
      + "[\(labels(app.sheets))], popovers \(app.popovers.count) [\(labels(app.popovers))], "
      + "keyboards \(app.keyboards.count), Done exists \(app.buttons["Done"].exists), "
      + "Cancel exists \(app.buttons["Cancel"].exists), other processes' run state (4 is foreground): \(others)"
  }

  /// Taps a control that must be in front of the lifter, and when it is not, fails naming what is.
  /// A tap on a covered control waits out its own retries and reports only that the control is not
  /// hittable, which says nothing about what covers it. The element's frame is read first, so an
  /// invalid snapshot is waited out and not asked of `isHittable`.
  @MainActor
  private func tapUnobstructed(_ element: XCUIElement, named name: String, in app: XCUIApplication) -> Bool {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
      if case .visible = readFrame(of: element, in: app), element.isHittable {
        element.tap()
        return true
      }
      Thread.sleep(forTimeInterval: 0.5)
    }
    capture(app, "obstructed-\(name.replacingOccurrences(of: " ", with: "-"))")
    XCTFail(
      "'\(name)' is on screen but not tappable after 10 seconds: \(readFrame(of: element, in: app)). "
        + "In front of it: \(describeOverlays(app))")
    return false
  }

  /// Records what a coverage journey could not drive, and why.
  @MainActor
  private func note(_ text: String) {
    coverageNotes.append(text)
  }

  @MainActor
  private func writeCoverageNotes(named name: String) {
    let text =
      coverageNotes.isEmpty
      ? "Every state this journey set out to drive was reached.\n"
      : coverageNotes.joined(separator: "\n\n") + "\n"
    let attachment = XCTAttachment(string: text)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    if let directory = Self.outputDirectory {
      try? text.write(
        to: directory.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
    }
  }

  // MARK: - Helpers

  /// An accessibility audit can return before UIKit has restored interaction after its text-size
  /// probes. Observe a fully visible, hittable target at an unchanged frame for half a second;
  /// then tap once. This never retries an action, scrolls a missing control or bypasses an assertion.
  @MainActor
  private func tapStableControl(
    _ element: XCUIElement, named name: String, in app: XCUIApplication
  ) -> Bool {
    let deadline = Date().addingTimeInterval(10)
    var previousFrame: CGRect?
    var stableSince = Date()
    while Date() < deadline {
      if element.exists && element.isHittable && app.frame.contains(element.frame) {
        let frame = element.frame
        if frame != previousFrame {
          previousFrame = frame
          stableSince = Date()
        } else if Date().timeIntervalSince(stableSince) >= 0.5 {
          element.tap()
          return true
        }
      } else {
        previousFrame = nil
        stableSince = Date()
      }
      Thread.sleep(forTimeInterval: 0.2)
    }
    XCTFail("'\(name)' did not settle into a visible, hittable control after the audit.")
    return false
  }

  /// Launches the app. Appearance is set by CI with `simctl ui` around separate passes, because
  /// `XCUIDevice.appearance` did not reach the system on the runner; the pass is chosen by the
  /// test method CI selects, not by this helper.
  ///
  /// - Parameter keepsStore: Leaves the database as the last launch left it. Only a journey that
  ///   relaunches to prove recovery passes it; every first launch starts from an empty store.
  /// - Parameter contentSize: A `UICTContentSizeCategory` name to launch at, for the journeys that
  ///   look at an accessibility text size. `nil` leaves the device's size alone.
  /// - Parameter corruptsStore: Empties the store as a first launch does, then leaves a file that is
  ///   not a database where the app opens it, so the startup failure screen is what comes up. The
  ///   next launch's own reset clears it.
  @MainActor
  private func launch(
    _ app: XCUIApplication, showsOnboarding: Bool = false, keepsStore: Bool = false,
    contentSize: String? = nil, corruptsStore: Bool = false
  ) {
    // Keeps the app's stderr, so a runtime trap's message survives for CI to collect.
    app.launchEnvironment["HARDSET_CAPTURE_STDERR"] = "1"
    // No App Store review prompt in a driven journey: it would cover the screen being audited and
    // make the run depend on StoreKit's own throttling.
    app.launchEnvironment["HARDSET_DISABLE_REVIEW_PROMPT"] = "1"
    // Every journey but the onboarding one starts past the first-launch sequence; that one starts
    // as a fresh install would.
    app.launchEnvironment["HARDSET_ONBOARDING"] = showsOnboarding ? "reset" : "skip"
    // The store, and the preferences beside it, are emptied before the app opens them unless the
    // journey is picking up after a relaunch of its own.
    app.launchEnvironment["HARDSET_STORE"] = corruptsStore ? "corrupt" : (keepsStore ? "keep" : "reset")
    if let contentSize {
      app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
    }
    app.launch()
  }

  /// Waits for the start screen, and when it does not come, says what is showing instead. The
  /// first launch of every journey is on an empty store, so it also checks that the start screen
  /// shows no last workout: a store that was not reset would show one or resume a workout, and the
  /// journeys that follow would be testing another journey's leftovers. An empty history draws no
  /// section at all, so this waits for the saved workouts to have been read ("All workouts" waits
  /// for that read) and then gives the last-workout read, which runs beside it, time to land.
  @MainActor
  private func waitForStartScreen(_ app: XCUIApplication) -> Bool {
    if app.buttons["Start workout"].waitForExistence(timeout: 30) {
      XCTAssertTrue(
        app.buttons["All workouts"].waitForExistence(timeout: 10),
        "The start screen did not offer 'All workouts' once its saved workouts were read.")
      let lastWorkout = app.staticTexts["Last workout"]
      XCTAssertFalse(
        lastWorkout.waitForExistence(timeout: 3),
        "The journey did not start from an empty store: the start screen shows a session.")
      return true
    }
    capture(app, "00-launch-did-not-reach-start")
    XCTFail(
      "The start screen did not appear within 30 seconds. If the startup failure screen is "
        + "showing, the simulator build could not create the database or the sync engine."
    )
    return false
  }

  /// A finished one-set workout, made through the real screens: Bench Press, 100 for 8, logged and
  /// finished. The fixture for a journey that needs History and Volume to hold something.
  @MainActor
  private func finishOneWorkout(_ app: XCUIApplication) {
    app.buttons["Start workout"].tap()
    let addMovement = app.buttons["Add movement"]
    XCTAssertTrue(addMovement.waitForExistence(timeout: 5))
    addMovement.tap()
    let bench = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Barbell Bench Press'"))
      .firstMatch
    XCTAssertTrue(bench.waitForExistence(timeout: 5))
    bench.tap()
    let row = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH 'Set 1'")).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.5)).tap()
    XCTAssertTrue(app.buttons["Next field"].waitForExistence(timeout: 5))
    for key in ["1", "0", "0"] { app.buttons[key].tap() }
    app.buttons["Next field"].tap()
    app.buttons["8"].tap()
    app.buttons["Done"].tap()
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    let loggedRow = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH 'Set 1,' AND label CONTAINS ', logged'"))
      .firstMatch
    XCTAssertTrue(loggedRow.waitForExistence(timeout: 5), "The fixture set must actually be saved.")
    let finish = app.buttons["Finish workout"]
    XCTAssertTrue(finish.waitForExistence(timeout: 5))
    finish.tap()
    XCTAssertTrue(app.buttons["Finish"].waitForExistence(timeout: 5))
    app.buttons["Finish"].tap()
    // Finishing opens the receipt over the start screen. Left open it covers every screen the
    // journey goes on to, so it is closed before the fixture is handed back.
    let receiptDone = app.buttons["Done"]
    XCTAssertTrue(receiptDone.waitForExistence(timeout: 10), "Finishing a workout opens its receipt")
    receiptDone.tap()
    XCTAssertTrue(waitUntilGone(receiptDone), "Done closes the receipt")
    XCTAssertTrue(app.buttons["Start workout"].waitForExistence(timeout: 5))
  }

  /// Puts the keyboard down, so that what is audited is the screen and not the keyboard over it. The
  /// return key is the search key in the picker; failing that, the list dismisses the keyboard as it
  /// scrolls. If the keyboard is still up afterwards the audit would be of its pixels, so that fails.
  @MainActor
  private func dismissKeyboard(_ app: XCUIApplication) {
    guard app.keyboards.count > 0 else { return }
    let search = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'search'")).firstMatch
    if search.exists {
      search.tap()
    } else {
      app.swipeUp()
    }
    let deadline = Date().addingTimeInterval(5)
    while app.keyboards.count > 0 && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
    XCTAssertEqual(app.keyboards.count, 0, "The keyboard is still up, so the audit would be of it")
  }

  /// True once the element is no longer on screen: a sheet that has finished closing, rather than one
  /// still sliding away, whose controls a query would otherwise find beside the next sheet's.
  @MainActor
  private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
    let gone = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: element)
    return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
  }

  /// Long-presses a set row to open its context menu, pressing once more if nothing opened.
  ///
  /// The menu intermittently fails to open under automation: this press failed on bases `31f7c45`
  /// and `e34e295` and passed on `1c935d5` and `09cb15e`, on the same app code. So a first press
  /// that produces nothing says nothing about the app, and it is retried once -- the same shape as
  /// the retry #22 added for a "Busy / installing" launch refusal. The caller's own assertion still
  /// fails if the second press produces nothing either; nothing else in this suite is retried, and
  /// no wait here is longer than the ones around it.
  ///
  /// - Parameter items: what the menu puts on screen. The press is retried only while none of them
  ///   exists, so a menu that opened but has not settled is never pressed a second time.
  @MainActor
  private func longPressForMenu(_ row: XCUIElement, items: [XCUIElement], dx: CGFloat = 0.08) {
    let point = row.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5))
    point.press(forDuration: 1.2)
    if items.contains(where: { $0.waitForExistence(timeout: 3) }) { return }
    // A swallowed press leaves no menu behind, so the second one starts from the same row.
    point.press(forDuration: 1.2)
  }

  @MainActor
  private func openTab(_ app: XCUIApplication, _ title: String) {
    let tab = app.tabBars.buttons[title].firstMatch
    if tab.waitForExistence(timeout: 5) {
      tab.tap()
    } else {
      app.buttons[title].firstMatch.tap()
    }
  }

  /// - Parameter settle: Seconds to wait for presentation and scroll-edge transitions before the frame
  ///   is taken. Only a state that is gone within a second, the opening line of a launch, asks for 0.
  @MainActor
  private func capture(_ app: XCUIApplication, _ name: String, settle: TimeInterval = 0.8) {
    // Let presentation and scroll-edge transitions settle before the frame is taken.
    if settle > 0 { Thread.sleep(forTimeInterval: settle) }
    let screenshot = XCUIScreen.main.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    if let directory = Self.outputDirectory {
      try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("\(name).png"))
    }
  }

  /// Apple's accessibility audit on whatever is on screen: hit regions, contrast, clipped text,
  /// Dynamic Type, element descriptions and traits. Every issue is recorded and the run goes on.
  @MainActor
  private func audit(_ app: XCUIApplication, screen: String) {
    do {
      try app.performAccessibilityAudit { [weak self] issue in
        let element = issue.element
        let label = element?.label ?? "no element"
        let frame = element.map { "\($0.frame)" } ?? "no frame"
        // The element's type and identifier, which a report line with no label could not otherwise be
        // traced from. `nil` element: the audit named nothing it could be pointed at.
        let kind = element.map { "type \($0.elementType.rawValue) id '\($0.identifier)'" } ?? "no type"
        self?.auditReport.append(
          "[\(screen)] \(issue.compactDescription) | \(label) | \(frame) | \(kind) | \(issue.detailedDescription)"
        )
        return true
      }
    } catch {
      auditReport.append("[\(screen)] audit could not run: \(error)")
    }
  }

  /// The pitch pages' progress row is a gauge: a progress indicator named "Introduction" whose
  /// value is the page. Fails if it goes back to a bare labelled node, which the audit read as a
  /// 4 pt target (the audit's hit-area line on the gauge is a known false positive; see the
  /// first-launch pager in `DESIGN.md`), or if its label or value drifts.
  @MainActor
  private func assertPitchProgress(
    _ app: XCUIApplication, page: Int, file: StaticString = #filePath, line: UInt = #line
  ) {
    let gauge = app.descendants(matching: .any)["pitch-progress"]
    XCTAssertTrue(gauge.waitForExistence(timeout: 5), "the pitch progress is offered", file: file, line: line)
    XCTAssertEqual(gauge.elementType, .progressIndicator, "the pitch progress is a gauge", file: file, line: line)
    XCTAssertEqual(gauge.label, "Introduction", file: file, line: line)
    XCTAssertEqual(gauge.value as? String, "Page \(page) of 3", file: file, line: line)
  }

  @MainActor
  private func writeAuditReport(named name: String) {
    let text =
      auditReport.isEmpty
      ? "No accessibility audit issues.\n" : auditReport.joined(separator: "\n") + "\n"
    let attachment = XCTAttachment(string: text)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    if let directory = Self.outputDirectory {
      try? text.write(
        to: directory.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
    }
  }

  private static var outputDirectory: URL? {
    guard let path = ProcessInfo.processInfo.environment["HARDSET_UI_SHOT_DIR"], !path.isEmpty
    else { return nil }
    let url = URL(fileURLWithPath: path, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }
}
