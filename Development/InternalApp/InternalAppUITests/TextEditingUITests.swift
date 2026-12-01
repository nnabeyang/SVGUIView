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

  // MARK: - Driving the demo

  /// Opens the text demo, draws a box of text across the picture, which begins its editing, and shows the kana
  /// keyboard.
  @MainActor
  private func beginBox() throws {
    app = XCUIApplication()
    // The test plan runs the app in English, which leaves the device only an English keyboard.
    app.launchArguments += ["-AppleKeyboards", #"("ja_JP-Kana@sw=Kana;hw=Automatic", "en_US@sw=QWERTY;hw=Automatic")"#]
    app.launch()
    app.buttons["Type Text"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Type Text"].waitForExistence(timeout: 10))
    let window = app.windows.firstMatch
    window.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))
      .press(forDuration: 0.3, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "Drawing a box begins the editing.")
    try showKanaKeyboard()
    XCTAssertTrue(waitUntil { !self.frame.frame.isEmpty }, "The box of the edited text shows.")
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
