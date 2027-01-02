import XCTest

/// Tests that a person taps the links and the animations of a document in views that scroll and that have gestures of
/// their own, as the package tests can't: they call what the gesture of the view does, and the other gestures aren't
/// there.
///
/// The tests check the counts that the link demo shows.
final class LinkUITests: XCTestCase {
  private var app: XCUIApplication!

  @MainActor
  override func setUp() async throws {
    continueAfterFailure = false
    app = XCUIApplication()
    app.launch()
    // The first tap after the launch is lost at times.
    for _ in 0..<3 where !document("Alone").exists {
      app.buttons["Links"].firstMatch.tap()
      if document("Alone").waitForExistence(timeout: 5) { break }
    }
    XCTAssertTrue(document("Alone").exists)
  }

  @MainActor
  func testTappingLink() {
    tap("Alone", at: Self.middle)
    tap("Alone", at: Self.link)
    XCTAssertTrue(waitForText("Links: 1", in: "Alone Links"))
    XCTAssertEqual(app.staticTexts["Last Link"].label, "https://example.com/page")
    // A link to an animation begins it, and isn't given to the app.
    tap("Alone", at: Self.animation)
    tap("Alone", at: Self.link)
    XCTAssertTrue(waitForText("Links: 2", in: "Alone Links"))
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = "faded in"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  @MainActor
  func testTappingAnimation() {
    // Each tap turns the outline of the circle on or off, after it bounces. The clock of the view stops while it's off.
    let off = document("Alone").screenshot()
    for isOn in [true, false, true] {
      tap("Alone", at: Self.middle)
      let changed = XCTNSPredicateExpectation(
        predicate: NSPredicate { document, _ in
          // The element isn't found at times on a busy machine, where a screenshot of it would fail the test.
          guard let document = document as? XCUIElement, document.exists else { return false }
          return (document.screenshot().pngRepresentation != off.pngRepresentation) == isOn
        }, object: document("Alone"))
      XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed, isOn ? "on" : "off")
      // The circle has stopped bouncing after a second.
      Thread.sleep(forTimeInterval: 1)
      let screenshot = document("Alone").screenshot()
      XCTAssertEqual(screenshot.pngRepresentation != off.pngRepresentation, isOn)
      let attachment = XCTAttachment(screenshot: screenshot)
      attachment.name = isOn ? "outline on" : "outline off"
      attachment.lifetime = .keepAlways
      add(attachment)
    }
    // What a click begins isn't a link, which the app would be told about.
    tap("Alone", at: Self.link)
    XCTAssertTrue(waitForText("Links: 1", in: "Alone Links"))
  }

  @MainActor
  func testScrollingFromLinkDoesNotTapIt() {
    let start = document("Gesture").coordinate(withNormalizedOffset: Self.link)
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -150)))
    XCTAssertEqual(app.staticTexts["Gesture Links"].label, "Links: 0")
    XCTAssertEqual(app.staticTexts["Gesture View"].label, "View: 0")
    // The list scrolled, and a tap still finds the link.
    tap("Gesture", at: Self.link)
    XCTAssertTrue(waitForText("Links: 1", in: "Gesture Links"))
  }

  @MainActor
  func testTapGestureOfAppGetsEveryTap() {
    tap("Gesture", at: Self.middle)
    XCTAssertTrue(waitForText("View: 1", in: "Gesture View"))
    XCTAssertEqual(app.staticTexts["Gesture Links"].label, "Links: 0")
    tap("Gesture", at: Self.link)
    XCTAssertTrue(waitForText("Links: 1", in: "Gesture Links"))
    XCTAssertTrue(waitForText("View: 2", in: "Gesture View"))
  }

  @MainActor
  func testTappingButtonWithDocument() {
    let button = app.buttons["Image Button"].firstMatch
    let count = app.staticTexts["Button Taps"]
    // The list makes the rows as they come onto the screen.
    for _ in 0..<5 where !(button.exists && button.isHittable && count.exists && count.isHittable) {
      app.swipeUp(velocity: .slow)
    }
    XCTAssertTrue(waitForText("Button: 0", in: "Button Taps"))
    for taps in 1...2 {
      button.tap()
      XCTAssertTrue(waitForText("Button: \(taps)", in: "Button Taps"))
    }
  }

  // The places of the links in the document, which fits the height or the width of its view.
  private static let link = CGVector(dx: 0.2, dy: 0.5)
  private static let middle = CGVector(dx: 0.5, dy: 0.5)
  private static let animation = CGVector(dx: 0.8, dy: 0.5)

  @MainActor
  private func document(_ name: String) -> XCUIElement {
    app.descendants(matching: .any)["\(name) Document"].firstMatch
  }

  @MainActor
  private func tap(_ name: String, at place: CGVector) {
    document(name).coordinate(withNormalizedOffset: place).tap()
  }

  @MainActor
  private func waitForText(_ text: String, in identifier: String) -> Bool {
    let predicate = NSPredicate(format: "label == %@", text)
    let expectation = XCTNSPredicateExpectation(predicate: predicate, object: app.staticTexts[identifier])
    return XCTWaiter.wait(for: [expectation], timeout: 10) == .completed
  }
}
