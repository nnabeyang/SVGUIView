import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

#if canImport(UIKit)
import UIKit
#endif

/// Tests what taps on the links of a document do.
@MainActor
@Suite("Link taps", .serialized, .endsAfterPatience)
struct LinkTapTests {
  /// The links that a view told its app about.
  @MainActor
  private final class Taps {
    var links = [SVGUIView.Link]()
    var hrefs: [String] { links.map(\.href) }
  }

  private static let animated =
    ##"<rect id="square" width="200" height="50" fill="black"><animate id="fade" attributeName="fill" to="lime" "##
    + ##"begin="indefinite" dur="2s" fill="freeze"/></rect><a href="#fade"><rect y="50" width="200" height="50"/></a>"##

  /// A view of 200 by 100 that shows a document of the content, whose links the returned object collects.
  private func view(
    _ content: String, baseURL: URL? = nil, animation: SVGUIViewConfiguration.AnimationMode = .paused
  ) -> (SVGUIView, Taps) {
    let view = SVGUIView(data: Self.data(content), baseURL: baseURL)
    view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
    view.isReduceMotionEnabled = { false }
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: animation)
    let taps = Taps()
    view.onLinkTap = { taps.links.append($0) }
    return (view, taps)
  }

  private static func data(_ content: String) -> Data {
    Data(
      (#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 200 100">"#
        + content + "</svg>").utf8)
  }

  private func fill(_ view: SVGUIView) throws -> String? {
    try #require(view.document.element(id: "square")).computedStyle.property("fill")
  }

  @Test("a tap on a link tells the app about it, and a tap elsewhere doesn't")
  func link() async throws {
    let (view, taps) = view(
      #"<a id="l" href="https://example.com/a?b#c" target="_blank"><g><rect width="100" height="100"/></g></a>"#
        + #"<a><rect x="150" width="50" height="100"/></a>"#)
    await view.tap(at: CGPoint(x: 120, y: 50))
    // An element without an href isn't a link.
    await view.tap(at: CGPoint(x: 175, y: 50))
    #expect(taps.links.isEmpty)
    await view.tap(at: CGPoint(x: 50, y: 50))
    let link = try #require(taps.links.first)
    #expect(taps.links.count == 1)
    #expect(link.element == view.document.element(id: "l"))
    #expect(link.href == "https://example.com/a?b#c")
    #expect(link.url == URL(string: "https://example.com/a?b#c"))
    #expect(link.target == "_blank")
  }

  @Test("a view without a handler gets no touches for the links that only an app can follow")
  func disabledByDefault() {
    let (view, _) = view(#"<a href="https://example.com"><rect width="100" height="100"/></a>"#)
    #expect(view.respondsToTaps)
    view.onLinkTap = nil
    #expect(!view.respondsToTaps)
    #expect(SVGUIView().onLinkTap == nil)
    // An animation in the document is begun without a handler, and other targets in it aren't followed.
    let (animated, _) = self.view(Self.animated)
    animated.onLinkTap = nil
    #expect(animated.respondsToTaps)
    let (inner, _) = self.view(Self.animated.replacing("#fade", with: "#square"))
    inner.onLinkTap = nil
    #expect(!inner.respondsToTaps)
  }

  @Test("the view follows the links that changes of the document add and remove")
  func changes() async throws {
    let (view, taps) = view(#"<a id="l"><rect id="r" width="100" height="100"/></a>"#)
    #expect(!view.respondsToTaps)
    let element = try #require(view.document.element(id: "l"))
    element.setAttribute("href", to: "https://example.com/new")
    #expect(view.respondsToTaps)
    await view.tap(at: CGPoint(x: 50, y: 50))
    #expect(taps.hrefs == ["https://example.com/new"])
    element.remove()
    #expect(!view.respondsToTaps)
  }

  @Test(
    "the URL of a link is relative to the base URL",
    arguments: [
      ("b.html", "https://example.com/dir/a.svg", "https://example.com/dir/b.html"),
      (" b.html\n", "https://example.com/dir/a.svg", "https://example.com/dir/b.html"),
      ("#part", "https://example.com/dir/a.svg", "https://example.com/dir/a.svg#part"),
      ("", "https://example.com/dir/a.svg", "https://example.com/dir/a.svg"),
      ("b.html", nil, nil), ("#part", nil, nil), ("", nil, nil),
      ("mailto:a@example.com", nil, "mailto:a@example.com"),
      ("javascript:alert(1)", "https://example.com/a.svg", "javascript:alert(1)"),
    ] as [(String, String?, String?)])
  func urls(href: String, base: String?, expected: String?) async throws {
    let (view, taps) = view(
      #"<a id="l" href="x"><rect width="100" height="100"/></a>"#, baseURL: base.flatMap(URL.init(string:)))
    try #require(view.document.element(id: "l")).setAttribute("href", to: href)
    await view.tap(at: CGPoint(x: 50, y: 50))
    let link = try #require(taps.links.first)
    #expect(link.href == href)
    #expect(link.url?.absoluteString == expected)
  }

  @Test("xlink:href makes a link, and href wins over it")
  func xlink() async {
    let (view, taps) = view(
      #"<a xlink:href="https://example.com/x"><rect width="100" height="100"/></a>"#
        + #"<a xlink:href="https://example.com/x" href="https://example.com/h"><rect x="100" width="100" height="100"/></a>"#)
    await view.tap(at: CGPoint(x: 50, y: 50))
    await view.tap(at: CGPoint(x: 150, y: 50))
    #expect(taps.hrefs == ["https://example.com/x", "https://example.com/h"])
  }

  @Test("only the frontmost shape is tapped, where its pointer-events targets it")
  func frontmost() async {
    let (view, taps) = view(
      #"<a href="https://example.com"><rect width="200" height="100"/></a>"#
        + #"<rect width="50" height="100"/><rect x="50" width="50" height="100" pointer-events="none"/>"#)
    await view.tap(at: CGPoint(x: 25, y: 50))
    #expect(taps.links.isEmpty)
    await view.tap(at: CGPoint(x: 75, y: 50))
    #expect(taps.links.count == 1)
  }

  @Test("the outermost of nested links is followed")
  func nested() async {
    let (view, taps) = view(
      #"<a href="https://example.com/outer"><a href="https://example.com/inner"><rect width="100" height="100"/></a></a>"#
        + #"<a><a href="https://example.com/only"><rect x="100" width="100" height="100"/></a></a>"#)
    await view.tap(at: CGPoint(x: 50, y: 50))
    await view.tap(at: CGPoint(x: 150, y: 50))
    #expect(taps.hrefs == ["https://example.com/outer", "https://example.com/only"])
  }

  @Test("a link in text is followed over its glyphs")
  func text() async throws {
    let (view, taps) = view(
      ##"<text x="0" y="60" font-size="40">AB<a href="https://example.com"><tspan id="s">CD</tspan></a></text>"##)
    let box = try #require(await view.document.element(id: "s")?.boundingBox())
    await view.tap(at: CGPoint(x: 5, y: 50))
    #expect(taps.links.isEmpty)
    await view.tap(at: CGPoint(x: box.midX, y: box.midY))
    #expect(taps.links.count == 1)
  }

  @Test("the links in the content of use elements and around them are followed")
  func use() async {
    let (view, taps) = view(
      ##"<defs><a href="https://example.com/outside"><g id="g"><a href="https://example.com/in"><rect width="20" height="20"/></a>"##
        + ##"<rect x="20" width="20" height="20"/></g></a><use id="u" href="#g"/></defs>"##
        + ##"<a href="https://example.com/around"><use href="#u"/></a><use href="#u" y="50"/>"##)
    await view.tap(at: CGPoint(x: 10, y: 10))
    #expect(taps.hrefs == ["https://example.com/in"])
    await view.tap(at: CGPoint(x: 30, y: 10))
    #expect(taps.hrefs.last == "https://example.com/around")
    await view.tap(at: CGPoint(x: 10, y: 60))
    #expect(taps.hrefs.last == "https://example.com/in")
    // The ancestors of the referenced element aren't in the content.
    await view.tap(at: CGPoint(x: 30, y: 60))
    #expect(taps.links.count == 3)
  }

  @Test("a tap on a link to an animation begins it at the time of the tap, and doesn't call the handler")
  func animation() async throws {
    let (view, taps) = view(Self.animated)
    view.seek(to: .seconds(5))
    #expect(try fill(view) == "rgb(0, 0, 0)")
    await view.tap(at: CGPoint(x: 100, y: 75))
    view.seek(to: .seconds(6))
    #expect(try fill(view) == "rgb(0, 128, 0)")
    view.seek(to: .seconds(7))
    #expect(try fill(view) == "rgb(0, 255, 0)")
    #expect(taps.links.isEmpty)
  }

  @Test("a second tap moves the timeline to where the animation began, and what followed plays again")
  func rewinds() async throws {
    let (view, _) = view(
      Self.animated.replacing(
        "</rect>",
        with: ##"<animate id="out" attributeName="fill" to="red" begin="indefinite" dur="2s" fill="freeze"/></rect>"##)
        + ##"<a href="#out"><rect x="100" y="50" width="100" height="50"/></a>"##)
    let (fade, out) = (CGPoint(x: 50, y: 75), CGPoint(x: 150, y: 75))
    view.seek(to: .seconds(1))
    await view.tap(at: fade)
    view.seek(to: .seconds(4))
    await view.tap(at: out)
    view.seek(to: .seconds(6))
    #expect(try fill(view) == "rgb(255, 0, 0)")
    await view.tap(at: fade)
    #expect(view.currentTime == .seconds(1))
    #expect(try fill(view) == "rgb(0, 0, 0)")
    view.seek(to: .seconds(3))
    #expect(try fill(view) == "rgb(0, 255, 0)")
    view.seek(to: .seconds(6))
    #expect(try fill(view) == "rgb(255, 0, 0)")
    // The animation is active, so the timeline moves to the begin of its current interval.
    view.seek(to: .seconds(2))
    await view.tap(at: fade)
    #expect(view.currentTime == .seconds(1))
  }

  @Test(
    "a link to an animation with a begin time moves the timeline to it",
    arguments: [
      // The begin of the active interval, the earliest begin after an interval and before one, and never before zero.
      ("1s;5s", 5.5, 5.0), ("1s;5s", 3.0, 1.0), ("4s", 1.0, 4.0), ("-1s", 5.0, 0.0),
      ("indefinite", 5.0, 5.0), ("other.end+1s", 0.5, 4.0),
    ])
  func seeks(begin: String, tapped: Double, expected: Double) async {
    let (view, _) = view(
      Self.animated.replacing("indefinite", with: begin)
        + ##"<g opacity="1"><animate id="other" attributeName="opacity" to="1" begin="1s" dur="2s"/></g>"##)
    view.seek(to: .seconds(tapped))
    await view.tap(at: CGPoint(x: 100, y: 75))
    #expect(view.currentTime == .seconds(expected))
  }

  @Test("a view that shows time zero as a still image doesn't begin animations")
  func still() async throws {
    let (none, _) = view(Self.animated, animation: .none)
    await none.tap(at: CGPoint(x: 100, y: 75))
    none.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .paused)
    none.seek(to: .seconds(5))
    #expect(try fill(none) == "rgb(0, 0, 0)")

    let (reduced, _) = view(Self.animated)
    reduced.isReduceMotionEnabled = { true }
    await reduced.tap(at: CGPoint(x: 100, y: 75))
    reduced.isReduceMotionEnabled = { false }
    reduced.seek(to: .seconds(5))
    #expect(try fill(reduced) == "rgb(0, 0, 0)")
  }

  @Test("a tap does nothing once the view shows other data, or the tapped element is removed")
  func changesWhileFinding() async throws {
    let content = #"<a id="l" href="https://example.com"><rect width="200" height="100"/></a>"#
    let (view, taps) = view(content)
    let tap = Task { await view.tap(at: CGPoint(x: 50, y: 50)) }
    await Task.yield()
    view.data = Self.data(content + "<g/>")
    await tap.value
    #expect(taps.links.isEmpty)

    let second = Task { await view.tap(at: CGPoint(x: 50, y: 50)) }
    await Task.yield()
    try #require(view.document.element(id: "l")).remove()
    await second.value
    #expect(taps.links.isEmpty)
  }

  #if canImport(UIKit)
  @Test("links aren't followed while a text is edited")
  func editing() async throws {
    let window = TestWindow(width: 200, height: 100)
    let (view, taps) = view(
      #"<a href="https://example.com"><rect width="200" height="50"/></a><text id="t" y="90">a</text>"#)
    window.addSubview(view)
    #expect(await view.beginTextEditing(of: try #require(view.document.element(id: "t"))))
    #expect(!view.respondsToTaps)
    await view.tap(at: CGPoint(x: 50, y: 25))
    #expect(taps.links.isEmpty)
    view.endTextEditing()
    await view.tap(at: CGPoint(x: 50, y: 25))
    #expect(taps.links.count == 1)
  }
  #endif

  @Test("finding whether a touch can be for a link is quick in a deep document and in one with many links")
  func largeDocuments() {
    // Every touch asks on the main actor. The limit is far from both the time it takes and the time that looking at
    // the elements again for each level or link would take.
    let depth = 24
    let deep = Self.animated.replacing("<rect id=", with: String(repeating: "<g>", count: depth) + "<rect id=")
      .replacing("</rect>", with: "</rect>" + String(repeating: "</g>", count: depth))
    let many = (0..<1000).map { ##"<a href="#e\##($0)"><rect id="e\##($0)" width="1" height="1"/></a><g/><g/>"## }.joined()
    for (content, expected) in [(deep, true), (many + "<g><set/></g>", false)] {
      let (view, _) = view(content)
      view.onLinkTap = nil
      var responds: Bool?
      let time = ContinuousClock().measure { responds = view.respondsToTaps }
      #expect(responds == expected)
      #expect(time < .milliseconds(200))
    }
  }

  #if canImport(UIKit)
  @Test("the gesture takes touches only for links, and leaves them to the other gestures and the views")
  func gesture() {
    let (view, _) = view(#"<a href="https://example.com"><rect width="100" height="100"/></a>"#)
    let gesture = view.linkTaps.gesture
    #expect(view.gestureRecognizers?.contains(gesture) == true)
    #expect(!gesture.cancelsTouchesInView && !gesture.delaysTouchesBegan && !gesture.delaysTouchesEnded)
    #expect(view.linkTaps.gestureRecognizer(gesture, shouldReceive: UITouch()))
    #expect(view.linkTaps.gestureRecognizer(gesture, shouldRecognizeSimultaneouslyWith: UITapGestureRecognizer()))
    view.onLinkTap = nil
    #expect(!view.linkTaps.gestureRecognizer(gesture, shouldReceive: UITouch()))
  }
  #endif
}
