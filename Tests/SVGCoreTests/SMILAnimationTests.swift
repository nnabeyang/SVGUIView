import Foundation
import Testing

@testable import SVGCore

/// The computed values of the element with the ID `r` at the time.
private func style(_ content: String, at time: Double) throws -> ComputedStyle {
  let svg = #"<svg xmlns="http://www.w3.org/2000/svg">"# + content + "</svg>"
  return try #require(SVGParser.parse(data: Data(svg.utf8)).at(time: time)["r"]).style
}

/// A rectangle with the ID `r`, the given attributes and the given animation elements.
private func rect(_ attributes: String, _ animations: String) -> String {
  #"<rect id="r" width="10" height="10" "# + attributes + ">" + animations + "</rect>"
}

/// A rectangle with the ID `r` and the given animation elements.
private func rect(_ animations: String) -> String {
  rect("", animations)
}

private func isClose(_ a: Double, _ b: Double) -> Bool {
  abs(a - b) < 1e-9
}

@Suite("SMIL animations")
struct SMILAnimationTests {
  @Test("an animation of the attribute text-decoration changes the lines, and not the longhands that it doesn't give")
  func textDecoration() throws {
    let content =
      #"<text id="r" style="text-decoration: overline wavy">a"#
      + #"<set attributeName="text-decoration" to="underline" begin="1s"/></text>"#
    #expect(try style(content, at: 0).textDecorationLine == .overline)
    let animated = try style(content, at: 2)
    #expect(animated.textDecorationLine == .underline)
    #expect(animated.textDecorationStyle == .wavy)
    // The longhands aren't presentation attributes, which animations change.
    let longhand = #"<text id="r">a<set attributeName="text-decoration-line" to="underline"/></text>"#
    #expect(try style(longhand, at: 1).textDecorationLine == [])
    // The lines that an animation gives decorate the text of the descendants too.
    let around =
      #"<g><set attributeName="text-decoration" to="line-through" begin="1s"/><text id="r">a</text></g>"#
    #expect(try style(around, at: 0).textDecorationsInEffect == [])
    #expect(try style(around, at: 2).textDecorationsInEffect == .lineThrough)
    #expect(try style(around, at: 2).textDecorationLine == [])
  }

  /// Rectangles with animations of `opacity`, times and the opacity then.
  private static let opacities: [(String, Double, Double)] = [
    (rect(#"<animate attributeName="opacity" from="0" to="1" dur="2s"/>"#), 0.5, 0.25),
    // A to-animation starts from the value under it, and a by-animation adds to it.
    (rect(#"opacity="0.2""#, #"<animate attributeName="opacity" to="1" dur="2s"/>"#), 1, 0.6),
    (rect(#"opacity="0.2""#, #"<animate attributeName="opacity" by="0.4" dur="2s"/>"#), 1, 0.4),
    (rect(#"opacity="0.2""#, #"<animate attributeName="opacity" from="0" by="0.5" dur="2s"/>"#), 1, 0.25),
    // Values and their times.
    (rect(#"<animate attributeName="opacity" values="0;1;0" keyTimes="0;0.25;1" dur="4s"/>"#), 1, 1),
    (rect(#"<animate attributeName="opacity" values="0;1;0" keyTimes="0;0.25;1" dur="4s"/>"#), 2.5, 0.5),
    (rect(#"<animate attributeName="opacity" values="0;0.5;1" calcMode="discrete" dur="3s"/>"#), 0.9, 0),
    (rect(#"<animate attributeName="opacity" values="0;0.5;1" calcMode="discrete" dur="3s"/>"#), 1.5, 0.5),
    (
      rect(#"<animate attributeName="opacity" values="0;0.5;1" calcMode="discrete" keyTimes="0;0.5;0.9" dur="1s"/>"#),
      0.95, 1
    ),
    // A paced animation spaces its values by their distances.
    (rect(#"<animate attributeName="opacity" values="0;0.2;1" calcMode="paced" dur="1s"/>"#), 0.5, 0.5),
    (rect(#"<animate attributeName="opacity" values="0;0.2;1" dur="1s"/>"#), 0.5, 0.2),
    // An additive animation adds to the value under it, and an accumulating one adds the last value of each repeat.
    (rect(#"opacity="0.2""#, #"<animate attributeName="opacity" from="0" to="0.4" dur="2s" additive="sum"/>"#), 1, 0.4),
    (
      rect(#"<animate attributeName="opacity" from="0" to="0.2" dur="1s" repeatCount="3" accumulate="sum"/>"#),
      2.5, 0.5
    ),
    // A to-animation doesn't add or accumulate.
    (
      rect(#"opacity="0.2""#, #"<animate attributeName="opacity" to="0.4" dur="2s" additive="sum" accumulate="sum"/>"#),
      1, 0.3
    ),
    // Without an effect, the value is the one under the animation.
    (rect(#"<animate attributeName="opacity" from="0" to="0.5" dur="1s" fill="freeze"/>"#), 3, 0.5),
    (rect(#"<animate attributeName="opacity" from="0" to="0.5" dur="1s"/>"#), 3, 1),
    (rect(#"<animate attributeName="opacity" from="0" to="0.5" begin="1s" dur="1s"/>"#), 0.5, 1),
    (rect(#"<set attributeName="opacity" to="0.3" begin="1s"/>"#), 2, 0.3),
    // A value that isn't valid for the property makes the animation have no effect.
    (rect(#"<animate attributeName="opacity" from="x" to="0.5" dur="1s"/>"#), 0.5, 1),
    // Of animations of the same property, the one whose interval began later wins, and the one later in the
    // document wins a tie.
    (rect(#"<set attributeName="opacity" to="0.3"/><set attributeName="opacity" to="0.6"/>"#), 1, 0.6),
    (
      rect(#"<set attributeName="opacity" to="0.3" begin="1s"/><set attributeName="opacity" to="0.6" begin="0.5s"/>"#),
      2, 0.3
    ),
    (
      rect(
        #"<set attributeName="opacity" to="0.5"/><animate attributeName="opacity" from="0" to="0.2" dur="1s" additive="sum"/>"#
      ),
      0.5, 0.6
    ),
  ]

  @Test("an animation of the presentation attribute font-variant changes the capitals")
  func fontVariant() throws {
    let content = #"<text id="r">a<set attributeName="font-variant" to="small-caps" begin="1s"/></text>"#
    #expect(try style(content, at: 0).fontVariants.caps == .normal)
    #expect(try style(content, at: 2).fontVariants.caps == .smallCaps)
  }

  @Test("SMIL animations change properties at a time", arguments: opacities)
  func animatedOpacities(content: String, time: Double, opacity: Double) throws {
    let style = try style(content, at: time)
    #expect(isClose(style.opacity, opacity), "\(style.opacity)")
  }

  @Test("a spline changes the progress between values")
  func splines() throws {
    let style = try style(
      rect(#"<animate attributeName="opacity" values="0;1" calcMode="spline" keySplines="0.42 0 1 1" dur="1s"/>"#),
      at: 0.5)
    #expect(isClose(style.opacity, EasingFunction.cubicBezier(x1: 0.42, y1: 0, x2: 1, y2: 1)(0.5)))
  }

  @Test("an additive animation of path data with other commands has no effect, as SVG 2 says")
  func additivePathData() throws {
    func d(_ animation: String, at time: Double) throws -> PathData {
      try style(#"<path id="r" d="M0 0 L10 0">"# + animation + "</path>", at: time).d
    }
    #expect(try d(#"<animate attributeName="d" from="M0 10" to="M0 10" dur="2s" additive="sum"/>"#, at: 1) == PathData("M0 0 L10 0"))
    #expect(try d(#"<animate attributeName="d" by="M0 10" dur="2s"/>"#, at: 1) == PathData("M0 0 L10 0"))
    #expect(
      try d(#"<animate attributeName="d" from="M0 10 L0 0" to="M0 10 L0 0" dur="2s" additive="sum"/>"#, at: 1)
        == PathData("M0 10 L10 0"))
  }

  @Test("a paint that isn't a color replaces the paint under it, also as the end of a by-animation")
  func additivePaints() throws {
    func fill(_ attributes: String, _ animation: String, at time: Double) throws -> Paint {
      try style(rect(attributes, animation), at: time).fill
    }
    let blue = try #require(Paint("blue"))
    #expect(try fill(#"fill="none""#, #"<animate attributeName="fill" from="blue" to="blue" dur="2s" additive="sum"/>"#, at: 1) == blue)
    #expect(try fill(#"fill="none""#, #"<animate attributeName="fill" by="blue" dur="2s" fill="freeze"/>"#, at: 3) == blue)
    // The paint under the animation isn't interpolated with a color, so it changes discretely halfway.
    #expect(try fill(#"fill="none""#, #"<animate attributeName="fill" by="blue" dur="2s"/>"#, at: 0.5) == .none)
    #expect(try fill(#"fill="none""#, #"<animate attributeName="fill" by="blue" dur="2s"/>"#, at: 1.5) == blue)
  }

  /// Animations of `stroke-dasharray`, times, and the dashes then, over the dashes 10 and 5.
  private static let dashes: [(String, Double, [SVGLength])] = [
    // An additive animation replaces the dashes, also with as many of them.
    (#"from="10 10" to="10 10" dur="2s" additive="sum""#, 1, [.number(10), .number(10)]),
    (#"from="2" to="2" dur="2s" additive="sum""#, 1, [.number(2)]),
    // A by-animation has no effect.
    (#"by="10 10" dur="2s""#, 1, [.number(10), .number(5)]),
    (#"from="10 5" by="10 10" dur="2s""#, 1, [.number(10), .number(5)]),
    // The repeats don't accumulate.
    (#"from="4 6" to="8 10" dur="1s" repeatCount="2" accumulate="sum""#, 1.5, [.number(6), .number(8)]),
  ]

  @Test("the dashes of a stroke aren't added, as SVG 2 says", arguments: dashes)
  func dashesAreNotAdded(animation: String, time: Double, dashes: [SVGLength]) throws {
    let content = rect(#"stroke-dasharray="10 5""#, #"<animate attributeName="stroke-dasharray" \#(animation)/>"#)
    #expect(try style(content, at: time).strokeDasharray == dashes)
  }

  @Test("keywords that can't be added replace the value under an additive animation, and by-animations of them have no effect")
  func additiveKeywords() throws {
    let additive = #"<animate attributeName="visibility" from="visible" to="visible" dur="2s" additive="sum"/>"#
    #expect(try style(rect(#"visibility="hidden""#, additive), at: 1).visibility == .visible)
    let by = #"<animate attributeName="visibility" by="visible" dur="2s" fill="freeze"/>"#
    #expect(try style(rect(#"visibility="hidden""#, by), at: 3).visibility == .hidden)
  }

  @Test("keywords change discretely, even with a linear calculation mode")
  func keywords() throws {
    let content = rect(#"<animate attributeName="visibility" values="visible;hidden;visible" dur="3s"/>"#)
    #expect(try style(content, at: 0.9).visibility == .visible)
    #expect(try style(content, at: 1.5).visibility == .hidden)
    #expect(try style(content, at: 2.5).visibility == .visible)
  }

  @Test("CSS animations override SMIL animations, and important declarations override both")
  func cascade() throws {
    let css = "<style>@keyframes a { from { opacity: 0.4 } to { opacity: 0.4 } }</style>"
    let smil = #"<set attributeName="opacity" to="0.7"/>"#
    #expect(try style(css + rect(#"style="animation: a 10s""#, smil), at: 1).opacity == 0.4)
    #expect(try style(rect(#"style="opacity: 0.2 !important""#, smil), at: 1).opacity == 0.2)
    #expect(try style(rect(#"style="opacity: 0.2""#, smil), at: 1).opacity == 0.7)
  }

  @Test("inherit takes the value of the parent")
  func inherit() throws {
    let style = try style(#"<g opacity="0.5">"# + rect(#"<set attributeName="opacity" to="inherit"/>"#) + "</g>", at: 1)
    #expect(style.opacity == 0.5)
  }

  @Test("animate changes neither transform nor attributes that aren't properties of the element")
  func otherAttributes() throws {
    let style = try style(
      #"<circle id="r" r="5"><animate attributeName="transform" to="scale(2)" dur="1s"/><animate attributeName="x" to="5" dur="1s"/></circle>"#,
      at: 0.5)
    #expect(style.transform.functions.isEmpty)
    #expect(style.x == nil)
  }

  @Test("the radius of a circle is a property that animate interpolates")
  func circleRadius() throws {
    let style = try style(#"<circle id="r" r="10"><animate attributeName="r" from="10" to="30" dur="2s"/></circle>"#, at: 1)
    #expect(style.r == .number(20))
  }

  @Test("the x of a use element and the width of an image are properties that animate interpolates")
  func useAndImageGeometry() throws {
    let use = try style(
      ##"<rect id="a" width="1" height="1"/><use id="r" href="#a"><animate attributeName="x" from="0" to="10" dur="2s"/></use>"##,
      at: 1)
    #expect(use.x == .number(5))
    let image = try style(
      #"<image id="r" height="4"><animate attributeName="width" from="10" to="30" dur="2s"/></image>"#, at: 1)
    #expect(image.width == .number(20))
  }

  @Test("geometry properties of rectangles and colors are interpolated")
  func geometryAndColors() throws {
    let style = try style(
      rect(
        #"<animate attributeName="width" from="10" to="30" dur="2s"/><animate attributeName="fill" from="rgb(0, 0, 0)" to="rgb(0, 200, 0)" dur="2s"/>"#
      ), at: 1)
    #expect(style.width == .number(20))
    let fill = try #require(style.fill.color, "The fill isn't a color")
    #expect(isClose(fill.components?.green ?? 0, 100.0 / 255))
  }
}
