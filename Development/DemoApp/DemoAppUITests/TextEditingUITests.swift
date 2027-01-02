import XCTest

/// Tests that a person types Japanese into a box of text of the text demo with the kana keyboard, as the package tests
/// can't: they call the methods of `UITextInput`, and the keyboard and UIKit around it aren't there.
///
/// The tests need the Japanese kana keyboard on the screen. On a simulator, `scripts/prepare-ui-test-simulator.sh`
/// adds it, and disconnects the hardware keyboard, which hides the keyboard of the screen. The tests are skipped where
/// the kana keyboard isn't on the screen.
///
/// They check the values that the demo gives for accessibility: the counts of its status, the box around the edited
/// text, and the rectangle of its characters with whether the keyboard marks them. Screenshots are kept for a person to
/// look at, such as at the caret, which blinks.
final class TextEditingUITests: XCTestCase {
  private var app: XCUIApplication!

  #if targetEnvironment(simulator)
  /// Shows a keyboard in Settings before the tests. The first keyboard after a simulator boots starts services of the
  /// system, and on a busy machine UIKit gives up showing it when they take seconds, and doesn't try again.
  override static func setUp() {
    super.setUp()
    MainActor.assumeIsolated {
      let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
      settings.launch()
      let search = settings.searchFields.firstMatch
      // The tests tell whether the keyboard shows, so this only tries.
      if search.waitForExistence(timeout: 20), search.isHittable {
        search.tap()
        _ = settings.keyboards.firstMatch.waitForExistence(timeout: 20)
      }
      settings.terminate()
    }
  }
  #endif

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testFrameFollowsMarkedText() throws {
    try beginBox()
    type("か", "な", "さ")
    let three = try waitForCount(characters: 3)
    XCTAssertEqual(markedValue, "marked")
    assertFrameAroundText()
    let threeHeight = frame.frame.height

    type("た", "は")
    let five = try waitForCount(characters: 5)
    assertFrameAroundText()
    let fiveHeight = frame.frame.height

    type("ま", "や", "ら")
    let eight = try waitForCount(characters: 8)
    XCTAssertEqual(markedValue, "marked")
    assertFrameAroundText()
    XCTAssertGreaterThan(eight.lines, three.lines, "The marked characters wrap into more lines.")
    XCTAssertGreaterThan(frame.frame.height, threeHeight, "The box grows with the lines of the marked characters.")
    snap("marked")

    for _ in 0..<3 { deleteKey.tap() }
    XCTAssertEqual(try waitForCount(characters: 5).lines, five.lines)
    XCTAssertEqual(markedValue, "marked")
    assertFrameAroundText()
    XCTAssertEqual(frame.frame.height, fiveHeight, accuracy: 1, "The box shrinks with the lines.")
  }

  @MainActor
  func testCommittingAndUndoingMarkedText() throws {
    try beginBox()
    type("か", "な", "さ")
    _ = try waitForCount(characters: 3)
    XCTAssertEqual(markedValue, "marked")

    returnKey.tap()
    XCTAssertTrue(waitUntil { self.markedValue == "" }, "The return key commits the marked characters.")
    XCTAssertEqual(try waitForCount(characters: 3).lines, 1)
    assertFrameAroundText()
    snap("committed")

    app.buttons["Undo"].firstMatch.tap()
    _ = try waitForCount(characters: 0)
  }

  @MainActor
  func testChangingWidthOfViewKeepsMarkedText() throws {
    try beginBox()
    type("か", "な", "さ", "た", "は")
    _ = try waitForCount(characters: 5)

    app.buttons["Width"].firstMatch.tap()
    assertFrameAroundText()
    XCTAssertEqual(markedValue, "marked", "The keyboard goes on marking the characters when the view gets narrow.")
    snap("narrow")

    type("か")
    _ = try waitForCount(characters: 6)
    XCTAssertEqual(markedValue, "marked")
    assertFrameAroundText()

    app.buttons["Width"].firstMatch.tap()
    assertFrameAroundText()
    XCTAssertEqual(markedValue, "marked")
    snap("wide")
  }

  @MainActor
  func testBoldingSelectedWordKeepsItWithAutocorrectionPending() throws {
    try beginBox(keyboard: .english)
    typeLetters("Red cat recieve")
    _ = try waitForCount(characters: 15)
    // The keyboard of a simulator will apply the word that it selects of what it offers for `recieve`, which is usually
    // `receive`, but can be another word while it readies its dictionary.
    let correction = app.otherElements["Typing Predictions"].buttons.matching(
      NSPredicate(format: "selected == true AND NOT (label CONTAINS %@)", "recieve")
    ).firstMatch
    #if targetEnvironment(simulator)
    // The test can't check the editing without a correction there, so it fails instead of being skipped.
    guard correction.waitForExistence(timeout: 5) else {
      XCTFail(
        "The keyboard doesn't correct \"recieve\". Prepare the simulator with scripts/prepare-ui-test-simulator.sh, which turns on autocorrection."
      )
      return
    }
    let corrected = "Red cat \(correction.label)"
    #else
    // The keyboard of a device offers no corrections for the keys that the test presses, in a text view too, so the
    // test checks that selecting and bolding keep the word as it's typed.
    let corrected = correction.waitForExistence(timeout: 5) ? "Red cat \(correction.label)" : "Red cat recieve"
    #endif

    // Selecting `Red` settles the correction of the word at the caret, if the keyboard selects one, as in a text view.
    let content = app.otherElements["Edited Content"]
    let lines = try XCTUnwrap(status).lines
    let lineHeight = content.frame.height / CGFloat(max(lines, 1))
    // Where the word is right above the keyboard, its correction takes the touches near the start of the line above, in
    // a text view too, so the test taps the middle of `Red`.
    content.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: 28, dy: lineHeight / 2))
      .doubleTap()
    XCTAssertTrue(
      waitUntil { self.contentValue == "\(corrected)|0..<3" },
      "Selecting the word settles \"recieve\", and selects \"Red\": \(contentValue ?? "nil")")
    snap("selected")

    // Bolding the selected word doesn't replace it with the correction.
    app.buttons["Bold"].firstMatch.tap()
    XCTAssertFalse(
      waitUntil(timeout: 2) { self.contentValue != "\(corrected)|0..<3" },
      "Bolding keeps the text and the selection: \(contentValue ?? "nil")")
    snap("bold")
  }

  @MainActor
  func testUndoingTypingOverSelectedWordSelectsItAgain() throws {
    try beginBox(keyboard: .english)
    typeLetters("Red cat")
    _ = try waitForCount(characters: 7)
    let typed = try XCTUnwrap(contentValue?.split(separator: "|").first.map(String.init))

    let content = app.otherElements["Edited Content"]
    let lines = try XCTUnwrap(status).lines
    let lineHeight = content.frame.height / CGFloat(max(lines, 1))
    content.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: 12, dy: lineHeight / 2))
      .doubleTap()
    XCTAssertTrue(
      waitUntil { self.contentValue == "\(typed)|0..<3" }, "Double tapping selects \"Red\": \(contentValue ?? "nil")")

    // Typing replaces the selected word.
    letterKey("z").tap()
    XCTAssertTrue(
      waitUntil { self.contentValue?.hasSuffix(" cat|1..<1") == true && self.status?.characters == 5 },
      "A letter replaces \"Red\": \(contentValue ?? "nil")")
    snap("typed")

    // Undo puts the word back and selects it again, as a text view does.
    app.buttons["Undo"].firstMatch.tap()
    XCTAssertTrue(
      waitUntil { self.contentValue == "\(typed)|0..<3" },
      "Undo puts back \"Red\" and selects it: \(contentValue ?? "nil")")
    snap("undone")
  }

  @MainActor
  func testLettingGoOfKnobOfHandleShowsEditMenu() throws {
    try beginBox(keyboard: .english)
    typeLetters("Red cat")
    _ = try waitForCount(characters: 7)
    let typed = try XCTUnwrap(contentValue?.split(separator: "|").first.map(String.init))

    // Double tapping "cat" selects it, and the text interaction shows its edit menu.
    let characters = text.frame
    app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: characters.maxX - 12, dy: characters.midY))
      .doubleTap()
    XCTAssertTrue(
      waitUntil { self.contentValue == "\(typed)|4..<7" }, "Double tapping selects \"cat\": \(contentValue ?? "nil")")
    XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: 5), "The text interaction shows its edit menu.")
    snap("menu of the text interaction")

    // The knob of the end handle sticks out below the line, where the view drags it. Letting go of it shows the edit
    // menu, as letting go of a handle that the text interaction drags does.
    let width = characters.width / 7
    let window = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
    let knob = window.withOffset(CGVector(dx: characters.maxX, dy: characters.maxY + 12))
    knob.press(forDuration: 0.2, thenDragTo: knob.withOffset(CGVector(dx: -width, dy: 0)))
    XCTAssertTrue(
      waitUntil { self.contentValue == "\(typed)|4..<6" }, "Dragging the knob selects \"ca\": \(contentValue ?? "nil")")
    XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: 5), "Letting go of the knob shows the edit menu.")
    snap("menu of the view")
  }

  @MainActor
  func testReplacingSelectedWordFromEditMenu() throws {
    try beginBox(keyboard: .english)
    typeLetters("Red cat")
    _ = try waitForCount(characters: 7)
    let typed = try XCTUnwrap(contentValue?.split(separator: "|").first.map(String.init))

    // Double tapping "Red" selects it, and the edit menu offers Replace… and not Select All, as on a text view.
    let content = app.otherElements["Edited Content"]
    let lines = try XCTUnwrap(status).lines
    let lineHeight = content.frame.height / CGFloat(max(lines, 1))
    content.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: 12, dy: lineHeight / 2))
      .doubleTap()
    XCTAssertTrue(
      waitUntil { self.contentValue == "\(typed)|0..<3" }, "Double tapping selects \"Red\": \(contentValue ?? "nil")")
    let (replace, labels) = editMenuItem("Replace…")
    let item = try XCTUnwrap(replace, "The edit menu offers Replace…: \(labels)")
    XCTAssertFalse(labels.contains("Select All"), "The edit menu doesn't offer Select All for a selection: \(labels)")
    snap("edit menu of a word")

    // Replace… lists the words that can replace "Red" under its title, and choosing one replaces it. The words are
    // those that the spell checker guesses, whose order changes with how ready it is, so the first one is chosen.
    item.tap()
    let word = app.collectionViews.buttons.matching(NSPredicate(format: "NOT (label IN %@)", labels)).firstMatch
    XCTAssertTrue(word.waitForExistence(timeout: 5), "Replace… offers words.")
    snap("words of Replace")
    let chosen = word.label
    word.tap()
    XCTAssertTrue(
      waitUntil { self.contentValue == "\(chosen) cat|\(chosen.count)..<\(chosen.count)" },
      "Choosing \"\(chosen)\" replaces \"Red\", with the caret after it: \(contentValue ?? "nil")")
    snap("replaced")
  }

  @MainActor
  func testTappingCaretAtEndShowsEditMenu() throws {
    try beginBox(keyboard: .english)
    // The text ends with a space, so that a tap at the end isn't at the end of a word that the keyboard corrected,
    // where the keyboard selects the word to offer its correction instead.
    typeLetters("Red cat ")
    _ = try waitForCount(characters: 8)
    let typed = try XCTUnwrap(contentValue?.split(separator: "|").first.map(String.init))
    let characters = text.frame
    let window = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
    func tap(_ x: CGFloat) {
      window.withOffset(CGVector(dx: x, dy: characters.midY)).tap()
    }

    // Tapping at the start puts the caret there, and tapping in the space at the end puts it at the end.
    tap(characters.minX + 4)
    XCTAssertTrue(waitUntil { self.contentValue == "\(typed)|0..<0" }, "The caret is at the start: \(contentValue ?? "nil")")
    tap(characters.maxX - 2)
    XCTAssertTrue(waitUntil { self.contentValue == "\(typed)|8..<8" }, "The caret is at the end: \(contentValue ?? "nil")")
    XCTAssertFalse(app.menuItems["Select"].exists)

    // The caret at the end is at the edge of the line, and a finger that taps it touches just outside the line. The
    // tap doesn't end the editing, and shows the edit menu, as on a text view. The test taps after the time of a
    // double tap, since UIKit sometimes takes a tap soon after the one that put the caret there as their double tap.
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
    tap(characters.maxX + 1)
    XCTAssertTrue(app.menuItems["Select"].waitForExistence(timeout: 5), "Tapping the caret shows the edit menu.")
    XCTAssertEqual(contentValue, "\(typed)|8..<8", "The editing goes on.")
    snap("edit menu at the caret")

    // A press on the caret a little longer than a tap begins the loupe, which drags the caret. Letting go without
    // moving it shows the edit menu too, as on a text view. A tap of the test sometimes lasts that long. The test
    // presses after the time of a double tap too, since a press soon after the tap before it doesn't begin the loupe.
    tap(characters.minX + 4)
    XCTAssertTrue(waitUntil { self.contentValue == "\(typed)|0..<0" }, "The caret is at the start: \(contentValue ?? "nil")")
    tap(characters.maxX - 2)
    XCTAssertTrue(waitUntil { self.contentValue == "\(typed)|8..<8" }, "The caret is at the end: \(contentValue ?? "nil")")
    XCTAssertTrue(waitUntil { !self.app.menuItems["Select"].exists }, "Moving the caret hides the edit menu.")
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
    window.withOffset(CGVector(dx: characters.maxX + 1, dy: characters.midY)).press(forDuration: 0.2)
    XCTAssertTrue(app.menuItems["Select"].waitForExistence(timeout: 5), "Pressing the caret shows the edit menu.")
    XCTAssertEqual(contentValue, "\(typed)|8..<8")
    snap("edit menu after pressing the caret")
  }

  @MainActor
  func testHoldingDeleteKeyKeepsTextMarked() throws {
    try beginBox()
    type("か", "な", "さ", "た", "は", "ま", "や", "ら", "あ", "か", "さ")
    let wrapped = try waitForCount(characters: 11)
    XCTAssertGreaterThan(wrapped.lines, 1, "The marked characters wrap into lines.")
    XCTAssertEqual(markedValue, "marked")
    // A key changes the document once, which the view renders into one image unless the next change follows soon.
    // Holding the delete key deletes a character again and again, which changes the document continuously, and the
    // view shows it in layers. The package tests check that the layers of the document are below the caret and the
    // underline.
    deleteKey.press(forDuration: 1.0)
    XCTAssertTrue(
      waitUntil { (self.status?.characters ?? 11) < 11 }, "Holding the delete key deletes marked characters.")
    XCTAssertEqual(markedValue, "marked")
    for index in 0..<10 {
      snap("after deleting \(index)")
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }
    XCTAssertEqual(markedValue, "marked")
    assertFrameAroundText()
  }

  @MainActor
  func testTypingOnPath() throws {
    openDemo()
    let window = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)

    // A tap selects the text, and another one edits it with the caret at its end.
    onArc(-20).tap()
    XCTAssertTrue(app.staticTexts["Drag the handle along the path, or tap the text to type."].waitForExistence(timeout: 5))
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
    onArc(-20).tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "A tap on the text begins the editing.")
    try showEnglishKeyboard()
    XCTAssertTrue(waitUntil { self.contentValue == "Good day|8..<8" }, contentValue ?? "nil")
    typeLetters(" sun ")
    XCTAssertTrue(waitUntil { self.contentValue?.lowercased() == "good day sun |13..<13" }, contentValue ?? "nil")
    snap("typed on the path")

    // Return types nothing, since text on a path is one line.
    let returnKey = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'return'")).firstMatch
    XCTAssertTrue(returnKey.exists)
    returnKey.tap()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
    XCTAssertEqual(contentValue?.lowercased(), "good day sun |13..<13")

    // A double tap selects the word under the finger, and its handle follows the finger along the path.
    onArc(-48).doubleTap()
    XCTAssertTrue(waitUntil { self.contentValue?.hasSuffix("|0..<4") == true }, contentValue ?? "nil")
    snap("selected word on the path")
    let end = app.otherElements["Selection End"].frame
    window.withOffset(CGVector(dx: end.midX, dy: end.midY)).press(forDuration: 0.1, thenDragTo: onArc(20))
    XCTAssertTrue(
      waitUntil { ["|0..<7", "|0..<8", "|0..<9"].contains { self.contentValue?.hasSuffix($0) == true } },
      contentValue ?? "nil")
    snap("dragged handle on the path")

    // A tap in the sun, which the text goes around, ends the editing.
    onArc(0, radius: 0).tap()
    XCTAssertTrue(waitUntil { !self.app.keyboards.firstMatch.exists }, "A tap in the sun ends the editing.")
  }

  @MainActor
  func testMovingTextAlongPath() throws {
    openDemo()
    let handle = app.otherElements["Handle"]
    /// Waits until the handle has a value, which is where on its path the selected text is.
    func assertPlace(_ places: [String], line: UInt = #line) {
      XCTAssertTrue(waitUntil { places.contains(handle.value as? String ?? "") }, "\(handle.value ?? "nil")", line: line)
    }
    /// Drags the handle of the selected text to a coordinate.
    func dragHandle(to end: XCUICoordinate) {
      // The handle follows the text once the view found where it is.
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
      let frame = handle.frame
      app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        .press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    // The button takes the text off the path and puts it on again.
    onArc(-20).tap()
    XCTAssertTrue(app.staticTexts["Drag the handle along the path, or tap the text to type."].waitForExistence(timeout: 5))
    assertPlace(["75% left"])
    app.buttons["Path"].tap()
    assertPlace(["no path"])
    snap("off the path")
    app.buttons["Path"].tap()
    assertPlace(["75% left"])

    // The text follows the handle along the path, and to its other side where the finger leaves it.
    dragHandle(to: onArc(45, radius: 62))
    assertPlace(["87% left", "88% left"])
    snap("moved along the path")
    dragHandle(to: onArc(45, radius: 15))
    assertPlace(["11% right", "12% right", "13% right", "14% right"])
    snap("on the other side of the path")
    let place = try XCTUnwrap(handle.value as? String)

    // The caret is on that side too.
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
    onArc(30, radius: 55).tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "A tap on the text begins the editing.")
    try showEnglishKeyboard()
    XCTAssertTrue(waitUntil { self.contentValue == "Good day|8..<8" }, contentValue ?? "nil")
    typeLetters("s")
    XCTAssertTrue(waitUntil { self.contentValue == "Good days|9..<9" }, contentValue ?? "nil")
    snap("typed on the other side of the path")

    // The button takes the text off the path while it's edited, and undo puts it back.
    app.buttons["Path"].tap()
    assertPlace(["no path"])
    XCTAssertEqual(contentValue, "Good days|9..<9")
    snap("edited off the path")
    app.buttons["Undo"].tap()
    assertPlace([place])
    XCTAssertEqual(contentValue, "Good days|9..<9")
    snap("undone")
  }

  @MainActor
  func testSelectingTextKeepsItsStyle() throws {
    openDemo()
    let picture = app.otherElements["Picture"]
    let outline = app.buttons["Outline"].exists ? app.buttons["Outline"] : app.switches["Outline"]
    var document: String { picture.value as? String ?? "" }
    let original = document
    XCTAssertTrue(original.contains(#"<text fill="white" font-size="24""#), original)

    // The controls show the style of the selected text, which stays as it is.
    onArc(-20).tap()
    XCTAssertTrue(app.staticTexts["Drag the handle along the path, or tap the text to type."].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["24"].waitForExistence(timeout: 5))
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
    XCTAssertEqual(document, original)
    XCTAssertFalse(outline.isSelected)
    snap("selected")

    // A control changes only its part of the style.
    outline.tap()
    XCTAssertTrue(waitUntil { document.contains("stroke: black") }, document)
    XCTAssertTrue(document.contains(#"<text fill="white" font-size="24""#), document)
    snap("outlined")
    outline.tap()
    XCTAssertTrue(waitUntil { !document.contains("stroke: black") }, document)
    app.buttons["Increment"].firstMatch.tap()
    XCTAssertTrue(waitUntil { document.contains(#"<text fill="white" font-size="28""#) }, document)

    // A new text gets the style of the controls.
    onArc(0, radius: 0).tap()
    XCTAssertTrue(app.staticTexts["Tap to add text, drag to add a box of text, or tap a text to select it."].waitForExistence(timeout: 5))
    onArc(180, radius: 150).tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "Adding a text begins its editing.")
    XCTAssertTrue(waitUntil { document.contains(#"<text fill="rgb(255, 255, 255)" font-size="28""#) }, document)
  }

  @MainActor
  func testSharingPicture() throws {
    openDemo()
    for item in ["SVG File", "SVG File with Paths"] {
      app.buttons["Share"].firstMatch.tap()
      let button = app.buttons[item].firstMatch
      XCTAssertTrue(button.waitForExistence(timeout: 5), item)
      button.tap()
      let sheet = app.otherElements["ActivityListView"].firstMatch
      XCTAssertTrue(sheet.waitForExistence(timeout: 20), "The share sheet shows for \(item).")
      XCTAssertTrue(sheet.navigationBars["Picture.svg"].waitForExistence(timeout: 5), "The sheet shares the file for \(item).")
      snap("share sheet of \(item)")
      XCTAssertTrue(closeShareSheet(sheet), "The share sheet closes for \(item).")
    }
  }

  // MARK: - Driving the demo

  /// Closes the share sheet with its close button, or with a tap beside it where it has none, and returns whether it
  /// closed. The sheet can be at the top or at the bottom of the screen.
  ///
  /// On a busy machine, the app below gets a tap beside a sheet that has just come, so this tries again.
  @MainActor
  private func closeShareSheet(_ sheet: XCUIElement) -> Bool {
    for _ in 0..<3 where sheet.exists {
      tapToCloseShareSheet(sheet)
      if sheet.waitForNonExistence(timeout: 10) { return true }
    }
    return !sheet.exists
  }

  @MainActor
  private func tapToCloseShareSheet(_ sheet: XCUIElement) {
    let close = sheet.buttons.matching(
      NSPredicate(format: "identifier == %@ OR label IN %@", "header.closeButton", ["Close", "閉じる"])
    ).firstMatch
    guard !close.exists else {
      close.tap()
      return
    }
    let window = app.windows.firstMatch
    let above = sheet.frame.minY
    let below = window.frame.maxY - sheet.frame.maxY
    // Below the sheet, the tap is under the picture, where it changes nothing if the app gets it.
    let y = above > below ? above / 2 : window.frame.maxY - 40
    window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: sheet.frame.midX, dy: y)).tap()
  }

  /// A keyboard of the screen that a test types with.
  private enum Keyboard {
    case kana, english
  }

  /// Opens the text demo, draws a box of text across the picture, which begins its editing, and shows the kana
  /// keyboard.
  @MainActor
  private func beginBox(keyboard: Keyboard = .kana) throws {
    openDemo()
    let window = app.windows.firstMatch
    window.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))
      .press(forDuration: 0.3, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
    XCTAssertTrue(frame.waitForExistence(timeout: 10), "Drawing a box begins the editing.")
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The keyboard shows for the editing.")
    switch keyboard {
    case .kana: try showKanaKeyboard()
    case .english: try showEnglishKeyboard()
    }
    XCTAssertTrue(waitUntil { !self.frame.frame.isEmpty }, "The box of the edited text shows.")
  }

  /// The coordinate of a point at a distance from the center of the sun, which the text on the path goes around, at an
  /// angle from its top, clockwise. The view shows the picture at its center, and the keyboard can move it.
  @MainActor
  private func onArc(_ degrees: CGFloat, radius: CGFloat = 70) -> XCUICoordinate {
    let angle = degrees * .pi / 180
    let picture = app.otherElements["Picture"].frame
    let scale = min(picture.width / 360, picture.height / 480)
    return app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(
        dx: picture.midX + (80 + radius * sin(angle)) * scale, dy: picture.midY + (-90 - radius * cos(angle)) * scale))
  }

  /// Opens the text demo with the kana and English keyboards.
  @MainActor
  private func openDemo() {
    app = XCUIApplication()
    // The test plan runs the app in English, which leaves the device only an English keyboard. These are the keyboards
    // that scripts/prepare-ui-test-simulator.sh gives the simulator.
    app.launchArguments += ["-AppleKeyboards", #"("ja_JP-Kana@sw=Kana;hw=Automatic", "en_JP@sw=QWERTY;hw=Automatic")"#]
    app.launch()
    app.buttons["Type Text"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Type Text"].waitForExistence(timeout: 10))
  }

  /// Switches to the kana keyboard with the key of the next keyboard, or skips the test where it can't be pressed: on
  /// a simulator whose hardware keyboard is connected, the keyboard of the screen is hidden.
  @MainActor
  private func showKanaKeyboard() throws {
    let next = app.buttons.matching(NSPredicate(format: "label IN %@", ["Next keyboard", "次のキーボード"])).firstMatch
    let kana = app.keyboards.keys["か"]
    for _ in 0..<4 {
      if kana.waitForExistence(timeout: 1) { break }
      guard next.exists else { break }
      next.tap()
    }
    guard kana.exists, app.windows.firstMatch.frame.contains(kana.frame) else {
      throw XCTSkip(
        "The kana keyboard isn't on the screen. On a simulator, disconnect the hardware keyboard with scripts/prepare-ui-test-simulator.sh."
      )
    }
  }

  /// Switches to the English keyboard, or skips the test where it can't be pressed.
  @MainActor
  private func showEnglishKeyboard() throws {
    let next = app.buttons.matching(NSPredicate(format: "label IN %@", ["Next keyboard", "次のキーボード"])).firstMatch
    let q = letterKey("q")
    for _ in 0..<4 {
      if q.waitForExistence(timeout: 1) { break }
      guard next.exists else { break }
      next.tap()
    }
    guard q.exists, app.windows.firstMatch.frame.contains(q.frame) else {
      throw XCTSkip(
        "The English keyboard isn't on the screen. On a simulator, disconnect the hardware keyboard with scripts/prepare-ui-test-simulator.sh."
      )
    }
  }

  /// A key of the English keyboard, whose label is uppercase while the keyboard shifts.
  @MainActor
  private func letterKey(_ letter: Character) -> XCUIElement {
    let label = letter == " " ? "space" : String(letter)
    return app.keyboards.keys.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
  }

  /// Presses the keys of the English keyboard for letters and spaces, as a person does. `typeText` doesn't use the
  /// keys of the screen, and the keyboard doesn't offer corrections of what it types.
  @MainActor
  private func typeLetters(_ text: String) {
    for letter in text {
      letterKey(letter).tap()
    }
  }

  /// Presses keys of the kana keyboard, such as `か`.
  @MainActor
  private func type(_ keys: String...) {
    for key in keys {
      app.keyboards.keys[key].tap()
    }
  }

  @MainActor
  private var deleteKey: XCUIElement {
    app.keyboards.keys.matching(NSPredicate(format: "label IN %@", ["削除", "delete"])).firstMatch
  }

  /// The key at the right of the bottom rows, which commits the marked characters, and starts a line otherwise. Its
  /// label changes with what it does, but it's the rightmost of the keys that are two rows tall.
  @MainActor
  private var returnKey: XCUIElement {
    let keys = app.keyboards.keys.allElementsBoundByIndex
    let rowHeight = keys.map(\.frame.height).min() ?? 0
    return keys.filter { $0.frame.height > rowHeight * 1.5 }.max { $0.frame.minX < $1.frame.minX }
      ?? app.keyboards.keys.element(boundBy: 0)
  }

  // MARK: - Reading the demo

  /// The box that the demo draws around the edited text.
  @MainActor
  private var frame: XCUIElement { app.otherElements["Edit Frame"] }

  /// The rectangle of the characters of the edited text, from its selection rectangles.
  @MainActor
  private var text: XCUIElement { app.otherElements["Edited Text"] }

  /// `marked` while the keyboard marks the characters that it composes.
  @MainActor
  private var markedValue: String? { text.value as? String }

  /// The edited characters and the selection, such as `Red cat receive|0..<3`.
  @MainActor
  private var contentValue: String? { app.otherElements["Edited Content"].value as? String }

  /// Waits until the status of the demo shows a number of characters, and gives the number of lines that it shows.
  @MainActor
  @discardableResult
  private func waitForCount(characters: Int) throws -> (characters: Int, lines: Int) {
    var count: (characters: Int, lines: Int)?
    let found = waitUntil {
      count = self.status
      return count?.characters == characters
    }
    let status = try XCTUnwrap(count, "The demo shows the count of the characters.")
    XCTAssertTrue(found, "The text has \(characters) characters, not \(status.characters).")
    return status
  }

  /// The numbers of characters and lines that the status of the demo shows, such as `5 characters, 2 lines`.
  @MainActor
  private var status: (characters: Int, lines: Int)? {
    let label = app.staticTexts.matching(
      NSPredicate(format: "label MATCHES %@", "^[0-9]+ characters?, [0-9]+ lines?$")
    ).firstMatch
    guard label.exists else { return nil }
    let numbers = label.label.split { !$0.isNumber }.compactMap { Int($0) }
    return numbers.count == 2 ? (numbers[0], numbers[1]) : nil
  }

  /// Waits until the box is around the characters, since the demo draws it after it reads the geometry of the text.
  @MainActor
  private func assertFrameAroundText(file: StaticString = #filePath, line: UInt = #line) {
    var frames = (CGRect.null, CGRect.null)
    let around = waitUntil {
      frames = (self.frame.frame, self.text.frame)
      return !frames.0.isEmpty && !frames.1.isEmpty && frames.0.insetBy(dx: -2, dy: -2).contains(frames.1)
    }
    XCTAssertTrue(around, "The box \(frames.0) is around the characters \(frames.1).", file: file, line: line)
  }

  /// Finds an item of the edit menu, in its row, or in the list of all its items that Next Page at the end of the row
  /// shows. Which items fit in the row depends on the device, such as on a new simulator, whose pasteboard is empty, and
  /// where the row offers AutoFill and not Paste. Returns the item, and the labels of the items in the row and the list.
  @MainActor
  private func editMenuItem(_ label: String) -> (item: XCUIElement?, labels: [String]) {
    guard app.menuItems.firstMatch.waitForExistence(timeout: 5) else { return (nil, []) }
    let row = app.menuItems.allElementsBoundByIndex.map(\.label)
    if row.contains(label) { return (app.menuItems[label], row) }
    let nextPage = app.buttons["Next Page"]
    guard nextPage.exists else { return (nil, row) }
    nextPage.tap()
    let item = app.collectionViews.buttons[label]
    let found = item.waitForExistence(timeout: 5)
    return (found ? item : nil, row + app.collectionViews.buttons.allElementsBoundByIndex.map(\.label))
  }

  /// Waits a few seconds at most until a condition holds, and tells whether it does.
  @MainActor
  private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let end = Date(timeIntervalSinceNow: timeout)
    while Date() < end {
      if condition() { return true }
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    }
    return condition()
  }

  /// Keeps a screenshot for a person to look at, such as at the caret.
  @MainActor
  private func snap(_ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
