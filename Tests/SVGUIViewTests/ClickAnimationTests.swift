import CoreGraphics
import Foundation
import Testing

@testable import SVGUIView

/// Tests the SMIL animations that begin and end with a click, which a tap makes.
@MainActor
@Suite("Animations that begin and end with a tap", .serialized, .endsAfterPatience)
struct ClickAnimationTests {
  /// A view of 200 by 100 that shows a document of the content.
  private func view(
    _ content: String, animation: SVGUIViewConfiguration.AnimationMode = .paused
  ) -> SVGUIView {
    let view = SVGUIView(
      data: Data((#"<svg xmlns="http://www.w3.org/2000/svg" id="root" viewBox="0 0 200 100">"# + content + "</svg>").utf8))
    view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
    view.isReduceMotionEnabled = { false }
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: animation)
    return view
  }

  /// A black square at the top left that an animation element with the attributes makes lime, and another one next to
  /// it with the `id` `button`.
  private static func square(_ attributes: String) -> String {
    #"<g id="group"><rect id="square" width="50" height="50"><set attributeName="fill" to="lime" "# + attributes
      + #"/></rect></g><rect id="button" x="50" width="50" height="50"/>"#
  }
  private static let square = CGPoint(x: 25, y: 25)
  private static let button = CGPoint(x: 75, y: 25)

  /// Whether the square, or the element of another `id`, is lime at a time.
  private func isLime(_ view: SVGUIView, at time: Double, id: String = "square") throws -> Bool {
    view.seek(to: .seconds(time))
    return try #require(view.document.element(id: id)).computedStyle.property("fill") == "rgb(0, 255, 0)"
  }

  private func tap(_ view: SVGUIView, _ point: CGPoint = square, at time: Double) async {
    view.seek(to: .seconds(time))
    await view.tap(at: point)
  }

  /// The attributes of the animation, the times of the taps on the square and on the button, and whether the square is
  /// lime at times after them.
  struct Case: Sendable, CustomTestStringConvertible {
    let attributes: String
    var square = [Double]()
    var button = [Double]()
    let lime: [Double: Bool]
    var testDescription: String { "\(attributes), square \(square), button \(button)" }
  }

  nonisolated private static let cases = [
    Case(attributes: #"begin="click""#, square: [1], lime: [0.5: false, 1: true, 9: true]),
    Case(attributes: #"begin="click""#, button: [1], lime: [2: false]),
    Case(attributes: #"begin="button.click+1s" dur="2s""#, button: [1], lime: [1.5: false, 2.5: true, 4.5: false]),
    Case(attributes: #"begin="group.click""#, square: [1], lime: [2: true]),
    Case(attributes: #"begin="root.click""#, button: [1], lime: [2: true]),
    Case(attributes: #"begin="none.click""#, square: [1], lime: [2: false]),
    Case(attributes: #"begin="mouseover;mousedown;activate""#, square: [1], lime: [2: false]),
    Case(attributes: #"begin="click-1s" dur="2s""#, square: [3], lime: [3.5: true, 4.5: false]),
    // Each click gives a begin for every value of the list.
    Case(attributes: #"begin="click;click+4s" dur="1s""#, square: [1], lime: [1.5: true, 3: false, 5.5: true, 7: false]),
    // A click on an active animation begins it again, or doesn't, as `restart` says.
    Case(attributes: #"begin="click" dur="2s""#, square: [1, 2], lime: [3.5: true, 4.5: false]),
    Case(attributes: #"begin="click" dur="2s" restart="whenNotActive""#, square: [1, 2], lime: [2.5: true, 3.5: false]),
    Case(attributes: #"begin="click" dur="1s" restart="never""#, square: [1, 5], lime: [1.5: true, 5.5: false]),
    // One click only begins or only ends an animation.
    Case(attributes: #"begin="click" end="click""#, square: [1, 2], lime: [1.5: true, 2.5: true]),
    Case(
      attributes: #"begin="click" end="click" restart="whenNotActive""#, square: [1, 2, 3, 4],
      lime: [1.5: true, 2.5: false, 3.5: true, 4.5: false]),
    // The timeline can stop between taps, so that they're at the same time.
    Case(
      attributes: #"begin="click" end="click" restart="whenNotActive""#, square: [1, 2, 2], lime: [1.5: true, 2: true, 2.5: true]),
    Case(attributes: #"begin="click" end="click" restart="whenNotActive""#, square: [1, 2, 2, 2], lime: [1.5: true, 2.5: false]),
    Case(attributes: #"begin="click" end="click" restart="whenNotActive""#, square: [2, 2, 2, 2, 2], lime: [2.5: true]),
    // A begin before the one of the active interval doesn't move it.
    Case(
      attributes: #"begin="5s;click-2s" dur="10s" restart="whenNotActive""#, square: [6], lime: [4.5: false, 14.5: true, 15.5: false]),
    Case(attributes: #"begin="click" end="click" restart="never""#, square: [1, 2, 3], lime: [1.5: true, 2.5: false, 3.5: false]),
    Case(attributes: #"begin="click" end="click+3s""#, square: [1], lime: [1.5: true, 4.5: true]),
    Case(
      attributes: #"begin="click" end="click+3s" restart="whenNotActive""#, square: [1, 2], lime: [4.5: true, 5.5: false]),
    // A click ends only what is active, and leaves the begins that come later.
    Case(attributes: #"begin="0s" end="button.click""#, button: [2], lime: [1: true, 2.5: false]),
    Case(attributes: #"begin="0s;4s" dur="2s" end="button.click+1s""#, button: [3], lime: [1: true, 3.5: false, 4.5: true]),
    Case(attributes: #"begin="0s;4s" end="3s;button.click""#, button: [5], lime: [2: true, 3.5: false, 4.5: true, 5.5: false]),
    // The first end that isn't before the begin ends it.
    Case(attributes: #"begin="0s" end="button.click-5s;button.click+5s""#, button: [3], lime: [7.5: true, 8.5: false]),
    Case(attributes: #"begin="0s" end="button.click-5s;button.click+5s""#, button: [6], lime: [6: false]),
  ]

  @Test("a tap begins and ends the animations that wait for a click", arguments: cases)
  func taps(_ test: Case) async throws {
    let view = view(Self.square(test.attributes))
    let taps = test.square.map { ($0, Self.square) } + test.button.map { ($0, Self.button) }
    for (time, point) in taps.sorted(by: { $0.0 < $1.0 }) { await tap(view, point, at: time) }
    // The times are in order, and then back in time, since the timeline keeps what the taps did.
    for (time, expected) in test.lime.sorted(by: { $0.key < $1.key }) + test.lime.sorted(by: { $0.key > $1.key }) {
      #expect(try isLime(view, at: time) == expected, "at \(time)")
    }
  }

  @Test("a toggle works in a view that plays, whose clock stops while it's off")
  func toggleWhilePlaying() async throws {
    let window = TestWindow(width: 200, height: 100)
    let view = view(Self.square(#"begin="click" end="click" restart="whenNotActive""#), animation: .play)
    let clock = ManualClock()
    view.clock = clock
    window.addSubview(view)
    view.layoutIfNeeded()
    let square = try #require(view.document.element(id: "square"))
    for isOn in [true, false, true, false, true] {
      await view.tap(at: Self.square)
      #expect(clock.isRunning == isOn)
      #expect((square.computedStyle.property("fill") == "rgb(0, 255, 0)") == isOn)
      clock.advance(by: .seconds(1))
    }
  }

  @Test("an animation that begins again forgets the ends of the clicks before")
  func staleEnd() async throws {
    let view = view(Self.square(#"begin="click" end="button.click+5s""#))
    await tap(view, at: 1)
    await tap(view, Self.button, at: 2)
    #expect(try !isLime(view, at: 8))
    await tap(view, at: 3)
    #expect(try isLime(view, at: 8))
    await tap(view, Self.button, at: 9)
    #expect(try isLime(view, at: 13))
    #expect(try !isLime(view, at: 15))
  }

  @Test("the element that an animation changes is the one clicked, and not the one that it's in")
  func target() async throws {
    let view = view(
      ##"<rect id="square" width="50" height="50"/><rect x="50" width="50" height="50">"##
        + ##"<set href="#square" attributeName="fill" to="lime" begin="click"/></rect>"##)
    await tap(view, Self.button, at: 1)
    #expect(try !isLime(view, at: 2))
    await tap(view, at: 3)
    #expect(try isLime(view, at: 4))
  }

  @Test("only the frontmost shape is clicked, and nothing where there is none")
  func frontmost() async throws {
    let view = view(
      Self.square(#"begin="click;root.click""#)
        + #"<rect id="cover" width="25" height="50" pointer-events="none"/>"#)
    await tap(view, CGPoint(x: 150, y: 75), at: 1)
    #expect(try !isLime(view, at: 2))
    await tap(view, CGPoint(x: 10, y: 25), at: 3)
    #expect(try isLime(view, at: 4))

    let covered = self.view(Self.square(#"begin="click""#) + #"<rect width="50" height="50"/>"#)
    await tap(covered, at: 1)
    #expect(try !isLime(covered, at: 2))
  }

  @Test("a click bubbles from the content of a use element to it and its ancestors, and not to those of the content")
  func use() async throws {
    func content(_ begin: String) -> String {
      ##"<g id="outside"><g id="content"><rect id="square" width="50" height="50"><set attributeName="fill" to="lime" "##
        + ##"begin="\##(begin)"/></rect></g></g><g id="around"><use id="use" href="#content" x="50"/></g>"##
    }
    for (begin, expected) in [
      ("click", true), ("square.click", true), ("content.click", true), ("use.click", true), ("around.click", true),
      ("outside.click", false),
    ] {
      let view = view(content(begin))
      await tap(view, Self.button, at: 1)
      #expect(try isLime(view, at: 2) == expected, "\(begin)")
    }
  }

  @Test("the animations that follow the one that a click begins follow its times")
  func syncbase() async throws {
    let view = view(
      Self.square(#"id="first" begin="click" dur="2s""#)
        + #"<rect id="next" y="50" width="50" height="50"><set attributeName="fill" to="lime" begin="first.end+1s"/></rect>"#)
    await tap(view, at: 1)
    #expect(try !isLime(view, at: 3.5, id: "next"))
    #expect(try isLime(view, at: 4.5, id: "next"))
  }

  @Test("a click that changes a class starts the CSS animation of its rule")
  func cssAnimation() async throws {
    let view = view(
      "<style>.on { animation: fade 2s linear forwards } @keyframes fade { from { opacity: 1 } to { opacity: 0 } }</style>"
        + #"<rect id="square" width="50" height="50"><set attributeName="class" to="on" begin="click"/></rect>"#)
    await tap(view, at: 5)
    view.seek(to: .seconds(6))
    #expect(try #require(view.document.element(id: "square")).computedStyle.property("opacity") == "0.5")
  }

  @Test("a tap on a link does what the click begins, and then what the link does")
  func links() async throws {
    let view = view("<a href=\"https://example.com\">" + Self.square(#"begin="click""#) + "</a>")
    var links = [String]()
    view.onLinkTap = { links.append($0.href) }
    await tap(view, at: 1)
    #expect(try isLime(view, at: 2))
    #expect(links == ["https://example.com"])

    // The link moves the timeline to the begin of its animation, which is before the click.
    let seeking = self.view(
      ##"<a href="#dim">"## + Self.square(#"begin="click""#)
        + ##"</a><g><set id="dim" attributeName="opacity" to="0.5" begin="1s"/></g>"##)
    await tap(seeking, at: 3)
    #expect(seeking.currentTime == .seconds(1))
    #expect(try !isLime(seeking, at: 2))
    #expect(try isLime(seeking, at: 4))
  }

  @Test("a still image doesn't change, and its links still work")
  func still() async throws {
    let content = "<a href=\"https://example.com\">" + Self.square(#"begin="click""#) + "</a>"
    for reducesMotion in [false, true] {
      let view = view(content, animation: reducesMotion ? .paused : .none)
      view.isReduceMotionEnabled = { reducesMotion }
      var count = 0
      view.onLinkTap = { _ in count += 1 }
      await view.tap(at: Self.square)
      #expect(count == 1)
      view.isReduceMotionEnabled = { false }
      view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .paused)
      #expect(try !isLime(view, at: 5))
    }
  }

  @Test("the view gets touches only in a document that a click can change")
  func respondsToTaps() throws {
    #expect(view(Self.square(#"begin="click""#)).respondsToTaps)
    #expect(view(Self.square(#"begin="0s" end="button.click""#)).respondsToTaps)
    #expect(!view(Self.square(#"begin="mouseover;indefinite;2s""#)).respondsToTaps)
    let view = view(Self.square(#"id="set" begin="indefinite""#))
    #expect(!view.respondsToTaps)
    try #require(view.document.element(id: "set")).setAttribute("begin", to: "click")
    #expect(view.respondsToTaps)
  }

  @Test("the taps before a change of the document stay")
  func changes() async throws {
    let view = view(Self.square(#"begin="click" end="button.click+2s""#))
    await tap(view, at: 1)
    await tap(view, Self.button, at: 2)
    try #require(view.document.element(id: "button")).setAttribute("width", to: "40")
    #expect(try isLime(view, at: 3))
    #expect(try !isLime(view, at: 5))
    // Another style sheet cascades the whole document again.
    try #require(view.document.rootElement).append(
      svgData: Data(##"<style xmlns="http://www.w3.org/2000/svg">#button { fill: red }</style>"##.utf8))
    #expect(try isLime(view, at: 3))
    #expect(try !isLime(view, at: 5))
    #expect(try !isLime(view, at: 0.5))
  }

  #if canImport(UIKit)
  @Test("clicks begin nothing while a text is edited")
  func editing() async throws {
    let window = TestWindow(width: 200, height: 100)
    let view = view(Self.square(#"begin="click""#) + #"<text id="t" y="90">a</text>"#)
    window.addSubview(view)
    #expect(await view.beginTextEditing(of: try #require(view.document.element(id: "t"))))
    #expect(!view.respondsToTaps)
    await view.tap(at: Self.square)
    view.endTextEditing()
    #expect(try !isLime(view, at: 5))
  }
  #endif

  @Test("a tap in a document with many animations that wait for clicks is quick")
  func manyAnimations() async throws {
    let view = view(
      (0..<1000).map {
        ##"<g><rect id="e\##($0)" width="50" height="50"><set attributeName="fill" to="lime" begin="e\##($0).click"/></rect></g>"##
      }.joined())
    let clicked = try #require(view.document.element(id: "e999")).id
    let time = ContinuousClock().measure { #expect(view.baseContext.clicking([clicked], at: 1) != nil) }
    // The limit is far from both the time it takes and the time that finding each element in the document would take.
    #expect(time < .milliseconds(100))
  }

  @Test("many taps keep the frames quick")
  func manyTaps() async throws {
    let view = view(Self.square(#"begin="click" dur="100ms""#))
    for index in 0..<200 { await tap(view, at: Double(index)) }
    var lime: Bool?
    let time = try ContinuousClock().measure { lime = try isLime(view, at: 199.05) }
    #expect(lime == true)
    // The limit is far from both the time it takes and a frame that is noticeably late.
    #expect(time < .milliseconds(200))
  }
}
