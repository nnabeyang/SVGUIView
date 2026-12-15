import CoreGraphics
import Foundation
import _CSSParser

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

}

// MARK: - Geometry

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
  /// The interpolation of `path()`, which needs the same fill rule and the same commands, `by` or `to` the same as
  /// each other, as CSS Shapes 1 says.
  func interpolatedCommands(to other: BasicShape, progress: Double) -> BasicShape? {
    guard case .path(let rule, let from) = self, case .path(let otherRule, let to) = other, rule == otherRule,
      from.commands.map(\.type) == to.commands.map(\.type), let data = from.interpolated(to: to, progress: progress)
    else { return nil }
    return .path(fillRule: rule, data: data)
  }
}
