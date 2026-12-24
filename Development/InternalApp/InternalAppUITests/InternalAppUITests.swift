import XCTest

/// Tests that the viewer opens the SVG files of the test suite.
final class InternalAppUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  func testOpeningAFileOfTheTestSuite() throws {
    let app = XCUIApplication()
    app.launch()

    // The folders of the test suite.
    open("custom", in: app)
    open("color", in: app)

    // A comparison of the file, which steps to the next file of the folder.
    open("color-functions", in: app)
    XCTAssertTrue(app.segmentedControls.buttons["SVGView"].exists)
    XCTAssertTrue(app.segmentedControls.buttons["WebView"].exists)
    // The number of the files changes as files are added to the folder.
    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1 / ")).firstMatch.exists)
    app.buttons["Next"].tap()
    XCTAssertTrue(app.navigationBars["color-mix-none"].waitForExistence(timeout: 10))
  }

  /// Opens a folder or a file of the list, and waits for its screen.
  ///
  /// The list lays out its rows after the app launches, and a tap on a row that has no place yet does nothing, so the
  /// row is tapped once it can be.
  @MainActor
  private func open(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let row = app.buttons[name]
    let isHittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: row)
    guard XCTWaiter().wait(for: [isHittable], timeout: 30) == .completed else {
      return XCTFail("The row of \(name) can't be tapped.", file: file, line: line)
    }
    row.tap()
    XCTAssertTrue(
      app.navigationBars[name].waitForExistence(timeout: 30), "\(name) didn't open.", file: file, line: line)
  }
}
