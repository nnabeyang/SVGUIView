#if !canImport(UIKit)
import AppKit
import Testing

@testable import SVGUIView

/// Tests that a view follows its window on a Mac.
@MainActor
@Suite("Window on a Mac", .serialized, .endsAfterPatience)
struct WindowTests {
  /// A document whose top half is lime and whose bottom half is blue.
  private static let halves = document(
    ##"<rect width="20" height="10" fill="#0f0"/><rect y="10" width="20" height="10" fill="#00f"/>"##)
  private static let animated = document(
    #"<rect width="20" height="20"><animate attributeName="x" to="20" dur="10s"/></rect>"#)

  private let window = PlatformWindow(frame: CGRect(x: 0, y: 0, width: 40, height: 40))

  private func makeView(_ svg: String, in superview: NSView? = nil) async throws -> (SVGUIView, ManualClock) {
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20), data: Data(svg.utf8))
    let clock = ManualClock()
    view.clock = clock
    view.isReduceMotionEnabled = { false }
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .play)
    if let superview { superview.addSubview(view) } else { window.addSubview(view) }
    view.layoutIfNeeded()
    try await waitForRendering(of: view)
    return (view, clock)
  }

  /// The color at a point of the window, from its top left corner, as the window draws it in the colors of its screen.
  private func color(x: Int, y: Int) throws -> String {
    let content = try #require(window.contentView)
    let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
    content.cacheDisplay(in: content.bounds, to: bitmap)
    let scale = bitmap.pixelsWide / Int(content.bounds.width)
    let color = try #require(bitmap.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.sRGB))
    return switch [color.redComponent, color.greenComponent, color.blueComponent].map({ $0 > 0.5 }) {
    case [false, true, false]: "lime"
    case [false, false, true]: "blue"
    case [false, false, false]: "none"
    default: "\(color)"
    }
  }

  @Test("a document is upright, in the top left corner of a flipped view", arguments: [false, true])
  func isUpright(inLayers: Bool) async throws {
    defer { window.close() }
    // The window draws in the colors of its screen otherwise, where lime isn't only green on a screen of a wide gamut.
    window.colorSpace = .sRGB
    let (view, _) = try await makeView(Self.halves)
    if inLayers {
      view.showsStillFramesInLayers = true
      view.seek(to: .seconds(1))
      try await waitForRendering(of: view)
    }
    let colors = try [4, 15, 30].map { try color(x: 10, y: $0) }
    #expect(colors == ["lime", "blue", "none"])
  }

  @Test("a view renders again for another size, and for a screen of another scale")
  func rendersAgain() async throws {
    defer { window.close() }
    func size(of view: SVGUIView) throws -> [Int] {
      let image = try #require(view.viewLayer.contents) as! CGImage
      return [image.width, image.height]
    }
    let (view, _) = try await makeView(Self.halves)
    let scale = Int(window.backingScaleFactor)
    #expect(try size(of: view) == [20 * scale, 20 * scale])
    view.setFrameSize(NSSize(width: 40, height: 30))
    view.layoutIfNeeded()
    try await waitForRendering(of: view)
    #expect(try size(of: view) == [40 * scale, 30 * scale])
    window.scale = 3
    view.viewDidChangeBackingProperties()
    try await waitForRendering(of: view)
    #expect(try size(of: view) == [120, 90])
  }

  @Test("the animations stop while the view can't be seen, and go on when it can")
  func stopsOutOfSight() async throws {
    defer { window.close() }
    let superview = NSView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
    window.addSubview(superview)
    let (view, clock) = try await makeView(Self.animated, in: superview)
    #expect(clock.isRunning)
    for hides in [true, false, true, false] {
      superview.isHidden = hides
      #expect(clock.isRunning == !hides)
    }
    for isInSight in [false, true, false, true] {
      window.isInSight = isInSight
      #expect(clock.isRunning == isInSight)
    }
    view.removeFromSuperview()
    #expect(!clock.isRunning)
  }

  private func event(_ type: NSEvent.EventType, at location: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
  }

  @Test("a click on a link taps it, where the link is in the flipped view")
  func clicksLink() async throws {
    defer { window.close() }
    let (view, _) = try await makeView(
      document(##"<a href="#top"><rect width="20" height="10"/></a><a href="#bottom"><rect y="10" width="20" height="10"/></a>"##))
    #expect(!view.acceptsFirstMouse(for: nil))
    var links = [String]()
    view.onLinkTap = { links.append($0.href) }
    #expect(view.acceptsFirstMouse(for: nil))
    for (index, y) in [5.0, 15].enumerated() {
      let location = view.convert(CGPoint(x: 10, y: y), to: nil)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        window.sendEvent(try event(type, at: location))
      }
      try await waitUntil("The click tapped \(links)") { links.count == index + 1 }
    }
    #expect(links == ["#top", "#bottom"])
  }

  /// A view that follows the mouse until its button is up, as the table of a `List` does, so that the views in it don't
  /// get the end of a click. The end becomes the current event of the window, since a test process has no events of an
  /// app to wait for.
  private final class TrackingView: NSView {
    var end: NSEvent?

    override func mouseDown(with event: NSEvent) {
      (window as? PlatformWindow)?.trackedEvent = end
    }
  }

  @Test("a click on a link taps it once in a view that follows the mouse, and a drag doesn't")
  func clicksLinkInTrackingView() async throws {
    defer { window.close() }
    let tracking = TrackingView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
    window.addSubview(tracking)
    let (view, _) = try await makeView(
      document(##"<a href="#link"><rect width="20" height="20"/></a>"##), in: tracking)
    var links = 0
    view.onLinkTap = { _ in links += 1 }
    for (distance, expected) in [(0.0, 1), (12, 1), (0, 2)] {
      let start = view.convert(CGPoint(x: 4, y: 10), to: nil)
      let end = CGPoint(x: start.x + distance, y: start.y)
      tracking.end = try event(.leftMouseUp, at: end)
      window.sendEvent(try event(.leftMouseDown, at: start))
      if links < expected { try await waitUntil("The click tapped \(links) times") { links == expected } }
      // A tap that shouldn't come would be found by now, as the document is so small.
      try await Task.sleep(for: .milliseconds(100))
      #expect(links == expected)
    }
  }
}
#endif
