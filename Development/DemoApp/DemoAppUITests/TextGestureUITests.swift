import XCTest

/// Tests the gestures of the text demo around the editing: adding, selecting, moving, turning and wrapping texts, and
/// where the picture is while the keyboard shows. They type with any keyboard, so they also run on simulators without
/// the kana keyboard that `TextEditingUITests` needs.
///
/// They read the document of the demo, which its `Picture` element gives as SVG, and touch the picture at points of the
/// document.
final class TextGestureUITests: XCTestCase {
  private var app: XCUIApplication!

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testMovingAndTurningText() throws {
    openDemo()
    addText("Red cat", at: CGPoint(x: 60, y: 300))

    // The tap that ends the editing leaves the text selected, and adds no other.
    sky.tap()
    assertSelected()
    XCTAssertEqual(texts.count, 2, document)

    // The text follows the finger, from where it touched.
    point(90, 290).press(forDuration: 0.1, thenDragTo: point(150, 250), withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(waitUntil { self.placement.count == 5 }, document)
    XCTAssertEqual(placement[0], 60, accuracy: 4, document)
    XCTAssertEqual(placement[1], -40, accuracy: 4, document)
    XCTAssertEqual(placement[2], 0, document)
    snap("moved")

    // A second drag goes on from there, and a finger outside the text doesn't move it.
    point(150, 250).press(forDuration: 0.1, thenDragTo: point(170, 350), withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(waitUntil { abs(self.placement[0] - 80) < 8 && abs(self.placement[1] - 60) < 8 }, document)
    let moved = placement
    point(100, 100).press(forDuration: 0.1, thenDragTo: point(100, 200), withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertEqual(placement, moved)
    assertSelected()

    // Two fingers turn it about its center.
    picture.rotate(.pi / 6, withVelocity: 1)
    XCTAssertTrue(waitUntil { self.placement[2] > 15 && self.placement[2] < 45 }, document)
    pause()
    XCTAssertEqual(placement[0], moved[0], accuracy: 0.5, "The fingers that turn the text don't move it.")
    XCTAssertEqual(placement[1], moved[1], accuracy: 0.5, "The fingers that turn the text don't move it.")
    XCTAssertEqual(placement[3], moved[3])
    snap("turned")

    // A tap on the turned text edits it with the caret at its end.
    let center = CGPoint(x: placement[0] + placement[3], y: placement[1] + placement[4])
    point(center.x, center.y).tap()
    XCTAssertTrue(waitUntil { self.content == "Red cat|7..<7" }, content ?? "nil")
    app.typeText("s")
    XCTAssertTrue(waitUntil { self.content == "Red cats|8..<8" }, content ?? "nil")
    snap("edited")
  }

  @MainActor
  func testDoubleTappingTextEditsIt() throws {
    openDemo()
    addText("Red cat", at: CGPoint(x: 60, y: 300))
    sky.tap()
    assertSelected()
    pause()
    sky.tap()
    assertNothingSelected()
    pause()

    point(90, 290).doubleTap()
    XCTAssertTrue(waitUntil { self.content == "Red cat|7..<7" }, content ?? "nil")
    // The gestures of the demo leave the taps and the drags in the edited text to its editing.
    pause()
    point(90, 290).doubleTap()
    XCTAssertTrue(waitUntil { self.content == "Red cat|0..<3" }, content ?? "nil")
    pause()
    let before = document
    point(178, 290).tap()
    XCTAssertTrue(waitUntil { self.content == "Red cat|7..<7" }, content ?? "nil")
    XCTAssertEqual(document, before)
  }

  @MainActor
  func testTappingTwoPlacesQuicklyIsTwoTaps() throws {
    openDemo()
    // The first tap selects the text over the sun, and the second one, away from it, can deselect it. A double tap where
    // the second one is would do nothing.
    let hint = app.staticTexts["Tap to add text, or drag to add a box of text."]
    XCTAssertTrue(hint.exists)
    let (first, second) = (point(260, 80), point(80, 300))
    first.tap()
    second.tap()
    XCTAssertTrue(hint.waitForNonExistence(timeout: 5), "The first tap selects the text.")
    XCTAssertEqual(texts.count, 1, document)
  }

  @MainActor
  func testLeavingTextEmptyRemovesIt() throws {
    openDemo()
    point(80, 300).tap()
    XCTAssertTrue(waitUntil { self.content == "|0..<0" }, content ?? "nil")
    XCTAssertEqual(texts.count, 2, document)
    sky.tap()
    assertNothingSelected()
    XCTAssertEqual(texts.count, 1, document)

    // Undo has nothing to put back.
    XCTAssertFalse(app.buttons["Undo"].isEnabled)

    // Undoing the text that is added removes it while it's edited.
    pause()
    point(80, 300).tap()
    XCTAssertTrue(waitUntil { self.content == "|0..<0" }, content ?? "nil")
    app.buttons["Undo"].tap()
    XCTAssertTrue(waitUntil { self.texts.count == 1 }, document)
    XCTAssertTrue(waitUntil { !self.app.keyboards.firstMatch.exists })
  }

  @MainActor
  func testChangingWidthOfLines() throws {
    openDemo()
    // A drag across the picture adds a text whose lines wrap in the box.
    point(60, 250).press(forDuration: 0.1, thenDragTo: point(240, 300), withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(waitUntil { self.content == "|0..<0" }, content ?? "nil")
    app.typeText("Red cat runs")
    XCTAssertTrue(waitUntil { self.content?.hasPrefix("Red cat runs|") == true }, content ?? "nil")
    let drawn = try XCTUnwrap(inlineSize, document)
    XCTAssertEqual(drawn, 180, accuracy: 6)
    sky.tap()
    assertSelected()

    // The handle at the side of the text changes the width, once in the undo stack.
    pause()
    let start = handle
    start.press(
      forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 60 * scale, dy: 0)), withVelocity: .slow,
      thenHoldForDuration: 0.2)
    XCTAssertTrue(waitUntil { abs((self.inlineSize ?? 0) - drawn - 60) < 6 }, document)
    snap("wider")
    app.buttons["Undo"].tap()
    XCTAssertTrue(waitUntil { abs((self.inlineSize ?? 0) - drawn) < 0.01 }, document)

    // A double tap on the handle makes the lines not wrap, which undo puts back.
    pause()
    handle.doubleTap()
    XCTAssertTrue(waitUntil { self.inlineSize == nil }, document)
    assertSelected()
    snap("not wrapped")
    app.buttons["Undo"].tap()
    XCTAssertTrue(waitUntil { abs((self.inlineSize ?? 0) - drawn) < 0.01 }, document)
  }

  @MainActor
  func testPictureMovesAboveKeyboard() throws {
    openDemo()
    let place = picture.frame
    point(60, 450).tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
    app.typeText("Red cat")
    XCTAssertTrue(waitUntil { self.content == "Red cat|7..<7" }, content ?? "nil")
    let text = app.otherElements["Edited Text"]
    XCTAssertTrue(
      waitUntil { text.frame.maxY < self.app.keyboards.firstMatch.frame.minY }, "\(text.frame) \(app.keyboards.firstMatch.frame)")
    XCTAssertTrue(waitUntil { self.picture.frame.minY < place.minY - 1 }, "\(picture.frame) \(place)")
    // The picture moves with an animation.
    pause()
    snap("above the keyboard")

    // The controls are over the picture that moved, and the points of the picture move with it.
    app.buttons["Undo"].tap()
    XCTAssertTrue(waitUntil { self.content != "Red cat|7..<7" }, content ?? "nil")
    pause()
    point(62, 440).tap()
    XCTAssertTrue(waitUntil { self.content?.hasSuffix("|0..<0") == true }, content ?? "nil")
    point(300, 300).tap()
    XCTAssertTrue(waitUntil { abs(self.picture.frame.minY - place.minY) < 0.1 }, "\(picture.frame) \(place)")
    assertSelected()

    // A text above the keyboard doesn't move the picture.
    pause()
    point(300, 300).tap()
    assertNothingSelected()
    pause()
    point(60, 60).tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
    pause()
    XCTAssertEqual(picture.frame.minY, place.minY, accuracy: 0.1)
  }

  @MainActor
  func testHandleFollowsPictureThatChangesItsSize() throws {
    openDemo()
    point(260, 80).tap()
    // The text is centered at the top of the circle around the sun, where its handle is.
    func assertHandle(line: UInt = #line) {
      let handle = app.otherElements["Handle"]
      var frames = (CGRect.null, CGRect.null)
      XCTAssertTrue(
        waitUntil {
          frames = (handle.frame, CGRect(origin: self.point(260, 88).screenPoint, size: .zero))
          return abs(frames.0.midX - frames.1.minX) < 2 && abs(frames.0.midY - frames.1.minY) < 2
        }, "\(frames)", line: line)
    }
    assertHandle()
    let width = picture.frame.width
    app.buttons["Width"].tap()
    XCTAssertTrue(waitUntil { self.picture.frame.width < width })
    assertHandle()
    snap("narrow")
    app.buttons["Width"].tap()
    XCTAssertTrue(waitUntil { self.picture.frame.width == width })
    assertHandle()
  }

  @MainActor
  func testClosingDemoWhileEditing() throws {
    openDemo()
    addText("Red cat", at: CGPoint(x: 60, y: 300))
    // A closed iPhone Duo shows the back button beside the content, not in the navigation bar. The button has no
    // identifier before iOS 26.
    let back = app.buttons["BackButton"].firstMatch
    (back.exists ? back : app.navigationBars.buttons.firstMatch).tap()
    XCTAssertTrue(app.navigationBars["Type Text"].waitForNonExistence(timeout: 5))
    XCTAssertTrue(waitUntil { !self.app.keyboards.firstMatch.exists })
    app.buttons["Type Text"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Type Text"].waitForExistence(timeout: 10))
    addText("Blue", at: CGPoint(x: 60, y: 300))
  }

  @MainActor
  func testSwipingOverSelectedTextMovesIt() throws {
    openDemo()
    addText("Red cat", at: CGPoint(x: 60, y: 300))
    sky.tap()
    assertSelected()
    pause()
    // A swipe to the right goes back in the navigation, but not from the text that the finger moves.
    point(90, 290).press(forDuration: 0, thenDragTo: point(250, 292), withVelocity: .fast, thenHoldForDuration: 0)
    XCTAssertTrue(waitUntil { self.placement.first ?? 0 > 100 }, document)
    pause()
    XCTAssertTrue(app.navigationBars["Type Text"].exists)
  }

  @MainActor
  func testSwipingOutsideSelectedTextGoesBack() throws {
    // From iOS 26, a swipe to the right goes back in the navigation from anywhere that no gesture of the app takes it.
    let goesBack = if #available(iOS 26, *) { true } else { false }
    func swipe(_ name: String, y: CGFloat, goesBack: Bool, open: () -> Void) {
      openDemo()
      open()
      pause()
      // The navigation goes back only if the finger crosses about half of the screen, which can be wider than the
      // picture. The finger starts at the left of the picture, just inside the texts that the test adds.
      let start = point(65, y)
      let window = app.windows.firstMatch
      let end = window.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: window.frame.width * 0.95, dy: start.screenPoint.y + 4))
      // On a device, the navigation often follows the finger and still doesn't go back when it lifts, also where the
      // finger is outside the picture. Another swipe does, unless a gesture of the demo takes the finger every time.
      for _ in 0..<(goesBack ? 5 : 1) where app.navigationBars["Type Text"].exists {
        start.press(forDuration: 0, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        pause()
      }
      XCTAssertEqual(!app.navigationBars["Type Text"].exists, goesBack, name)
      app.terminate()
    }
    // With nothing selected, the finger draws a box for a text.
    swipe("nothing selected", y: 400, goesBack: false) {}
    swipe("selected, outside", y: 400, goesBack: goesBack) { point(260, 80).tap() }
    // The text is at the top of the picture, so that the picture doesn't move up for the keyboard, which would put the
    // finger elsewhere in the picture or on the keyboard.
    let location = CGPoint(x: 60, y: 100)
    swipe("editing, outside", y: 160, goesBack: goesBack) { addText("Red cat", at: location) }
    swipe("editing, in the text", y: 92, goesBack: goesBack) { addText("Red cat runs", at: location) }
  }

  // MARK: - Driving the demo

  @MainActor
  private func openDemo() {
    app = XCUIApplication()
    app.launch()
    app.buttons["Type Text"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Type Text"].waitForExistence(timeout: 10))
    XCTAssertTrue(waitUntil { self.texts.count == 1 }, document)
  }

  /// Taps a point of the document without a text, and types a text there.
  @MainActor
  private func addText(_ text: String, at location: CGPoint) {
    point(location.x, location.y).tap()
    XCTAssertTrue(waitUntil { self.content == "|0..<0" }, "A tap adds a text: \(content ?? "nil")")
    app.typeText(text)
    XCTAssertTrue(waitUntil { self.content == "\(text)|\(text.count)..<\(text.count)" }, content ?? "nil")
  }

  /// Waits for longer than the time between the taps of a double tap, and for the frame of the selected text.
  @MainActor
  private func pause() {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
  }

  /// The coordinate of a point of the document, which the view shows at its center.
  @MainActor
  private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
    let frame = picture.frame
    return app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: frame.midX + (x - 180) * scale, dy: frame.midY + (y - 240) * scale))
  }

  /// A point of the document without a text, for a tap that ends the editing. It's close enough to the texts that the
  /// tests add to stay on a small screen, where the demo moves the picture up so that the keyboard doesn't cover them.
  @MainActor
  private var sky: XCUICoordinate { point(320, 220) }

  /// The points of the screen in a unit of the document.
  @MainActor
  private var scale: CGFloat {
    let frame = picture.frame
    return min(frame.width / 360, frame.height / 480)
  }

  // MARK: - Reading the demo

  @MainActor
  private var picture: XCUIElement { app.otherElements["Picture"] }

  /// The document as SVG.
  @MainActor
  private var document: String { picture.value as? String ?? "" }

  /// The `text` elements of the document, as the SVG of each.
  @MainActor
  private var texts: [Substring] {
    document.matches(of: /(?s)<text [^>]*?(?:\/>|>.*?<\/text>)/).map(\.output)
  }

  /// The numbers of the `transform` attribute of the last text: where it's moved, its angle and its center.
  @MainActor
  private var placement: [Double] {
    guard let transform = texts.last?.firstMatch(of: /transform="([^"]*)"/)?.output.1 else { return [] }
    return transform.matches(of: /-?[0-9.]+(?:e-?[0-9]+)?/).compactMap { Double($0.output) }
  }

  /// The width that the lines of the last text wrap in, or `nil` if they don't wrap.
  @MainActor
  private var inlineSize: Double? {
    texts.last?.firstMatch(of: /inline-size[:=" ]+([0-9.]+)/).flatMap { Double($0.output.1) }
  }

  /// The edited characters and the selection, such as `Red cat|7..<7`, or `nil` while no text is edited.
  @MainActor
  private var content: String? {
    let content = app.otherElements["Edited Content"]
    return content.exists ? content.value as? String : nil
  }

  /// The center of the handle of the selected text.
  @MainActor
  private var handle: XCUICoordinate {
    let frame = app.otherElements["Handle"].frame
    return app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
  }

  @MainActor
  private func assertSelected(line: UInt = #line) {
    let status = app.staticTexts["Drag or turn the text, drag the handle to wrap it, or tap it to type."]
    XCTAssertTrue(status.waitForExistence(timeout: 5), "The text is selected.", line: line)
  }

  @MainActor
  private func assertNothingSelected(line: UInt = #line) {
    let status = app.staticTexts["Tap to add text, drag to add a box of text, or tap a text to select it."]
    XCTAssertTrue(status.waitForExistence(timeout: 5), "No text is selected.", line: line)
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

  /// Keeps a screenshot for a person to look at.
  @MainActor
  private func snap(_ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
