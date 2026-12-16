import CoreGraphics
import Foundation
import _CSSParser

/// A command of `shape()` of CSS Shapes 1. A point `to` is from the top left corner of the reference box, and a
/// point `by` is an offset from the starting point of the command. Percentages are of the width or the height of
/// the reference box.
enum ShapeCommand: Sendable, Equatable {
  /// Starts a new subpath.
  case move(ShapeEndPoint)
  case line(ShapeEndPoint)
  /// A line to an x coordinate, or by an offset along the x axis.
  case hline(isRelative: Bool, x: SVGLength)
  /// A line to a y coordinate, or by an offset along the y axis.
  case vline(isRelative: Bool, y: SVGLength)
  /// A quadratic curve with one control point, or a cubic curve with two.
  case curve(ShapeEndPoint, controls: [ShapeControlPoint])
  /// A curve whose first control point reflects the last one of the curve before it: a quadratic curve without a
  /// control point, or a cubic curve with its second one.
  case smooth(ShapeEndPoint, control: ShapeControlPoint?)
  /// An arc of an ellipse with one radius, which is a percentage of the size of the reference box that doesn't
  /// depend on the direction, or two. The rotation is in degrees.
  case arc(ShapeEndPoint, radii: [SVGLength], isClockwise: Bool, isLarge: Bool, rotation: Double)
  case close
}

/// The end point of a command of `shape()`.
struct ShapeEndPoint: Sendable, Equatable {
  /// Whether the point is an offset `by` from the starting point, rather than a point `to`.
  var isRelative: Bool
  var point: ShapePosition
}

/// A control point of a curve of `shape()`.
struct ShapeControlPoint: Sendable, Equatable {
  enum Anchor: String, Sendable {
    case start
    case end
    case origin
  }

  var point: ShapePosition
  /// The point that `from` makes the control point relative to, or `nil` without `from`, which is the top left
  /// corner of the reference box for a position of a curve `to` a point, and the starting point otherwise.
  var anchor: Anchor?

  /// The point that the control point is relative to, in a curve whose end point is relative or not.
  func resolvedAnchor(isRelative: Bool) -> Anchor {
    anchor ?? (isRelative ? .start : .origin)
  }
}

// MARK: - Parsing

extension BasicShape {
  /// `path()`: an optional fill rule and path data, which is invalid if it has an error or draws nothing, as
  /// CSS Shapes 1 says.
  static func pathFunction(_ input: inout _CSSParser.Parser) -> BasicShape? {
    var fillRule = FillRule.nonzero
    let state = input.state
    if case .success(.ident(let name)) = input.next(), let rule = FillRule(rawValue: name.lowercased()) {
      guard case .success = input.expectComma() else { return nil }
      fillRule = rule
    } else {
      input.reset(state: state)
    }
    guard case .success(let text) = input.expectString(), let data = PathData(validating: text),
      data.commands.contains(where: { ![.M, .m, .Z, .z].contains($0.type) })
    else { return nil }
    return .path(fillRule: fillRule, data: data)
  }

  /// `shape()`: an optional fill rule, the starting point after `from`, and the commands.
  static func shapeFunction(_ input: inout _CSSParser.Parser, origin: DeclarationOrigin) -> BasicShape? {
    var fillRule = FillRule.nonzero
    let state = input.state
    if case .success(.ident(let name)) = input.next(), let rule = FillRule(rawValue: name.lowercased()) {
      fillRule = rule
    } else {
      input.reset(state: state)
    }
    guard keyword(&input, "from"), let (start, _) = position(&input, origin: origin),
      case .success = input.expectComma()
    else { return nil }
    var commands = [ShapeCommand]()
    repeat {
      guard let command = command(&input, origin: origin) else { return nil }
      commands.append(command)
    } while input.tryParse({ $0.expectComma() }).isSuccess
    return .shape(fillRule: fillRule, start: start, commands: commands)
  }

  private static func command(_ input: inout _CSSParser.Parser, origin: DeclarationOrigin) -> ShapeCommand? {
    guard case .success(.ident(let name)) = input.next() else { return nil }
    switch name.lowercased() {
    case "move":
      return endPoint(&input, origin: origin).map(ShapeCommand.move)
    case "line":
      return endPoint(&input, origin: origin).map(ShapeCommand.line)
    case "hline":
      return lineCoordinate(&input, origin: origin, keywords: ["left": 0, "x-start": 0, "center": 50, "right": 100, "x-end": 100])
        .map { ShapeCommand.hline(isRelative: $0, x: $1) }
    case "vline":
      return lineCoordinate(&input, origin: origin, keywords: ["top": 0, "y-start": 0, "center": 50, "bottom": 100, "y-end": 100])
        .map { ShapeCommand.vline(isRelative: $0, y: $1) }
    case "curve":
      guard let end = endPoint(&input, origin: origin), keyword(&input, "with"),
        let first = controlPoint(&input, origin: origin, isRelative: end.isRelative)
      else { return nil }
      var controls = [first]
      if input.tryParse({ $0.expectDelim(expectedValue: "/") }).isSuccess {
        guard let second = controlPoint(&input, origin: origin, isRelative: end.isRelative) else { return nil }
        controls.append(second)
      }
      return .curve(end, controls: controls)
    case "smooth":
      guard let end = endPoint(&input, origin: origin) else { return nil }
      guard keyword(&input, "with") else { return .smooth(end, control: nil) }
      return controlPoint(&input, origin: origin, isRelative: end.isRelative).map { .smooth(end, control: $0) }
    case "arc":
      return arc(&input, origin: origin)
    case "close":
      return .close
    default:
      return nil
    }
  }

  /// The end point after `to` or `by`. A point `to` is a position, and an offset `by` is a pair of coordinates.
  private static func endPoint(_ input: inout _CSSParser.Parser, origin: DeclarationOrigin) -> ShapeEndPoint? {
    guard case .success(.ident(let name)) = input.next() else { return nil }
    switch name.lowercased() {
    case "to": return position(&input, origin: origin).map { ShapeEndPoint(isRelative: false, point: $0.position) }
    case "by": return coordinatePair(&input, origin: origin).map { ShapeEndPoint(isRelative: true, point: $0) }
    default: return nil
    }
  }

  /// The coordinate of `hline` or `vline` after `to` or `by`. A coordinate `to` can be a keyword of the position.
  private static func lineCoordinate(
    _ input: inout _CSSParser.Parser, origin: DeclarationOrigin, keywords: [String: CGFloat]
  ) -> (isRelative: Bool, value: SVGLength)? {
    guard case .success(.ident(let name)) = input.next() else { return nil }
    switch name.lowercased() {
    case "to":
      let state = input.state
      if case .success(.ident(let name)) = input.next() {
        return keywords[name.lowercased()].map { (false, .percent($0)) }
      }
      input.reset(state: state)
      return lengthPercentage(&input, origin: origin).map { (false, $0) }
    case "by":
      return lengthPercentage(&input, origin: origin).map { (true, $0) }
    default:
      return nil
    }
  }

  /// A control point after `with`: a position for a curve `to` a point, or a pair of coordinates with an optional
  /// `from` and the point that it's relative to.
  private static func controlPoint(
    _ input: inout _CSSParser.Parser, origin: DeclarationOrigin, isRelative: Bool
  ) -> ShapeControlPoint? {
    let point: ShapePosition
    let isPair: Bool
    if isRelative {
      guard let pair = coordinatePair(&input, origin: origin) else { return nil }
      (point, isPair) = (pair, true)
    } else {
      guard let position = position(&input, origin: origin) else { return nil }
      (point, isPair) = (position.position, position.isPair)
    }
    guard keyword(&input, "from") else { return ShapeControlPoint(point: point, anchor: nil) }
    guard isPair, case .success(.ident(let name)) = input.next(),
      let anchor = ShapeControlPoint.Anchor(rawValue: name.lowercased())
    else { return nil }
    return ShapeControlPoint(point: point, anchor: anchor)
  }

  /// `arc`: the end point, and the radii after `of`, the direction, the size and the rotation in any order. The
  /// radii are needed.
  private static func arc(_ input: inout _CSSParser.Parser, origin: DeclarationOrigin) -> ShapeCommand? {
    guard let end = endPoint(&input, origin: origin) else { return nil }
    var radii: [SVGLength]?
    var (isClockwise, isLarge, rotation): (Bool?, Bool?, Double?) = (nil, nil, nil)
    while !input.isExhausted() {
      let state = input.state
      guard case .success(.ident(let name)) = input.next() else {
        input.reset(state: state)
        break
      }
      switch name.lowercased() {
      case "of" where radii == nil:
        var values = [SVGLength]()
        while values.count < 2 {
          let state = input.state
          guard let value = lengthPercentage(&input, origin: origin) else {
            input.reset(state: state)
            break
          }
          values.append(value)
        }
        guard !values.isEmpty else { return nil }
        radii = values
      case "cw" where isClockwise == nil: isClockwise = true
      case "ccw" where isClockwise == nil: isClockwise = false
      case "large" where isLarge == nil: isLarge = true
      case "small" where isLarge == nil: isLarge = false
      case "rotate" where rotation == nil:
        guard let angle = cssAngle(&input, origin: origin) else { return nil }
        rotation = angle
      default:
        return nil
      }
    }
    guard let radii else { return nil }
    return .arc(end, radii: radii, isClockwise: isClockwise ?? false, isLarge: isLarge ?? false, rotation: rotation ?? 0)
  }

  /// A position of one, two or four values, the longest that the next values make, and whether it's two lengths.
  private static func position(
    _ input: inout _CSSParser.Parser, origin: DeclarationOrigin
  ) -> (position: ShapePosition, isPair: Bool)? {
    var values = [OriginValue]()
    var states = [input.state]
    while values.count < 4 {
      let state = input.state
      guard let value = originValue(&input, origin: origin) else {
        input.reset(state: state)
        break
      }
      values.append(value)
      states.append(input.state)
    }
    for count in [4, 2, 1] where count <= values.count {
      let prefix = Array(values.prefix(count))
      guard let position = ShapePosition(values: prefix) else { continue }
      input.reset(state: states[count])
      return (position, count == 2 && !prefix[0].isKeyword && !prefix[1].isKeyword)
    }
    input.reset(state: states[0])
    return nil
  }

  /// Two lengths, which are the x and the y coordinates.
  private static func coordinatePair(_ input: inout _CSSParser.Parser, origin: DeclarationOrigin) -> ShapePosition? {
    guard let x = lengthPercentage(&input, origin: origin), let y = lengthPercentage(&input, origin: origin) else {
      return nil
    }
    return ShapePosition(x: x, y: y)
  }

  /// Whether the next token is the keyword, which it takes if it is.
  private static func keyword(_ input: inout _CSSParser.Parser, _ keyword: String) -> Bool {
    let state = input.state
    if case .success(.ident(let name)) = input.next(), name.lowercased() == keyword { return true }
    input.reset(state: state)
    return false
  }
}

// MARK: - Geometry

extension BasicShape {
  /// The path data of the commands of `shape()` in a reference box, in absolute coordinates of the user space.
  static func pathData(
    start: ShapePosition, commands: [ShapeCommand], in box: CGRect, context: any SVGLengthContext
  ) -> PathData {
    func offset(_ position: ShapePosition) -> CGPoint {
      CGPoint(x: position.x.value(total: box.width, context: context), y: position.y.value(total: box.height, context: context))
    }
    var current = start.point(in: box, context: context)
    var subpath = current
    func point(_ end: ShapeEndPoint) -> CGPoint {
      let base = end.isRelative ? current : box.origin
      let offset = offset(end.point)
      return CGPoint(x: base.x + offset.x, y: base.y + offset.y)
    }
    func controlPoint(_ control: ShapeControlPoint, end: ShapeEndPoint, to endPoint: CGPoint) -> [Double] {
      let base: CGPoint =
        switch control.resolvedAnchor(isRelative: end.isRelative) {
        case .start: current
        case .end: endPoint
        case .origin: box.origin
        }
      let offset = offset(control.point)
      return [base.x + offset.x, base.y + offset.y]
    }
    var data = [PathCommand(type: .M, values: [current.x, current.y])]
    for command in commands {
      switch command {
      case .move(let end):
        current = point(end)
        subpath = current
        data.append(PathCommand(type: .M, values: [current.x, current.y]))
      case .line(let end):
        current = point(end)
        data.append(PathCommand(type: .L, values: [current.x, current.y]))
      case .hline(let isRelative, let x):
        current.x = (isRelative ? current.x : box.minX) + x.value(total: box.width, context: context)
        data.append(PathCommand(type: .L, values: [current.x, current.y]))
      case .vline(let isRelative, let y):
        current.y = (isRelative ? current.y : box.minY) + y.value(total: box.height, context: context)
        data.append(PathCommand(type: .L, values: [current.x, current.y]))
      case .curve(let end, let controls):
        let endPoint = point(end)
        let values = controls.flatMap { controlPoint($0, end: end, to: endPoint) }
        data.append(PathCommand(type: controls.count == 1 ? .Q : .C, values: values + [endPoint.x, endPoint.y]))
        current = endPoint
      case .smooth(let end, let control):
        let endPoint = point(end)
        if let control {
          data.append(PathCommand(type: .S, values: controlPoint(control, end: end, to: endPoint) + [endPoint.x, endPoint.y]))
        } else {
          data.append(PathCommand(type: .T, values: [endPoint.x, endPoint.y]))
        }
        current = endPoint
      case .arc(let end, let radii, let isClockwise, let isLarge, let rotation):
        let endPoint = point(end)
        let (rx, ry): (CGFloat, CGFloat)
        if radii.count == 1 {
          let r = radii[0].value(total: hypot(box.width, box.height) / sqrt(2), context: context)
          (rx, ry) = (r, r)
        } else {
          (rx, ry) = (radii[0].value(total: box.width, context: context), radii[1].value(total: box.height, context: context))
        }
        // A negative radius is its absolute value, as an arc of path data is.
        data.append(
          PathCommand(
            type: .A, values: [abs(rx), abs(ry), rotation, isLarge ? 1 : 0, isClockwise ? 1 : 0, endPoint.x, endPoint.y]))
        current = endPoint
      case .close:
        data.append(PathCommand(type: .Z, values: []))
        current = subpath
      }
    }
    return PathData(commands: data)
  }
}

extension PathData {
  /// The path of the path data, moved by an offset.
  func path(from origin: CGPoint) -> CGPath {
    let context = SVGPathContext()
    for command in commands {
      context.apply(command)
    }
    let path = context.path ?? CGMutablePath()
    guard origin != .zero else { return path }
    var transform = CGAffineTransform(translationX: origin.x, y: origin.y)
    return path.copy(using: &transform) ?? path
  }
}

// MARK: - Animation

extension BasicShape {
  /// The interpolation of `path()` and `shape()`, which needs the same fill rule and the same commands, `by` or
  /// `to` the same as each other, as CSS Shapes 1 says. A curve needs the same number of control points, each
  /// relative to the same point. Arcs that go in different directions go clockwise, and arcs of different sizes
  /// are large. The interpolation of two `path()` is `path()`, and the others are `shape()`.
  func interpolatedCommands(to other: BasicShape, progress: Double) -> BasicShape? {
    if case .path(let rule, let from) = self, case .path(let otherRule, let to) = other {
      guard rule == otherRule, from.commands.map(\.type) == to.commands.map(\.type),
        let data = from.interpolated(to: to, progress: progress)
      else { return nil }
      return .path(fillRule: rule, data: data)
    }
    guard let (rule, start, commands) = shapeCommands, let (otherRule, otherStart, otherCommands) = other.shapeCommands,
      rule == otherRule, commands.count == otherCommands.count,
      let point = Self.interpolated(start, otherStart, progress: progress)
    else { return nil }
    var result = [ShapeCommand]()
    for (from, to) in zip(commands, otherCommands) {
      guard let command = Self.interpolated(from, to, progress: progress) else { return nil }
      result.append(command)
    }
    return .shape(fillRule: rule, start: point, commands: result)
  }

  /// The fill rule, the starting point and the commands of `shape()`, or of `path()` as `shape()` with its numbers
  /// in pixels.
  private var shapeCommands: (FillRule, ShapePosition, [ShapeCommand])? {
    switch self {
    case .shape(let rule, let start, let commands):
      return (rule, start, commands)
    case .path(let rule, let data):
      guard let first = data.commands.first, first.type == .M || first.type == .m else { return nil }
      func position(_ values: ArraySlice<Double>) -> ShapePosition {
        ShapePosition(x: .pixel(values[values.startIndex]), y: .pixel(values[values.startIndex + 1]))
      }
      let commands = data.commands.dropFirst().map { command -> ShapeCommand in
        let v = command.values
        let isRelative = !command.type.isAbsolute
        func end(_ index: Int) -> ShapeEndPoint { ShapeEndPoint(isRelative: isRelative, point: position(v[index...])) }
        func control(_ index: Int) -> ShapeControlPoint { ShapeControlPoint(point: position(v[index...]), anchor: nil) }
        switch command.type {
        case .M, .m: return .move(end(0))
        case .L, .l: return .line(end(0))
        case .H, .h: return .hline(isRelative: isRelative, x: .pixel(v[0]))
        case .V, .v: return .vline(isRelative: isRelative, y: .pixel(v[0]))
        case .C, .c: return .curve(end(4), controls: [control(0), control(2)])
        case .Q, .q: return .curve(end(2), controls: [control(0)])
        case .S, .s: return .smooth(end(2), control: control(0))
        case .T, .t: return .smooth(end(0), control: nil)
        case .A, .a:
          return .arc(end(5), radii: [.pixel(v[0]), .pixel(v[1])], isClockwise: v[4] != 0, isLarge: v[3] != 0, rotation: v[2])
        case .Z, .z: return .close
        }
      }
      return (rule, position(first.values[...]), commands)
    default:
      return nil
    }
  }

  private static func interpolated(_ a: ShapePosition, _ b: ShapePosition, progress: Double) -> ShapePosition? {
    guard let x = a.x.interpolated(to: b.x, progress: progress), let y = a.y.interpolated(to: b.y, progress: progress)
    else { return nil }
    return ShapePosition(x: x, y: y)
  }

  private static func interpolated(_ a: ShapeEndPoint, _ b: ShapeEndPoint, progress: Double) -> ShapeEndPoint? {
    guard a.isRelative == b.isRelative, let point = interpolated(a.point, b.point, progress: progress) else { return nil }
    return ShapeEndPoint(isRelative: a.isRelative, point: point)
  }

  private static func interpolated(
    _ a: ShapeControlPoint, _ b: ShapeControlPoint, isRelative: Bool, progress: Double
  ) -> ShapeControlPoint? {
    guard a.resolvedAnchor(isRelative: isRelative) == b.resolvedAnchor(isRelative: isRelative),
      let point = interpolated(a.point, b.point, progress: progress)
    else { return nil }
    return ShapeControlPoint(point: point, anchor: a.anchor)
  }

  private static func interpolated(_ a: ShapeCommand, _ b: ShapeCommand, progress: Double) -> ShapeCommand? {
    func length(_ a: SVGLength, _ b: SVGLength) -> SVGLength? { a.interpolated(to: b, progress: progress) }
    switch (a, b) {
    case (.move(let p), .move(let q)):
      return interpolated(p, q, progress: progress).map(ShapeCommand.move)
    case (.line(let p), .line(let q)):
      return interpolated(p, q, progress: progress).map(ShapeCommand.line)
    case (.hline(let r1, let x1), .hline(let r2, let x2)) where r1 == r2:
      return length(x1, x2).map { .hline(isRelative: r1, x: $0) }
    case (.vline(let r1, let y1), .vline(let r2, let y2)) where r1 == r2:
      return length(y1, y2).map { .vline(isRelative: r1, y: $0) }
    case (.curve(let p, let c1), .curve(let q, let c2)) where c1.count == c2.count:
      guard let end = interpolated(p, q, progress: progress) else { return nil }
      var controls = [ShapeControlPoint]()
      for (a, b) in zip(c1, c2) {
        guard let control = interpolated(a, b, isRelative: end.isRelative, progress: progress) else { return nil }
        controls.append(control)
      }
      return .curve(end, controls: controls)
    case (.smooth(let p, let c1), .smooth(let q, let c2)):
      guard let end = interpolated(p, q, progress: progress) else { return nil }
      switch (c1, c2) {
      case (nil, nil):
        return .smooth(end, control: nil)
      case (let a?, let b?):
        return interpolated(a, b, isRelative: end.isRelative, progress: progress).map { .smooth(end, control: $0) }
      default:
        return nil
      }
    case (.arc(let p, let r1, let cw1, let large1, let rotation1), .arc(let q, let r2, let cw2, let large2, let rotation2))
    where r1.count == r2.count:
      guard let end = interpolated(p, q, progress: progress) else { return nil }
      var radii = [SVGLength]()
      for (a, b) in zip(r1, r2) {
        guard let radius = length(a, b) else { return nil }
        radii.append(radius)
      }
      return .arc(
        end, radii: radii, isClockwise: cw1 || cw2, isLarge: large1 || large2,
        rotation: rotation1 + (rotation2 - rotation1) * progress)
    case (.close, .close):
      return .close
    default:
      return nil
    }
  }
}
