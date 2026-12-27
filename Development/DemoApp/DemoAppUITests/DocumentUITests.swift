import XCTest

/// Tests the demos that read and change a document with the gestures of SwiftUI: a finger that touches, drags and taps
/// the view reaches them, and a fast drag to the right isn't a swipe back.
final class DocumentUITests: XCTestCase {
  private var app: XCUIApplication!

  @MainActor
  override func setUp() async throws {
    continueAfterFailure = false
    app = XCUIApplication()
    app.launch()
  }

  @MainActor
  func testHitTesting() {
    let picture = open("Hit Testing")
    // The middle of the cell of the shapes that overlap, where both are.
    picture.coordinate(withNormalizedOffset: Self.offset(50, 50, in: picture)).tap()
    XCTAssertTrue(app.staticTexts["<rect> #front"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts["<rect> #back"].exists)
    attach("outline")
    drag(picture, from: (30, 60), to: (350, 60), velocity: .fast)
    // The drag ends on the clipped rectangle.
    XCTAssertTrue(app.staticTexts["<rect> #clipped"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.navigationBars["Hit Testing"].exists)
  }

  @MainActor
  func testDrawing() {
    let picture = open("Draw")
    let empty = picture.screenshot().pngRepresentation
    drag(picture, from: (40, 200), to: (360, 200), velocity: .fast)
    XCTAssertTrue(waitForCount(1))
    drag(picture, from: (300, 60), to: (60, 340), velocity: .slow)
    XCTAssertTrue(waitForCount(2))
    picture.coordinate(withNormalizedOffset: Self.offset(330, 330, in: picture)).tap()
    XCTAssertTrue(waitForCount(3))
    XCTAssertTrue(app.navigationBars["Draw and Share"].exists)
    XCTAssertNotEqual(picture.screenshot().pngRepresentation, empty)
    attach("drawing")
    app.buttons["Undo"].tap()
    XCTAssertTrue(waitForCount(2))
    app.buttons["Clear"].tap()
    XCTAssertTrue(waitForCount(0))
  }

  @MainActor
  func testDraggingHandle() throws {
    let picture = open("Drag")
    XCTAssertEqual(try movement().changes, 0)
    // A drag beside the handle, which is in the middle, moves nothing.
    dragHandle(in: picture, from: CGVector(dx: 0.1, dy: 0.5), by: 0.3)
    XCTAssertEqual(try movement().changes, 0)
    // The width of the view in the units of the document of 1000 by 800, which the view fits in its bounds.
    let size = picture.frame.size
    let width = size.width / min(size.width / 1000, size.height / 800)
    // A fast drag to the right isn't a swipe back.
    dragHandle(in: picture, from: CGVector(dx: 0.5, dy: 0.5), by: 0.3)
    XCTAssertEqual(try movement().x, width * 0.3, accuracy: 10)
    XCTAssertTrue(app.navigationBars["Drag a Shape"].exists)
    attach("moved")
    // The handle is where the drag left it.
    dragHandle(in: picture, from: CGVector(dx: 0.8, dy: 0.5), by: -0.6)
    XCTAssertEqual(try movement().x, width * -0.3, accuracy: 10)
    app.switches.firstMatch.switches.firstMatch.tap()
    dragHandle(in: picture, from: CGVector(dx: 0.2, dy: 0.5), by: 0.3)
    XCTAssertEqual(try movement().x, 0, accuracy: 10)
    XCTAssertEqual(try movement().y, 0, accuracy: 10)
    attach("moved back")
  }

  /// Drags a finger to the side from a point of the view, as fractions of the view.
  @MainActor
  private func dragHandle(in picture: XCUIElement, from start: CGVector, by distance: CGFloat) {
    picture.coordinate(withNormalizedOffset: start).press(
      forDuration: 0.1,
      thenDragTo: picture.coordinate(withNormalizedOffset: CGVector(dx: start.dx + distance, dy: start.dy)),
      withVelocity: .fast, thenHoldForDuration: 0.2)
  }

  /// How far the handle of the demo of dragging has moved in the units of its document, and how often the document
  /// changed.
  @MainActor
  private func movement() throws -> (x: Double, y: Double, changes: Int) {
    let numbers = app.staticTexts["Handle Status"].label.matches(of: /-?\d+/).compactMap { Int($0.output) }
    guard numbers.count == 3 else { throw XCTestError(.failureWhileWaiting) }
    return (Double(numbers[0]), Double(numbers[1]), numbers[2])
  }

  /// Opens a demo by the start of its name, and returns its view of the document.
  @MainActor
  private func open(_ name: String) -> XCUIElement {
    let picture = app.descendants(matching: .any)["Picture"].firstMatch
    let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    // The first tap after the launch is lost at times.
    for _ in 0..<3 where !picture.exists {
      link.tap()
      if picture.waitForExistence(timeout: 5) { break }
    }
    XCTAssertTrue(picture.exists)
    return picture
  }

  /// A point of a document of 400 by 400 units in the view that fits it, as a fraction of the view.
  @MainActor
  private static func offset(_ x: CGFloat, _ y: CGFloat, in view: XCUIElement) -> CGVector {
    let size = view.frame.size
    let scale = min(size.width, size.height) / 400
    return CGVector(
      dx: ((size.width - 400 * scale) / 2 + x * scale) / size.width,
      dy: ((size.height - 400 * scale) / 2 + y * scale) / size.height)
  }

  @MainActor
  private func drag(
    _ view: XCUIElement, from start: (CGFloat, CGFloat), to end: (CGFloat, CGFloat), velocity: XCUIGestureVelocity
  ) {
    view.coordinate(withNormalizedOffset: Self.offset(start.0, start.1, in: view)).press(
      forDuration: 0, thenDragTo: view.coordinate(withNormalizedOffset: Self.offset(end.0, end.1, in: view)),
      withVelocity: velocity, thenHoldForDuration: 0)
  }

  @MainActor
  private func waitForCount(_ count: Int) -> Bool {
    app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "Elements: \(count)")).firstMatch
      .waitForExistence(timeout: 10)
  }

  @MainActor
  private func attach(_ name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
