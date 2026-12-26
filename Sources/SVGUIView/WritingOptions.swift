import Foundation

extension SVGDocument {
  /// What ``SVGDocument/svgData(options:)`` and
  /// ``SVGDocument/writeSVG(to:options:)`` write differently from the
  /// document.
  public struct WritingOptions: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
      self.rawValue = rawValue
    }

    /// Writes the basic shapes that text follows, such as the `circle`
    /// element of a ``SVGTextPath``, as `path` elements of the same shape.
    ///
    /// Chrome doesn't draw text on a basic shape. It draws the text on a
    /// `path` element, as other browsers do.
    ///
    /// ```swift
    /// let data = view.document.svgData(options: .textShapesAsPaths)
    /// // <circle id="badge" cx="50" cy="50" r="40" fill="none"/> is written as
    /// // <path d="M90 50A40 40 0 0 1 50 90…Z" fill="none" id="badge"/>
    /// ```
    ///
    /// The `path` element keeps the children and the other attributes of the
    /// shape, and starts and goes as SVG 2 specifies the path of the shape,
    /// so the text stays where it is. A document that is read again from the
    /// data has the `path` elements, and no longer the basic shapes.
    ///
    /// - A rule of a style sheet that selects the shape by its name or by an
    ///   attribute of its geometry, such as `circle { fill: red }`, doesn't
    ///   apply to the `path` element, and a rule for `path` elements does.
    /// - Browsers draw the markers of a `path` element, such as its
    ///   `marker-start`, and don't draw the ones of a `circle`, an `ellipse`
    ///   or a `rect` element, which SVG 2 draws and a view does too.
    /// - A percentage is written as the length that it has in the view. A
    ///   shape with percentages of a view that has no size yet is written as
    ///   it is, and so are the shapes of a document that no view shows.
    /// - A shape whose geometry is animated, such as with an `animate`
    ///   element for `r`, is written as it is, since the `path` element
    ///   wouldn't move.
    public static let textShapesAsPaths = WritingOptions(rawValue: 1 << 0)
  }
}
