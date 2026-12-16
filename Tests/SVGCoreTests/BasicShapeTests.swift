import CoreGraphics
import Foundation
import Testing

@testable import SVGCore

private func clipPath(_ text: String, origin: DeclarationOrigin = .css) -> SVGClipPath? {
  ClipPathProperty.parse(text, origin: origin)
}

private func shape(_ text: String) throws -> BasicShape {
  guard case .shape(let shape?, _) = clipPath(text) else { throw ShapeError.notShape(text) }
  return shape
}

private enum ShapeError: Error {
  case notShape(String)
}

/// A context that resolves lengths without a font, in a viewport of 100 × 100.
private struct LengthContext: SVGLengthContext {
  var viewBoxSize: CGSize { CGSize(width: 100, height: 100) }
  var font: SVGUIFont? { nil }
  var textScale: Double { 1 }
  var rootFont: SVGUIFont? { nil }
  var viewPort: CGRect { CGRect(x: 0, y: 0, width: 100, height: 100) }
  var writingMode: WritingMode? { nil }
}

private func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
  abs(a.minX - b.minX) < 0.001 && abs(a.minY - b.minY) < 0.001 && abs(a.maxX - b.maxX) < 0.001
    && abs(a.maxY - b.maxY) < 0.001
}

@Suite("Basic shapes of clip-path")
struct BasicShapeTests {
  @Test("clip-path reads a basic shape and a reference box in either order, with stroke-box by default")
  func references() {
    #expect(clipPath("url(#a)") == .url(url: "a"))
    #expect(clipPath("none") == SVGClipPath.none)
    #expect(clipPath("circle()") == .shape(.circle(radius: .closestSide, center: .center), box: .strokeBox))
    #expect(clipPath("fill-box circle()") == .shape(.circle(radius: .closestSide, center: .center), box: .fillBox))
    #expect(clipPath("circle() view-box") == .shape(.circle(radius: .closestSide, center: .center), box: .viewBox))
    #expect(clipPath("fill-box") == .shape(nil, box: .fillBox))
    // The boxes of CSS layout are the boxes of SVG elements.
    #expect(clipPath("content-box") == .shape(nil, box: .fillBox))
    #expect(clipPath("padding-box") == .shape(nil, box: .fillBox))
    #expect(clipPath("border-box") == .shape(nil, box: .strokeBox))
    #expect(clipPath("margin-box") == .shape(nil, box: .strokeBox))
    // A presentation attribute takes the same values.
    #expect(clipPath("circle(5 at 1 2)", origin: .attribute) == .shape(.circle(radius: .length(.number(5)), center: ShapePosition(x: .number(1), y: .number(2))), box: .strokeBox))
  }

  @Test(
    "invalid values of clip-path are dropped",
    arguments: [
      "circle(-5px)", "circle(5px 5px)", "circle(at)", "ellipse(5px)", "ellipse(-1px 2px)", "inset()",
      "inset(1px 2px 3px 4px 5px)", "inset(1px round -2px)", "inset(1px round)", "polygon()", "polygon(1px)",
      "polygon(1px 2px,)", "polygon(evenodd 1px 2px)", "circle() circle()", "fill-box stroke-box", "circle(5)",
      "rect(1px 2px 3px)", "rect(1px 2px 3px 4px 5px)", "rect(1px 2px 3px 4px round)", "xywh(1px 2px 3px)",
      "xywh(1px 2px -3px 4px)", "xywh(1px 2px 3px -4px)", "xywh(auto 2px 3px 4px)",
      // Path data that has an error or draws nothing is invalid.
      "path('')", "path('M0 0')", "path('M 0 0 Z')", "path('M 0 0 L 1 1 Q')", "path(evenodd 'M 0 0 L 1 1')",
      "path('M 0 0 L 1 1', evenodd)", "path(5px)",
      "shape(from 0 0)", "shape(0 0, close)", "shape(from 0 0 close)",
      "shape(from 0 0, close,)", "shape(from 0 0, curve to 1px 1px)", "shape(from 0 0, arc to 1px 1px cw)",
      "shape(from 0 0, arc to 1px 1px of 1px cw ccw)", "shape(from 0 0, curve by 1px 1px with left top)",
      "shape(from 0 0, curve to 1px 1px with right top from start)", "shape(from 0 0, hline to top)",
      "shape(from 0 0, vline to left)", "shape(from 0 0, line by left top)",
      "shape(from 0 0, curve to 1px 1px with 1px 1px from middle)",
    ])
  func invalid(text: String) {
    #expect(clipPath(text) == nil)
  }

  @Test("the arguments of basic shapes")
  func arguments() throws {
    #expect(
      try shape("circle(farthest-side at left 10px top 20%)")
        == .circle(radius: .farthestSide, center: ShapePosition(x: .pixel(10), y: .percent(20))))
    #expect(
      try shape("circle(50% at right top)")
        == .circle(radius: .length(.percent(50)), center: ShapePosition(x: .percent(100), y: .percent(0))))
    #expect(
      try shape("ellipse(10px closest-side at bottom)")
        == .ellipse(rx: .length(.pixel(10)), ry: .closestSide, center: ShapePosition(x: .percent(50), y: .percent(100))))
    let zero = ShapePosition(x: .number(0), y: .number(0))
    #expect(
      try shape("inset(1px 2px)")
        == .inset(InsetShape(top: .pixel(1), right: .pixel(2), bottom: .pixel(1), left: .pixel(2), radii: [zero, zero, zero, zero])))
    let radius = ShapePosition(x: .pixel(4), y: .pixel(5))
    #expect(
      try shape("inset(1px 2px 3px round 4px / 5px)")
        == .inset(InsetShape(top: .pixel(1), right: .pixel(2), bottom: .pixel(3), left: .pixel(2), radii: [radius, radius, radius, radius])))
    #expect(
      try shape("polygon(evenodd, 0 0, 10px 0, 10px 50%)")
        == .polygon(
          fillRule: .evenodd,
          points: [
            ShapePosition(x: .number(0), y: .number(0)), ShapePosition(x: .pixel(10), y: .number(0)),
            ShapePosition(x: .pixel(10), y: .percent(50)),
          ]))
  }

  @Test("an offset from the right or the bottom edge is a length from the left or the top")
  func offsetFromEnd() throws {
    let circle = try shape("circle(at right 10px bottom 20%)")
    let position: ShapePosition? = if case .circle(_, let center) = circle { center } else { nil }
    let center = try #require(position, "Not a circle")
    let point = center.point(in: CGRect(x: 0, y: 0, width: 200, height: 100), context: LengthContext())
    #expect(abs(point.x - 190) < 0.001 && abs(point.y - 80) < 0.001)
  }

  @Test(
    "a basic shape is a path in its reference box",
    arguments: [
      ("circle()", CGRect(x: 60, y: 0, width: 100, height: 100)),
      ("circle(farthest-side)", CGRect(x: 10, y: -50, width: 200, height: 200)),
      ("circle(50% at 0 0)", CGRect(x: 10 - 79.0569, y: -79.0569, width: 158.1139, height: 158.1139)),
      ("ellipse()", CGRect(x: 10, y: 0, width: 200, height: 100)),
      ("ellipse(25% 10% at 20px 30px)", CGRect(x: -20, y: 20, width: 100, height: 20)),
      ("inset(10% 20px)", CGRect(x: 30, y: 10, width: 160, height: 80)),
      // Insets that add up to more than the box are reduced in proportion.
      ("inset(0 150px 0 50px)", CGRect(x: 60, y: 0, width: 0.0001, height: 100)),
      ("polygon(0 0, 100% 50%, 50% 100%)", CGRect(x: 10, y: 0, width: 200, height: 100)),
      // The edges of rect() are from the left and the top sides, and auto is the side.
      ("rect(10px 70% 60% 20px)", CGRect(x: 30, y: 10, width: 120, height: 50)),
      ("rect(auto auto 50% 25%)", CGRect(x: 60, y: 0, width: 150, height: 50)),
      // An edge before the opposite one makes an empty rectangle.
      ("rect(10px 0 0 20px)", CGRect(x: 0, y: 0, width: 0, height: 0)),
      ("xywh(10% 20px 50% 30px)", CGRect(x: 30, y: 20, width: 100, height: 30)),
      // The coordinates of path() and shape() are from the top left corner of the box.
      ("path('M 0 0 L 80 0 L 0 80')", CGRect(x: 10, y: 0, width: 80, height: 80)),
      ("shape(from 0 0, line to 50% 0, line to 0 100%, close)", CGRect(x: 10, y: 0, width: 100, height: 100)),
      ("shape(from 10px 10px, hline by 20px, vline to bottom, hline to x-start)", CGRect(x: 10, y: 10, width: 30, height: 90)),
      ("shape(from right 10px bottom 10px, line to 0 0, line to 50% 0)", CGRect(x: 10, y: 0, width: 190, height: 90)),
    ])
  func paths(text: String, bounds: CGRect) throws {
    let clip = try #require(clipPath(text))
    let (path, _) = try #require(clip.shapePath(in: CGRect(x: 10, y: 0, width: 200, height: 100), context: LengthContext()))
    if bounds.width < 0.001 {
      #expect(path.isEmpty)
    } else {
      #expect(isClose(path.boundingBoxOfPath, bounds), "\(path.boundingBoxOfPath) isn't \(bounds)")
    }
  }

  @Test("the rounded corners of an inset are reduced when they overlap")
  func insetRadii() throws {
    let clip = try #require(clipPath("inset(0 round 75px 25px)"))
    let (path, _) = try #require(clip.shapePath(in: CGRect(x: 0, y: 0, width: 100, height: 100), context: LengthContext()))
    // The radii of the top side add up to 100, which is the width, so they aren't reduced: the corners are cut.
    #expect(!path.contains(CGPoint(x: 1, y: 1)))
    #expect(path.contains(CGPoint(x: 50, y: 50)))
    // Radii that add up to twice the side are halved, so the shape is still inside the box.
    let large = try #require(clipPath("inset(0 round 100px)"))
    let (circle, _) = try #require(large.shapePath(in: CGRect(x: 0, y: 0, width: 100, height: 100), context: LengthContext()))
    #expect(isClose(circle.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 100, height: 100)))
    #expect(!circle.contains(CGPoint(x: 10, y: 10)))
  }

  @Test("the commands of shape() are path data in the reference box, with control points relative to their anchors")
  func shapeCommands() throws {
    let text =
      "shape(from 0 40px, curve to 80px 40px with 0 -40px, curve by 10px 0 with 5px 5px, "
      + "curve to 0 0 with 1px 1px from end / 2px 2px from origin, smooth by 10px 0, "
      + "smooth to 0 0 with 3px 3px from start, arc by 10px 0 of 50% cw large rotate 90deg, arc to 0 0 of 10% 20px, "
      + "move to 0 0, close)"
    guard case .shape(_, let start, let commands) = try shape(text) else {
      Issue.record("Not shape()")
      return
    }
    let data = BasicShape.pathData(
      start: start, commands: commands, in: CGRect(x: 10, y: 0, width: 200, height: 100), context: LengthContext())
    // A radius of one percentage is of the size of the box that doesn't depend on the direction.
    let r = hypot(200, 100) / sqrt(2) / 2
    let expected: [(PathSegmentType, [Double])] = [
      (.M, [10, 40]),
      // A control point of a curve to a point is a position in the box.
      (.Q, [10, -40, 90, 40]),
      // A control point of a curve by an offset is from the starting point.
      (.Q, [95, 45, 100, 40]),
      (.C, [11, 1, 12, 2, 10, 0]),
      (.T, [20, 0]),
      (.S, [23, 3, 10, 0]),
      (.A, [r, r, 90, 1, 1, 20, 0]),
      (.A, [20, 20, 0, 0, 0, 10, 0]),
      (.M, [10, 0]),
      (.Z, []),
    ]
    #expect(data.commands.map(\.type) == expected.map(\.0))
    for (command, (_, values)) in zip(data.commands, expected) {
      #expect(command.values.count == values.count)
      #expect(zip(command.values, values).allSatisfy { abs($0 - $1) < 0.001 }, "\(command.values) isn't \(values)")
    }
  }

  @Test(
    "rect() and xywh() compute to inset(), and path() and shape() are written as browsers write them",
    arguments: [
      ("rect(10px 70px 60px 20px round 5px)", "inset(10px calc(100% - 70px) calc(100% - 60px) 20px round 5px)"),
      ("rect(auto auto 50% 25%)", "inset(0% 0% 50% 25%)"),
      ("xywh(10% 20px 50% 30px round 0 10px)", "inset(20px 40% calc(100% - 50px) 10% round 0px 10px)"),
      ("xywh(1px 2px 3px 4px)", "inset(2px calc(100% - 4px) calc(100% - 6px) 1px)"),
      ("path(nonzero, 'M 0 0 L 80 0 Z')", "path(\"M 0 0 L 80 0 Z\")"),
      ("path(evenodd, 'M0,0 H 80 V80Z') fill-box", "path(evenodd, \"M 0 0 H 80 V 80 Z\") fill-box"),
      (
        "shape(evenodd from left top, hline to x-end, vline by 50%, curve to right bottom with 10px 20px from start / 0 0, "
          + "smooth by 5px 5px, arc to 0 0 of 40px cw large rotate 10deg, move by 1px 1px, close)",
        "shape(evenodd from 0% 0%, hline to 100%, vline by 50%, curve to 100% 100% with 10px 20px from start / 0px 0px, "
          + "smooth by 5px 5px, arc to 0px 0px of 40px cw large rotate 10deg, move by 1px 1px, close)"
      ),
      (
        "shape(from center, arc by 10px 0 of 50% 20%, curve by 10px 10px with 1px 1px, smooth to 0 0 with 1px 1px from end)",
        "shape(from 50% 50%, arc by 10px 0px of 50% 20%, curve by 10px 10px with 1px 1px, smooth to 0px 0px with 1px 1px from end)"
      ),
    ])
  func computedValues(text: String, value: String) throws {
    #expect(CSSText.clipPath(try #require(clipPath(text))) == value)
  }

  @Test("a polygon keeps its fill rule, and a reference box alone is the box")
  func fillRules() throws {
    let box = CGRect(x: 0, y: 0, width: 10, height: 10)
    #expect(try #require(clipPath("path(evenodd, 'M 0 0 H 1 V 1 Z')")?.shapePath(in: box, context: LengthContext())).fillRule == .evenodd)
    #expect(try #require(clipPath("path('M 0 0 H 1 V 1 Z')")?.shapePath(in: box, context: LengthContext())).fillRule == .nonzero)
    #expect(try #require(clipPath("shape(evenodd from 0 0, line to 1px 1px)")?.shapePath(in: box, context: LengthContext())).fillRule == .evenodd)
    #expect(try #require(clipPath("polygon(evenodd, 0 0, 1px 0, 1px 1px)")?.shapePath(in: box, context: LengthContext())).fillRule == .evenodd)
    #expect(try #require(clipPath("polygon(0 0, 1px 0, 1px 1px)")?.shapePath(in: box, context: LengthContext())).fillRule == .nonzero)
    #expect(try #require(clipPath("view-box")?.shapePath(in: box, context: LengthContext())).path.boundingBoxOfPath == box)
    #expect(SVGClipPath.url(url: "a").shapePath(in: box, context: LengthContext()) == nil)
  }

  @Test("shapes of the same kind with the same box are interpolated, and other values change discretely")
  func interpolation() throws {
    let resolver = StyleResolver(style: .initial, parent: .initial, root: .initial)
    let from = try #require(clipPath("circle(10px at 0 0)"))
    let to = try #require(clipPath("circle(20px at 10px 20px)"))
    #expect(ClipPathProperty.interpolates(from, to, in: resolver))
    #expect(
      ClipPathProperty.interpolated(from, to, progress: 0.5, in: resolver)
        == .shape(.circle(radius: .length(.pixel(15)), center: ShapePosition(x: .pixel(5), y: .pixel(10))), box: .strokeBox))
    let polygons = (try #require(clipPath("polygon(0 0, 10px 0, 0 10px)")), try #require(clipPath("polygon(10px 10px, 20px 0, 0 20px)")))
    #expect(ClipPathProperty.interpolates(polygons.0, polygons.1, in: resolver))
    let insets = (try #require(clipPath("inset(0 round 2px)")), try #require(clipPath("inset(10% round 4px)")))
    #expect(ClipPathProperty.interpolates(insets.0, insets.1, in: resolver))
    // An overshoot doesn't make a radius negative.
    let radii = (try #require(clipPath("circle(10px)")), try #require(clipPath("circle(20px)")))
    #expect(
      ClipPathProperty.interpolated(radii.0, radii.1, progress: -2, in: resolver)
        == .shape(.circle(radius: .length(.pixel(0)), center: .center), box: .strokeBox))
    // SMIL animations change clip paths discretely.
    #expect(!ClipPathProperty.isInterpolable)
  }

  @Test(
    "rect() and xywh() are interpolated as inset(), and path() and shape() with the same commands are interpolated",
    arguments: [
      ("rect(10px 50% 100% 20px)", "inset(20px 10% 10% 0px)", "inset(15px 30% 5% 10px)"),
      ("xywh(0px 0px 100% 50%)", "inset(10px 20% 10% 10px)", "inset(5px 10% 30% 5px)"),
      ("path('M 0 0 L 10 10')", "path('M 10 0 L 20 20')", "path(\"M 5 0 L 15 15\")"),
      ("path('M 0 0 L 10 10')", "shape(from 10px 0px, line to 20px 20px)", "shape(from 5px 0px, line to 15px 15px)"),
      (
        "shape(from 0px 0px, arc to 10px 0px of 5px)", "shape(from 0px 0px, arc to 20px 0px of 15px cw large)",
        "shape(from 0px 0px, arc to 15px 0px of 10px cw large)"
      ),
      (
        "shape(from 0% 0%, curve by 10px 0px with 1px 1px / 2px 2px from end, hline to 10%)",
        "shape(from 100% 0%, curve by 20px 0px with 3px 3px / 4px 4px from end, hline to 30%)",
        "shape(from 50% 0%, curve by 15px 0px with 2px 2px / 3px 3px from end, hline to 20%)"
      ),
    ])
  func commandInterpolation(a: String, b: String, value: String) throws {
    let resolver = StyleResolver(style: .initial, parent: .initial, root: .initial)
    let (from, to) = (try #require(clipPath(a)), try #require(clipPath(b)))
    #expect(ClipPathProperty.interpolates(from, to, in: resolver))
    #expect(CSSText.clipPath(ClipPathProperty.interpolated(from, to, progress: 0.5, in: resolver)) == value)
  }

  @Test(
    "shapes of different kinds or boxes, with different numbers of points, and other values change discretely",
    arguments: [
      ("circle(10px)", "circle(10px) fill-box"), ("circle(10px)", "ellipse(10px 10px)"), ("circle()", "circle(10px)"),
      ("polygon(0 0, 1px 1px, 2px 0)", "polygon(evenodd, 0 0, 1px 1px, 2px 0)"),
      ("polygon(0 0, 1px 1px, 2px 0)", "polygon(0 0, 1px 1px)"), ("url(#a)", "url(#b)"), ("circle()", "none"),
      ("path('M 0 0 L 1 1')", "path('M 0 0 l 1 1')"), ("path('M 0 0 L 1 1')", "path(evenodd, 'M 0 0 L 1 1')"),
      ("path('M 0 0 L 1 1')", "path('M 0 0 L 1 1 L 2 2')"), ("path('M 0 0 L 1 1')", "inset(1px)"),
      ("shape(from 0 0, line to 1px 1px)", "shape(from 0 0, line by 1px 1px)"),
      ("shape(from 0 0, curve to 1px 1px with 1px 1px)", "shape(from 0 0, curve to 1px 1px with 1px 1px / 1px 1px)"),
      ("shape(from 0 0, curve to 1px 1px with 1px 1px)", "shape(from 0 0, curve to 1px 1px with 1px 1px from start)"),
      ("shape(from 0 0, arc to 1px 1px of 1px)", "shape(from 0 0, arc to 1px 1px of 1px 2px)"),
    ])
  func discreteInterpolation(a: String, b: String) throws {
    let resolver = StyleResolver(style: .initial, parent: .initial, root: .initial)
    let (from, to) = (try #require(clipPath(a)), try #require(clipPath(b)))
    #expect(!ClipPathProperty.interpolates(from, to, in: resolver))
    #expect(ClipPathProperty.interpolated(from, to, progress: 0.4, in: resolver) == from)
  }
}
