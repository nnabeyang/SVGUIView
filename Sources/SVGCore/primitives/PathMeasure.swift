import CoreGraphics
import Foundation

/// Path data flattened into lines, which finds the points along the path by their distances from its start, as
/// `<animateMotion>` moves an element along a path.
///
/// A moveto in the middle of the path jumps to its point without adding to the distance.
package struct PathMeasure: Sendable {
  /// A line of the flattened path.
  private struct Segment: Sendable {
    let start: CGPoint
    let end: CGPoint
    /// The distance along the path at the end of the line.
    let distance: Double

    /// The direction of the line, with a length of 1, or zero for a line without a length.
    var direction: CGPoint {
      let length = hypot(end.x - start.x, end.y - start.y)
      return length > 0 ? CGPoint(x: (end.x - start.x) / length, y: (end.y - start.y) / length) : .zero
    }
  }

  private var segments = [Segment]()
  /// The point that the path starts at, or `nil` for path data without a moveto.
  private(set) var start: CGPoint?
  /// The distances along the path at the ends of its commands, which are the vertices that the linear and discrete
  /// calculation modes of `<animateMotion>` go through. The first is 0, at the first moveto.
  private(set) var vertexDistances = [Double]()
  /// The point that the path ends at, or `nil` for path data without a moveto.
  private(set) var end: CGPoint?
  /// Whether the path is one subpath that's closed.
  private(set) var isClosed = false
  /// The `pathLength` of the shape that the path is of, which the start offset of text on the path is relative to, or
  /// `nil` without one.
  var authorLength: Double?

  /// The length of the path.
  package var length: Double { segments.last?.distance ?? 0 }

  /// The number of lines that each curve is divided into.
  private static let curveSteps = 64

  /// - Parameter transform: The transform that the points of the path are measured in.
  init(_ data: PathData, transform: CGAffineTransform = .identity) {
    let context = SVGPathContext()
    // The subpaths that draw something, and whether a moveto has begun one that hasn't drawn yet. A closepath is
    // followed by a moveto to the start of its subpath.
    var subpaths = 0
    var begins = false
    var count = 0
    var current = CGPoint.zero
    var subpathStart = CGPoint.zero
    for command in data.commands {
      context.apply(command)
      // Commands before the first moveto draw nothing, and have no vertex.
      guard let path = context.path else { continue }
      // The elements that the command added, after the ones of the commands before it.
      var elements = [(type: CGPathElementType, points: [CGPoint])]()
      var index = 0
      path.applyWithBlock { element in
        defer { index += 1 }
        guard index >= count else { return }
        let element = element.pointee
        let pointCount =
          switch element.type {
          case .moveToPoint, .addLineToPoint: 1
          case .addQuadCurveToPoint: 2
          case .addCurveToPoint: 3
          default: 0
          }
        elements.append((element.type, (0..<pointCount).map { element.points[$0].applying(transform) }))
      }
      for (type, points) in elements {
        if type != .moveToPoint, begins {
          subpaths += 1
          begins = false
          isClosed = false
        }
        switch type {
        case .moveToPoint:
          current = points[0]
          subpathStart = current
          if start == nil { start = current }
          begins = true
        case .addLineToPoint:
          add(from: current, to: points[0])
          current = points[0]
        case .addQuadCurveToPoint:
          let (from, control, end) = (current, points[0], points[1])
          addCurve(from: current) { t in
            let u = 1 - t
            return CGPoint(
              x: u * u * from.x + 2 * u * t * control.x + t * t * end.x,
              y: u * u * from.y + 2 * u * t * control.y + t * t * end.y)
          }
          current = end
        case .addCurveToPoint:
          let (from, control1, control2, end) = (current, points[0], points[1], points[2])
          addCurve(from: current) { t in
            let u = 1 - t
            let a = u * u * u
            let b = 3 * u * u * t
            let c = 3 * u * t * t
            let d = t * t * t
            return CGPoint(
              x: a * from.x + b * control1.x + c * control2.x + d * end.x,
              y: a * from.y + b * control1.y + c * control2.y + d * end.y)
          }
          current = end
        case .closeSubpath:
          add(from: current, to: subpathStart)
          current = subpathStart
          isClosed = subpaths == 1
        @unknown default:
          break
        }
      }
      count = index
      vertexDistances.append(length)
    }
    if start != nil { end = current }
  }

  private mutating func add(from start: CGPoint, to end: CGPoint) {
    let distance = length + hypot(end.x - start.x, end.y - start.y)
    segments.append(Segment(start: start, end: end, distance: distance))
  }

  private mutating func addCurve(from start: CGPoint, point: (Double) -> CGPoint) {
    var previous = start
    for step in 1...Self.curveSteps {
      let next = point(Double(step) / Double(Self.curveSteps))
      add(from: previous, to: next)
      previous = next
    }
  }

  /// The path in the other direction, from its end to its start.
  func reversed() -> PathMeasure {
    var reversed = self
    var distance = 0.0
    reversed.segments = segments.reversed().map { segment in
      distance += hypot(segment.end.x - segment.start.x, segment.end.y - segment.start.y)
      return Segment(start: segment.end, end: segment.start, distance: distance)
    }
    reversed.start = end
    reversed.end = start
    reversed.vertexDistances = vertexDistances.reversed().map { length - $0 }
    return reversed
  }

  /// The point at a distance along the path, which is clamped to the path, and the angle in degrees of the
  /// direction that the path goes in there, or `nil` for path data without a moveto.
  package func point(atDistance distance: Double) -> (point: CGPoint, angle: Double)? {
    guard start != nil else { return nil }
    return point(onPathAt: min(max(distance, 0), length))
  }

  /// The place on the path that's closest to a point: its distance along the path, how far the point is from it, and
  /// whether the point is on the left of the path as the path goes, where text on the path stands, or `nil` if it's on
  /// neither side or the path has no length. The first place is found if more than one is as close.
  package func closest(to point: CGPoint) -> (distance: Double, gap: Double, isOnLeft: Bool?)? {
    var best: (index: Int, progress: Double, distance: Double, gap: Double)?
    var previous = 0.0
    for (index, segment) in segments.enumerated() {
      defer { previous = segment.distance }
      let length = segment.distance - previous
      guard length > 0 else { continue }
      let dx = segment.end.x - segment.start.x
      let dy = segment.end.y - segment.start.y
      let along = ((point.x - segment.start.x) * dx + (point.y - segment.start.y) * dy) / (length * length)
      let progress = min(max(along, 0), 1)
      let gap = hypot(point.x - segment.start.x - progress * dx, point.y - segment.start.y - progress * dy)
      if gap < best?.gap ?? .infinity {
        best = (index, progress, previous + progress * length, gap)
      }
    }
    guard let best else { return nil }
    // At a corner, the point can be on one side of the line before it and on the other side of the line after it, and
    // the direction between the ones of the two lines tells the side.
    let segment = segments[best.index]
    var direction = segment.direction
    let neighbor =
      best.progress == 0
      ? segments.last { $0.end == segment.start && $0.direction != .zero }
      : best.progress == 1 ? segments.first { $0.start == segment.end && $0.direction != .zero } : nil
    if let other = neighbor?.direction, direction.x + other.x != 0 || direction.y + other.y != 0 {
      direction = CGPoint(x: direction.x + other.x, y: direction.y + other.y)
    }
    let x = point.x - segment.start.x - best.progress * (segment.end.x - segment.start.x)
    let y = point.y - segment.start.y - best.progress * (segment.end.y - segment.start.y)
    let cross = direction.x * y - direction.y * x
    return (best.distance, best.gap, abs(cross) < 1e-9 ? nil : cross < 0)
  }

  /// The point at a distance along the path, and the angle in degrees of the direction that the path goes in there,
  /// or `nil` if the distance isn't on the path.
  func point(onPathAt distance: Double) -> (point: CGPoint, angle: Double)? {
    guard let start, distance >= 0, distance <= length else { return nil }
    var previous = 0.0
    for segment in segments {
      defer { previous = segment.distance }
      let length = segment.distance - previous
      guard length > 0, segment.distance >= distance else { continue }
      let progress = (distance - previous) / length
      let point = CGPoint(
        x: segment.start.x + (segment.end.x - segment.start.x) * progress,
        y: segment.start.y + (segment.end.y - segment.start.y) * progress)
      let angle = atan2(segment.end.y - segment.start.y, segment.end.x - segment.start.x) * 180 / .pi
      return (point, angle)
    }
    return (start, 0)
  }
}
