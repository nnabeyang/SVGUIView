import CoreGraphics
import CoreText
import Foundation

/// The positions that an element gives the characters of its text: the `x`, `y`, `dx`, `dy` and `rotate` attributes,
/// whose i-th values apply to the i-th character.
///
/// SVG 2 counts the characters by their code points here, and places a grapheme cluster, such as a letter with a
/// combining mark or an emoji of several ones, as one by the values of its first code point.
struct CharacterPositions {
  let x: [SVGLength]
  let y: [SVGLength]
  let dx: [SVGLength]
  let dy: [SVGLength]
  /// The rotations in degrees. The last one also applies to the characters after the list.
  let rotate: [Double]

  init(attributes: [String: String]) {
    x = Self.lengths(attributes["x"])
    y = Self.lengths(attributes["y"])
    dx = Self.lengths(attributes["dx"])
    dy = Self.lengths(attributes["dy"])
    rotate = Self.numbers(attributes["rotate"])
  }

  /// A list of lengths, which is empty if one of them isn't valid.
  private static func lengths(_ text: String?) -> [SVGLength] {
    let lengths = attributeItems(text ?? "").map { SVGLength(attribute: $0) }
    return lengths.contains(nil) ? [] : lengths.compactMap(\.self)
  }

  /// A list of numbers, which is empty if one of them isn't valid.
  private static func numbers(_ text: String?) -> [Double] {
    let numbers = attributeItems(text ?? "").map { Double($0) }
    return numbers.contains(nil) ? [] : numbers.compactMap(\.self)
  }

  /// Gives the characters of an element, in order, the positions that they don't have yet.
  ///
  /// The characters of the descendants of the element are given their positions first, so that the positions of
  /// the closest element win.
  func apply(to characters: inout ArraySlice<TextCharacter>, context: any GeometryContext) {
    var number = 0
    for index in characters.indices {
      defer { number += 1 + characters[index].laterShifts.count }
      if characters[index].x == nil, number < x.count {
        characters[index].x = x[number].value(context: context, mode: .width)
      }
      if characters[index].y == nil, number < y.count {
        characters[index].y = y[number].value(context: context, mode: .height)
      }
      if characters[index].dx == nil, number < dx.count {
        characters[index].dx = dx[number].value(context: context, mode: .width)
      }
      if characters[index].dy == nil, number < dy.count {
        characters[index].dy = dy[number].value(context: context, mode: .height)
      }
      if characters[index].rotate == nil, let last = rotate.last {
        characters[index].rotate = number < rotate.count ? rotate[number] : last
      }
      for later in characters[index].laterShifts.indices {
        let number = number + 1 + later
        if characters[index].laterShifts[later].dx == nil, number < dx.count {
          characters[index].laterShifts[later].dx = dx[number].value(context: context, mode: .width)
        }
        if characters[index].laterShifts[later].dy == nil, number < dy.count {
          characters[index].laterShifts[later].dy = dy[number].value(context: context, mode: .height)
        }
      }
    }
  }
}

/// A character of text, the element that it belongs to, and the position that the elements give it.
struct TextCharacter {
  let character: Character
  /// The element that the character belongs to, as an index into the elements of the text.
  var owner: Int
  var x: CGFloat?
  var y: CGFloat?
  var dx: CGFloat?
  var dy: CGFloat?
  /// The rotation in degrees.
  var rotate: Double?
  /// The `dx` and `dy` of each code point after the first one, which most characters don't have.
  var laterShifts: [(dx: CGFloat?, dy: CGFloat?)]
  /// The path that the character is laid out along, as an index into the paths of the text, or `nil` if it isn't in
  /// a `<textPath>`.
  var path: Int?

  init(character: Character, owner: Int, path: Int? = nil) {
    self.character = character
    self.owner = owner
    self.path = path
    laterShifts = Array(repeating: (nil, nil), count: character.unicodeScalars.count - 1)
  }

  /// Adds the `dx` and `dy` of the code points after the first one of each character to those of the next character,
  /// as SVG 2 accumulates them, once every element has given the characters its positions.
  static func carryLaterShifts(in characters: inout [TextCharacter]) {
    for (index, next) in zip(characters.indices, characters.indices.dropFirst()) {
      for shift in characters[index].laterShifts {
        if let dx = shift.dx { characters[next].dx = (characters[next].dx ?? 0) + dx }
        if let dy = shift.dy { characters[next].dy = (characters[next].dy ?? 0) + dy }
      }
    }
  }

  /// Whether the character starts a text chunk, because it has an absolute position.
  var startsChunk: Bool { x != nil || y != nil }
}

/// The characters of text shaped as one line, and ordered for bidirectional text, before they're placed.
struct TextLine {
  let line: CTLine
  /// The character of each UTF-16 code unit of the line, as an index into the characters of the text.
  let characters: [Int]
  /// The space that `letter-spacing` and `word-spacing` add after each character of the text, in the coordinates of
  /// the line.
  let spacings: [CGFloat]
  /// What to synthesize for the glyphs of the characters of each element of the text, or `nil` if nothing is.
  var syntheses: [FontSynthesis?] = []
  /// The characters that are drawn as small capitals by a smaller size of their font, whose lines are as high as the
  /// ones of the font.
  var smallCapitals: Set<Int> = []
  /// Whether a feature of the fonts, such as the proportional forms of East Asian characters, moves glyphs from where
  /// they start.
  var movesGlyphs = false
}

/// Where a typographic character of text is, in the user space, as the SVG DOM finds it.
package struct CharacterGeometry: Sendable, Equatable {
  /// The point on the baseline where the character starts, which is its right end in right-to-left text.
  package let start: CGPoint
  /// The point on the baseline where the character ends, after its advance.
  package let end: CGPoint
  /// The corners of the cell of the character, as high as the ascent and the descent of its font, in order around it.
  package let corners: [CGPoint]
  /// The angle of the direction of the advance of the character, or of its outline where it stands upright in
  /// vertical text, in radians.
  package let angle: CGFloat
  /// The corners of the character from the ascent to the descent of its font, without the leading below the
  /// descent that the cell has, in order around it, which the selection of a text that a person edits covers.
  package let textCorners: [CGPoint]
  /// How far the ascent of the font is from the baseline, across the line, which a caret goes up to.
  package let ascent: CGPoint
  /// How far the descent of the font is from the baseline, across the line, which a caret goes down to. A caret
  /// doesn't go down by the leading, as the caret of a text view doesn't.
  package let descent: CGPoint
}

/// A glyph of text and where it's drawn.
struct PlacedGlyph {
  /// The element of the character of the glyph, as an index into the elements of the text.
  var owner = 0
  /// The first character of the glyph, as an index into the characters of the text.
  var character = 0
  /// Whether the glyph is in a right-to-left run, where its character starts at its right end.
  var isRightToLeft = false
  var font: CTFont? = nil
  var glyph = CGGlyph()
  /// How the glyph is synthesized, or `nil` if it's drawn as it is in the font.
  var synthesis: GlyphSynthesis? = nil
  /// How far from its origin the center of a glyph is that stands upright in vertical text, or `nil` for a glyph that's
  /// in the line.
  var uprightCenter: CGFloat? = nil
  /// How far along the line a feature of the font moves the outline of the glyph from the origin of the glyph, which
  /// is in the transform of the outline for a glyph that stands upright in vertical text.
  var placement: CGFloat = 0
  /// The transform from the coordinates of the line, with the origin at the origin of the glyph, to the user space.
  /// In vertical text, the line is turned clockwise, and the bounds and the lines of `text-decoration` of the glyph
  /// are in it.
  let transform: CGAffineTransform
  /// The advance of the glyph along the line, in the coordinates of the line.
  let advance: CGFloat
  /// The transform of the outline of a glyph that stands upright in vertical text, instead of the transform, or
  /// `nil` if the glyph is in the line.
  var outline: CGAffineTransform? = nil
  /// How the glyph is bent along its path, instead of the transform, or `nil` if it isn't.
  var warp: GlyphWarp? = nil
  /// Whether the glyph is on a line of the text with its baseline horizontal, so that the lines of `text-decoration`
  /// of the glyphs next to it go on as one line.
  var isStraight = false

  /// The outline of the glyph in the coordinates of the line, with the origin at the origin of the glyph, or `nil` if
  /// it has none.
  var letter: CGPath? {
    guard let font else { return nil }
    let letter =
      synthesis.map { $0.outline(of: glyph, in: font, uprightCenter: uprightCenter) }
      ?? CTFontCreatePathForGlyph(font, glyph, nil)
    guard placement != 0 else { return letter }
    var translation = CGAffineTransform(translationX: placement, y: 0)
    return letter?.copy(using: &translation)
  }

  /// Adds a path in the coordinates of the line, with the origin at the origin of the glyph, to a path in the user
  /// space.
  func add(_ path: CGPath, to target: CGMutablePath) {
    if let warp {
      target.addPath(warp.bend(path))
    } else {
      target.addPath(path, transform: outline ?? transform)
    }
  }

  /// Adds a shape of a line of `text-decoration` in the coordinates of the line, with the origin at the origin of
  /// the glyph, to a path in the user space. The shape goes along the line, also for a glyph that stands upright in
  /// vertical text, and a glyph that's bent bends it with it.
  func addDecoration(_ path: CGPath, to target: CGMutablePath) {
    if let warp {
      target.addPath(warp.bend(path))
    } else {
      target.addPath(path, transform: transform)
    }
  }

  /// Adds a rectangle in the coordinates of the line, with the origin at the origin of the glyph, to a path in the
  /// user space. A glyph that's bent bends the rectangle with it, in pieces along its width.
  func add(_ rect: CGRect, to target: CGMutablePath) {
    guard let warp else {
      target.addRect(rect, transform: transform)
      return
    }
    let pieces = 8
    let xs = (0...pieces).map { rect.minX + rect.width * CGFloat($0) / CGFloat(pieces) }
    let outline = CGMutablePath()
    outline.addLines(between: xs.map { CGPoint(x: $0, y: rect.minY) } + xs.reversed().map { CGPoint(x: $0, y: rect.maxY) })
    outline.closeSubpath()
    target.addPath(warp.bend(outline))
  }
}

/// How a glyph is bent along a path, as `method="stretch"` of a `<textPath>` bends it: each point of its outline,
/// with the control points of its curves, is moved to the point of the path at its distance along the path, and
/// across the path by its distance from the baseline. Beyond the ends of the path, the points go on in the direction
/// of the path at its end.
struct GlyphWarp {
  let measure: PathMeasure
  /// The transform of the outline in the coordinates of the line before it's bent, with the origin at the origin of
  /// the glyph.
  let transform: CGAffineTransform
  /// The distance along the path of the origin of the glyph.
  let start: CGFloat
  /// How far across the path the baseline is.
  let y: CGFloat
  let textScale: CGFloat

  /// A point in the coordinates of the line, with the origin at the origin of the glyph, bent to the user space.
  func point(_ point: CGPoint) -> CGPoint {
    let point = point.applying(transform)
    let distance = start + point.x / textScale
    let across = y - point.y / textScale
    let onPath = min(max(distance, 0), measure.length)
    guard let (pathPoint, angle) = measure.point(atDistance: onPath) else { return point }
    let radians = angle * .pi / 180
    let (cosine, sine) = (cos(radians), sin(radians))
    let along = distance - onPath
    return CGPoint(
      x: pathPoint.x + cosine * along - sine * across, y: pathPoint.y + sine * along + cosine * across)
  }

  /// A path in the coordinates of the line, with the origin at the origin of the glyph, bent to the user space.
  func bend(_ path: CGPath) -> CGPath {
    let bent = CGMutablePath()
    path.applyWithBlock { element in
      let element = element.pointee
      switch element.type {
      case .moveToPoint:
        bent.move(to: point(element.points[0]))
      case .addLineToPoint:
        bent.addLine(to: point(element.points[0]))
      case .addQuadCurveToPoint:
        bent.addQuadCurve(to: point(element.points[1]), control: point(element.points[0]))
      case .addCurveToPoint:
        bent.addCurve(
          to: point(element.points[2]), control1: point(element.points[0]), control2: point(element.points[1]))
      case .closeSubpath:
        bent.closeSubpath()
      @unknown default:
        break
      }
    }
    return bent
  }
}

/// The length that `textLength` of an element sets for its characters, and how `lengthAdjust` reaches it.
struct TextLengthAdjustment {
  /// The characters of the element and its descendants.
  let characters: Range<Int>
  /// The length along the line, in the user space.
  let length: CGFloat
  /// Whether the glyphs are stretched or squeezed with the spaces between them, as `spacingAndGlyphs` does, instead
  /// of only the spaces.
  let stretchesGlyphs: Bool

  /// The `textLength` and `lengthAdjust` of an element, or `nil` if it has no valid `textLength`, which can't be
  /// negative.
  static func length(attributes: [String: String]) -> (length: SVGLength, stretchesGlyphs: Bool)? {
    guard let length = SVGLength(attribute: attributes["textLength"], isNonNegative: true) else { return nil }
    guard length.nonNegative == length else { return nil }
    let stretches = attributes["lengthAdjust"]?.trimmingCharacters(in: .whitespaces) == "spacingAndGlyphs"
    return (length, stretches)
  }
}

/// A path that text is laid out along: the path of a `<textPath>`, the distance along it that the text starts at,
/// and whether the glyphs are bent along it.
struct TextPathLayout {
  let measure: PathMeasure
  let startOffset: CGFloat
  var stretches = false
}

/// Text laid out as the text layout algorithm of SVG 2 lays it out: its characters are shaped and ordered as one
/// line, and then each glyph is placed with the positions that the elements give its character.
///
/// The positions apply in the order of the characters: `x` and `y` move a character and the characters after it to an
/// absolute position, and `dx` and `dy` move them by a distance. A text chunk starts at each character with an
/// absolute position, and is anchored by the `text-anchor` of the element of its first character at the position of
/// that character, with the bounds of its glyphs. The space that spacing adds after the last character of a chunk
/// doesn't count.
///
/// The characters of a `<textPath>` are a chunk of their own, laid out along its path: each glyph is placed at the
/// point of the path where its middle is, turned in the direction of the path, and `dy` and the baselines move it
/// across the path. A glyph whose middle isn't on the path isn't drawn. The characters after the `<textPath>` start a
/// chunk at the end of the path.
struct TextLayout {
  /// The glyphs, in the order of the line.
  let glyphs: [PlacedGlyph]
  /// The metrics of the fonts of each element: the largest ascent, the largest descent with the leading, which the
  /// bounds of its glyphs have, and the largest descent without it, which a caret goes down to, in the coordinates
  /// of the line.
  private let metrics: [Int: (ascent: CGFloat, descent: CGFloat, textDescent: CGFloat)]
  /// The bounds of text without glyphs, at the current text position.
  private let emptyFrame: CGRect
  /// The characters whose glyphs aren't placed, because their middles aren't on their paths. The other characters
  /// without glyphs are in the glyphs of the characters before them, such as in a ligature.
  private let unplacedCharacters: Set<Int>
  /// How far across the line the glyphs of each element are drawn from the current text position, in the user space.
  private let baselineOffsets: [CGFloat]

  /// - Parameters:
  ///   - characters: The characters, with their white space processed and their positions.
  ///   - line: The characters shaped as one line, without the characters that aren't drawn.
  ///   - anchors: The `text-anchor` of each element of the text.
  ///   - directions: The `direction` of each element of the text, which the start and the end of its `text-anchor` are
  ///     in.
  ///   - baselineOffsets: How far down the glyphs of each element of the text are drawn from the current text
  ///     position, in the user space, for its baselines and its `baseline-shift`. In vertical text, the line is
  ///     turned clockwise, and they're how far left.
  ///   - paths: The paths that the characters in `<textPath>` elements are laid out along.
  ///   - isVertical: Whether the text is in a vertical writing mode, where the line goes down: the `y` and `dy` of a
  ///     character are along the line, and its `x` and `dx` across it.
  ///   - goesUp: Whether the vertical line goes up, and is turned counterclockwise.
  ///   - uprights: Whether each character stands upright in vertical text, instead of being turned with the line, or
  ///     an empty array if the line is set as a horizontal one and then turned.
  ///   - centralBaselines: How far up the central baseline of the font of each element is, in the user space, which
  ///     the glyphs that stand upright are centered on.
  ///   - lengthAdjustments: The lengths that `textLength` sets, with the descendants before their ancestors.
  init(
    characters: [TextCharacter], line: TextLine, anchors: [TextAnchor], directions: [TextDirection]? = nil,
    baselineOffsets: [CGFloat], textScale: CGFloat, paths: [TextPathLayout] = [], isVertical: Bool = false,
    goesUp: Bool = false, uprights: [Bool] = [], centralBaselines: [CGFloat] = [],
    lengthAdjustments: [TextLengthAdjustment] = []
  ) {
    // Which way the line goes along its axis, and how far it's turned.
    let sign: CGFloat = goesUp ? -1 : 1
    let lineAngle = sign * .pi / 2
    struct LineGlyph {
      let font: CTFont
      let glyph: CGGlyph
      let position: CGPoint
      var advance: CGFloat
      let character: Int
      let isRightToLeft: Bool
      /// Where the glyph starts along the line, and its advance along it, in the coordinates of the line.
      var inlineStart: CGFloat
      var inlineAdvance: CGFloat
      var isUpright = false
      var synthesis: GlyphSynthesis?
      var placement: CGFloat = 0
    }
    var lineGlyphs = [LineGlyph]()
    var metrics = [Int: (ascent: CGFloat, descent: CGFloat, textDescent: CGFloat)]()
    // How far each combining mark that an element splits off is moved, and how far the glyphs after the marks move,
    // in the coordinates of the line.
    var markShifts = [Int: CGFloat]()
    var added: CGFloat = 0
    for run in Self.glyphRuns(of: line.line) {
      // What is synthesized in the font of the run for each of its elements.
      var syntheses = [Int: GlyphSynthesis?]()
      for index in run.glyphs.indices {
        let character = line.characters[run.stringIndices[index]]
        var advance = run.advances[index].width
        var start = run.positions[index].x + added
        // A combining mark that an element splits from the character before it has no base. It's placed at the end of
        // the glyph before it, moved so that its outline, which goes back over a base, starts there, and the glyphs
        // after it are moved as far, as Safari draws it. Core Text moves a mark in a run of its own so by itself.
        if !run.isRightToLeft, Self.isSplitMark(character, in: characters), let last = lineGlyphs.last,
          !last.isRightToLeft
        {
          var glyph = run.glyphs[index]
          let bounds = CTFontGetBoundingRectsForGlyphs(run.font, .horizontal, &glyph, nil, 1)
          let end = last.inlineStart + last.inlineAdvance
          let moved = start - end
          let shift = max(moved, bounds.isNull ? 0 : -bounds.minX, 0)
          markShifts[lineGlyphs.count] = shift
          start = end
          advance += shift
          added += shift - moved
        }
        lineGlyphs.append(
          LineGlyph(
            font: run.font, glyph: run.glyphs[index], position: run.positions[index], advance: advance,
            character: character, isRightToLeft: run.isRightToLeft, inlineStart: start, inlineAdvance: advance))
        let owner = characters[character].owner
        if line.syntheses.indices.contains(owner), let synthesis = line.syntheses[owner] {
          let glyphs = syntheses[owner] ?? synthesis.glyphs(of: run.font)
          syntheses[owner] = .some(glyphs)
          lineGlyphs[lineGlyphs.count - 1].synthesis = glyphs
        }
        // The bounds of a line go down by the leading below the descent, and a caret goes down to the descent.
        let current = metrics[owner] ?? (0, 0, 0)
        let scale = line.smallCapitals.contains(character) ? 1 / FontVariants.smallCapitalScale : 1
        metrics[owner] = (
          max(current.ascent, run.ascent * scale), max(current.descent, (run.descent + run.leading) * scale),
          max(current.textDescent, run.descent * scale)
        )
      }
    }
    if line.movesGlyphs, uprights.isEmpty {
      // Core Text gives the positions of the outlines, and advances between them. Each glyph starts where its outline
      // would be without the feature moving it, and advances to the start of the next one.
      struct Shape: Hashable {
        let character: Character
        let font: CTFont
      }
      var found = [Shape: CGFloat]()
      let placements = lineGlyphs.map { glyph -> CGFloat in
        guard !glyph.isRightToLeft else { return 0 }
        let shape = Shape(character: characters[glyph.character].character, font: glyph.font)
        if let placement = found[shape] { return placement }
        let placement = Self.placement(of: shape.character, in: shape.font)
        found[shape] = placement
        return placement
      }
      for index in lineGlyphs.indices where !lineGlyphs[index].isRightToLeft {
        let next = index + 1
        let hasNext = next < lineGlyphs.count && !lineGlyphs[next].isRightToLeft
        guard placements[index] != 0 || hasNext && placements[next] != 0 else { continue }
        let end = lineGlyphs[index].inlineStart + lineGlyphs[index].inlineAdvance
        lineGlyphs[index].inlineStart -= placements[index]
        let start = lineGlyphs[index].inlineStart
        let advance = (hasNext ? lineGlyphs[next].inlineStart - placements[next] : end) - start
        lineGlyphs[index].advance = advance
        lineGlyphs[index].inlineAdvance = advance
        lineGlyphs[index].placement = placements[index]
      }
    }
    if !uprights.isEmpty {
      // Down a vertical line, a glyph that stands upright advances by its vertical advance with the spacing after
      // its character, and the glyphs turned with the line keep their places in the line from where they start.
      var pen: CGFloat = 0
      var lineShift: CGFloat?
      for index in lineGlyphs.indices {
        let glyph = lineGlyphs[index]
        if uprights.indices.contains(glyph.character) && uprights[glyph.character] {
          var verticalGlyph = glyph.glyph
          var advance = CGSize.zero
          CTFontGetAdvancesForGlyphs(glyph.font, .vertical, &verticalGlyph, &advance, 1)
          let isLastOfCharacter = index + 1 == lineGlyphs.count || lineGlyphs[index + 1].character != glyph.character
          lineGlyphs[index].isUpright = true
          lineGlyphs[index].inlineStart = pen
          if line.movesGlyphs, let form = Self.verticalForm(of: characters[glyph.character].character, in: glyph.font) {
            lineGlyphs[index].placement = form.placement
            advance.width = form.advance
          }
          lineGlyphs[index].inlineAdvance = advance.width + (isLastOfCharacter ? line.spacings[glyph.character] : 0)
          lineShift = nil
        } else {
          let shift = lineShift ?? pen - glyph.position.x
          lineShift = shift
          lineGlyphs[index].inlineStart = glyph.position.x + shift
        }
        pen = lineGlyphs[index].inlineStart + lineGlyphs[index].inlineAdvance
      }
    }
    self.metrics = metrics
    self.baselineOffsets = baselineOffsets
    emptyFrame = CGRect(x: 0, y: baselineOffsets.first ?? 0, width: 0, height: 0)
    // The position of each character in the line, in the user space, which is the start of its glyphs: their left
    // end, or their right end in a right-to-left run, as SVG 2 has the advances of right-to-left characters go left.
    // A character without a glyph of its own, such as one in a ligature, is where the character before it is.
    var linePositions = [CGFloat?](repeating: nil, count: characters.count)
    for glyph in lineGlyphs {
      if glyph.isRightToLeft {
        let x = (glyph.inlineStart + glyph.inlineAdvance) / textScale
        linePositions[glyph.character] = max(linePositions[glyph.character] ?? x, x)
      } else {
        let x = glyph.inlineStart / textScale
        linePositions[glyph.character] = min(linePositions[glyph.character] ?? x, x)
      }
    }
    var previous: CGFloat = 0
    let positions = linePositions.map { position in
      defer { previous = position ?? previous }
      return position ?? previous
    }
    // The marks that elements split off are moved after their characters are placed.
    for (index, shift) in markShifts { lineGlyphs[index].inlineStart += shift }
    struct Chunk {
      let start: Int
      let anchor: TextAnchor
      let direction: TextDirection
      let path: Int?
    }
    var chunks = [Chunk]()
    // How far each character is moved along the line, the position of the line across it or across its path, the
    // position of its baseline below that, and its chunk.
    var offsets = [CGFloat](repeating: 0, count: characters.count)
    var crosses = [CGFloat](repeating: 0, count: characters.count)
    var ys = [CGFloat](repeating: 0, count: characters.count)
    var chunkOfCharacter = [Int](repeating: 0, count: characters.count)
    // Text starts at 0 unless its first character has a position. The position of that character in the line isn't 0
    // where it goes from right to left.
    var offset = -(positions.first ?? 0)
    var y: CGFloat = 0
    // How far `dy`, or `dx` in vertical text, has moved the characters of a `<textPath>` across its path.
    var pathY: CGFloat = 0
    for (index, character) in characters.enumerated() {
      let previousPath = index > 0 ? characters[index - 1].path : nil
      let entersPath = character.path != nil && character.path != previousPath
      let leavesPath = previousPath != nil && character.path == nil
      // The positions along the line and across it.
      let (inline, cross) = isVertical ? (character.y.map { sign * $0 }, character.x) : (character.x, character.y)
      let (inlineDelta, crossDelta) = isVertical ? (character.dy.map { sign * $0 }, character.dx) : (character.dx, character.dy)
      if entersPath {
        // The characters on a path start at its start, and the position across the line of a character on a path
        // doesn't apply.
        offset = -positions[index]
        pathY = 0
      } else if leavesPath, let previousPath, let pathEnd = paths[previousPath].measure.end {
        offset = (isVertical ? sign * pathEnd.y : pathEnd.x) - positions[index]
        y = isVertical ? pathEnd.x : pathEnd.y
      }
      if let inline { offset = inline - positions[index] }
      offset += inlineDelta ?? 0
      if character.path == nil {
        y = cross ?? y
        y += crossDelta ?? 0
      } else {
        pathY += crossDelta ?? 0
      }
      if chunks.isEmpty || character.startsChunk || entersPath || leavesPath {
        // The characters after a path start at its end, whatever their `text-anchor` is.
        let anchor = leavesPath && !character.startsChunk ? .start : anchors[character.owner]
        chunks.append(
          Chunk(start: index, anchor: anchor, direction: directions?[character.owner] ?? .ltr, path: character.path))
      }
      offsets[index] = offset
      crosses[index] = character.path == nil ? y : pathY
      ys[index] = (character.path == nil ? y : pathY) + baselineOffsets[character.owner]
      chunkOfCharacter[index] = chunks.count - 1
    }
    // `textLength` stretches or squeezes the glyphs of a character along the line by its scale, and adds space after
    // it, which its glyphs advance by, so that the lines of `text-decoration` go across the space.
    var scales = [CGFloat](repeating: 1, count: characters.count)
    var addedSpaces = [CGFloat](repeating: 0, count: characters.count)
    if !lengthAdjustments.isEmpty {
      Self.adjustLengths(
        lengthAdjustments, characters: characters,
        glyphs: lineGlyphs.map {
          LengthGlyph(
            character: $0.character, start: $0.inlineStart / textScale, advance: $0.inlineAdvance / textScale,
            isRightToLeft: $0.isRightToLeft)
        }, spacings: line.spacings.map { $0 / textScale }, isVertical: isVertical, offsets: &offsets,
        scales: &scales, addedSpaces: &addedSpaces)
    }
    // Each chunk is moved so that its anchor is at the position of its first character.
    var bounds = [(start: CGFloat, end: CGFloat)](repeating: (.infinity, -.infinity), count: chunks.count)
    for glyph in lineGlyphs {
      let chunk = chunkOfCharacter[glyph.character]
      let scale = scales[glyph.character]
      let start = scale * glyph.inlineStart / textScale + offsets[glyph.character]
      let isLast =
        chunk + 1 < chunks.count
        ? glyph.character + 1 == chunks[chunk + 1].start : glyph.character + 1 == characters.count
      let end = start + scale * (glyph.inlineAdvance - (isLast ? line.spacings[glyph.character] : 0)) / textScale
      bounds[chunk] = (min(bounds[chunk].start, start), max(bounds[chunk].end, end))
    }
    let shifts = chunks.indices.map { number -> CGFloat in
      let (start, end) = bounds[number]
      guard start <= end else { return 0 }
      let first = chunks[number].start
      let position = scales[first] * positions[first] + offsets[first]
      return switch (chunks[number].anchor, chunks[number].direction) {
      case (.start, .ltr), (.end, .rtl): position - start
      case (.middle, _): position - (start + end) / 2
      case (.end, .ltr), (.start, .rtl): position - end
      }
    }
    // The last glyph of each character, which advances by the space that `textLength` adds after the character.
    var lastGlyphs = Set<Int>()
    for (index, glyph) in lineGlyphs.enumerated()
    where index + 1 == lineGlyphs.count || lineGlyphs[index + 1].character != glyph.character {
      lastGlyphs.insert(index)
    }
    func pathTurn(of character: TextCharacter) -> ClosedRange<CGFloat> {
      Self.turn(anchor: anchors[character.owner], direction: directions?[character.owner] ?? .ltr)
    }
    var unplacedCharacters = Set<Int>()
    glyphs = lineGlyphs.enumerated().compactMap { index, glyph in
      let character = characters[glyph.character]
      let chunk = chunkOfCharacter[glyph.character]
      let rotation = Self.rotation(of: character.rotate)
      let stretch = scales[glyph.character]
      // The glyphs of a rotated character, such as a base and its combining marks, turn together about the position
      // of the character, as resvg and WebKit turn them, from how far along the line the glyph is from it.
      let pivot: CGFloat? =
        character.rotate != nil && chunks[chunk].path == nil && !glyph.isUpright
        ? glyph.inlineStart - positions[glyph.character] * textScale : nil
      let x = stretch * (glyph.inlineStart - (pivot ?? 0)) / textScale + offsets[glyph.character] + shifts[chunk]
      let addedSpace = lastGlyphs.contains(index) ? addedSpaces[glyph.character] * textScale / stretch : 0
      let stretching = CGAffineTransform(scaleX: stretch, y: 1)
      let local =
        if let pivot {
          CGAffineTransform(translationX: pivot, y: glyph.position.y).concatenating(rotation).concatenating(stretching)
        } else {
          rotation.concatenating(stretching).concatenating(CGAffineTransform(translationX: 0, y: glyph.position.y))
        }
      var placed: PlacedGlyph
      var uprightCenter: CGFloat?
      let scale = CGAffineTransform(scaleX: 1.0 / textScale, y: -1.0 / textScale)
      if isVertical {
        // The line is turned clockwise, and the baselines move the glyphs left, or the other way around if it goes up.
        // A glyph that stands upright has its vertical origin on the central baseline of its element at its start, and
        // Core Text gives it a position and a font for the vertical forms, which aren't the ones of the line.
        let baseline = baselineOffsets[character.owner]
        let line = scale.concatenating(CGAffineTransform(translationX: 0, y: baseline))
          .concatenating(CGAffineTransform(rotationAngle: lineAngle))
        let along = CGAffineTransform(translationX: crosses[glyph.character], y: chunks[chunk].path == nil ? sign * x : 0)
        // `rotate` turns a glyph about the current text position, which is on the line that the baselines move the
        // glyph from, as Chrome and Firefox turn it, instead of about the origin of the glyph.
        let onLine = CGAffineTransform(translationX: 0, y: baseline * textScale)
        let turn = onLine.inverted().concatenating(rotation).concatenating(onLine)
        let turned =
          if glyph.isUpright {
            turn.concatenating(stretching)
          } else if let pivot {
            CGAffineTransform(translationX: pivot, y: glyph.position.y).concatenating(turn).concatenating(stretching)
          } else {
            turn.concatenating(stretching).concatenating(CGAffineTransform(translationX: 0, y: glyph.position.y))
          }
        let frame = turned.concatenating(line).concatenating(along)
        var outline: CGAffineTransform?
        if glyph.isUpright {
          var verticalGlyph = glyph.glyph
          var translation = CGSize.zero
          CTFontGetVerticalTranslationsForGlyphs(glyph.font, &verticalGlyph, &translation, 1)
          uprightCenter = -translation.width
          let central = centralBaselines.indices.contains(character.owner) ? centralBaselines[character.owner] : 0
          let origin = CGPoint(x: central - baseline, y: 0).applying(along)
          // The outline is stretched down the line from its vertical origin, and turned about its vertical origin,
          // which is the current text position.
          outline = CGAffineTransform(translationX: translation.width, y: translation.height + glyph.placement)
            .concatenating(rotation)
            .concatenating(scale).concatenating(CGAffineTransform(scaleX: 1, y: stretch)).concatenating(
              CGAffineTransform(translationX: origin.x, y: origin.y))
        }
        if let pathIndex = chunks[chunk].path {
          // On a path, the line goes along the path, which turns it back.
          let path = paths[pathIndex]
          let toPath = CGAffineTransform(rotationAngle: -lineAngle)
          let middle = path.startOffset + x + stretch * glyph.inlineAdvance / textScale / 2
          guard
            let onPath = Self.place(
              at: middle, on: path, within: pathTurn(of: character), advance: glyph.inlineAdvance, stretch: stretch,
              frame: frame.concatenating(toPath), outline: outline?.concatenating(toPath), textScale: textScale)
          else {
            unplacedCharacters.insert(glyph.character)
            return nil
          }
          placed = onPath
        } else {
          placed = PlacedGlyph(
            transform: frame, advance: glyph.inlineAdvance + addedSpace, outline: outline,
            isStraight: character.rotate == nil)
        }
      } else if let pathIndex = chunks[chunk].path {
        let path = paths[pathIndex]
        let middle = path.startOffset + x + stretch * glyph.advance / textScale / 2
        guard
          let onPath = Self.place(
            at: middle, on: path, within: pathTurn(of: character), advance: glyph.advance, stretch: stretch,
            transform: local, y: ys[glyph.character], textScale: textScale)
        else {
          unplacedCharacters.insert(glyph.character)
          return nil
        }
        placed = onPath
      } else {
        placed = PlacedGlyph(
          transform: local.concatenating(CGAffineTransform(scaleX: 1.0 / textScale, y: -1.0 / textScale))
            .concatenating(CGAffineTransform(translationX: x, y: ys[glyph.character])),
          advance: glyph.advance + addedSpace, isStraight: character.rotate == nil)
      }
      placed.owner = character.owner
      placed.character = glyph.character
      placed.isRightToLeft = glyph.isRightToLeft
      placed.font = glyph.font
      placed.glyph = glyph.glyph
      placed.synthesis = glyph.synthesis
      placed.uprightCenter = uprightCenter
      placed.placement = glyph.isUpright ? 0 : glyph.placement
      return placed
    }
    self.unplacedCharacters = unplacedCharacters
  }

  /// A glyph of the line for `textLength`: its character, and where it starts along the line and its advance, in the
  /// user space.
  private struct LengthGlyph {
    let character: Int
    let start: CGFloat
    let advance: CGFloat
    let isRightToLeft: Bool
  }

  /// Applies `textLength` as the text layout algorithm of SVG 2 does, to the elements with the descendants first.
  ///
  /// The characters of an element span the length from the start of the first one to the end of the last one, without
  /// the spacing after it. `spacing` divides the difference from `textLength` among the spaces between the characters,
  /// where the characters of a descendant that `textLength` adjusted already count as one, and `spacingAndGlyphs`
  /// stretches the characters and their glyphs from the start. The characters after the element move by the
  /// difference, with the space after the last character for `spacing`, up to the next one with an absolute position
  /// along the line, as resvg moves them, which SVG 2 leaves to the user agent. A character with an absolute position
  /// along the line stays there, as SVG 2 applies the absolute positions after `textLength`. In right-to-left text,
  /// the characters move to the left.
  ///
  /// - Parameters:
  ///   - spacings: The space that spacing adds after each character, in the user space.
  ///   - offsets: How far each character is moved along the line.
  ///   - scales: How much each character is stretched along the line, from the start of the line.
  ///   - addedSpaces: The space that `spacing` adds after each character.
  private static func adjustLengths(
    _ adjustments: [TextLengthAdjustment], characters: [TextCharacter], glyphs: [LengthGlyph], spacings: [CGFloat],
    isVertical: Bool, offsets: inout [CGFloat], scales: inout [CGFloat], addedSpaces: inout [CGFloat]
  ) {
    var isRightToLeft = [Bool](repeating: false, count: characters.count)
    var hasGlyph = [Bool](repeating: false, count: characters.count)
    for glyph in glyphs {
      isRightToLeft[glyph.character] = glyph.isRightToLeft
      hasGlyph[glyph.character] = true
    }
    // The elements adjusted so far, which their ancestors count as one character each.
    var adjusted = [Range<Int>]()
    for adjustment in adjustments {
      let range = adjustment.characters
      var start = CGFloat.infinity
      var end = -CGFloat.infinity
      for glyph in glyphs where range.contains(glyph.character) {
        let character = glyph.character
        let glyphStart = scales[character] * glyph.start + offsets[character]
        let spacing = character == range.upperBound - 1 ? spacings[character] : 0
        start = min(start, glyphStart)
        end = max(end, glyphStart + scales[character] * (glyph.advance - spacing))
      }
      guard start <= end else { continue }
      let difference = adjustment.length - (end - start)
      // Where each character starts before the adjustment, so that a character with an absolute position along the
      // line stays there, as SVG 2 applies the absolute positions after `textLength`.
      func characterStarts() -> [Int: CGFloat] {
        var starts = [Int: CGFloat]()
        for glyph in glyphs where range.contains(glyph.character) {
          let start = scales[glyph.character] * glyph.start + offsets[glyph.character]
          starts[glyph.character] = min(starts[glyph.character] ?? start, start)
        }
        return starts
      }
      let startsBefore = characterStarts()
      // How far the characters after the element move.
      var following = difference
      if adjustment.stretchesGlyphs {
        let scale = end > start ? adjustment.length / (end - start) : 1
        // The glyphs are stretched from the start of the first character, which is the right end in right-to-left
        // text.
        let origin = isRightToLeft[range.lowerBound] ? end : start
        for character in range {
          scales[character] *= scale
          offsets[character] = scale * offsets[character] + origin * (1 - scale)
          addedSpaces[character] *= scale
        }
      } else {
        // The characters with glyphs, with the characters of each descendant that was adjusted as one.
        let descendants = adjusted.filter { $0 != range && range.lowerBound <= $0.lowerBound && $0.upperBound <= range.upperBound }
        var units = [[Int]]()
        var unitOfDescendant = [Range<Int>: Int]()
        for character in range where hasGlyph[character] {
          if let descendant = descendants.filter({ $0.contains(character) }).max(by: { $0.count < $1.count }) {
            if let unit = unitOfDescendant[descendant] {
              units[unit].append(character)
              continue
            }
            unitOfDescendant[descendant] = units.count
          }
          units.append([character])
        }
        let space = units.count > 1 ? difference / CGFloat(units.count - 1) : 0
        // The procedure of SVG 2 adds the space after the last character too, before the characters after the element,
        // as resvg does.
        if units.count > 1 { following = space * CGFloat(units.count) }
        var shifts = [Int: CGFloat]()
        for (number, unit) in units.enumerated() {
          for character in unit { shifts[character] = space * CGFloat(number) }
          if number + 1 < units.count, let last = unit.last { addedSpaces[last] += space }
        }
        // A character without a glyph of its own moves with the character before it.
        var shift: CGFloat = 0
        for character in range {
          shift = shifts[character] ?? shift
          offsets[character] += isRightToLeft[character] ? -shift : shift
        }
      }
      // A character with an absolute position along the line goes back to it, with the characters after it.
      let startsAfter = characterStarts()
      var back: CGFloat = 0
      for character in range {
        let position = isVertical ? characters[character].y : characters[character].x
        if character > range.lowerBound, position != nil, let before = startsBefore[character],
          let after = startsAfter[character]
        {
          back = after - before
        }
        offsets[character] -= back
      }
      // The characters after the element move by the difference, up to the next absolute position along the line.
      for character in range.upperBound..<characters.count {
        let next = characters[character]
        if (isVertical ? next.y : next.x) != nil || next.path != characters[range.upperBound - 1].path { break }
        // The last absolute position in the element took back what moved the characters before it.
        offsets[character] += (isRightToLeft[character] ? -following : following) - back
      }
      adjusted.append(range)
    }
  }

  /// A glyph placed with its middle at a distance along a path, or `nil` if the middle isn't on the path.
  ///
  /// - Parameters:
  ///   - turn: The part of a closed path that the glyphs are on, as ``turn(anchor:direction:)`` finds it.
  ///   - advance: The advance of the glyph, in the coordinates of the line.
  ///   - stretch: How much the transform stretches the glyph along the line.
  ///   - transform: The transform of the glyph in the coordinates of the line, with the origin at its origin.
  ///   - y: How far across the path the baseline is.
  private static func place(
    at middle: CGFloat, on path: TextPathLayout, within turn: ClosedRange<CGFloat>, advance: CGFloat, stretch: CGFloat,
    transform: CGAffineTransform, y: CGFloat, textScale: CGFloat
  ) -> PlacedGlyph? {
    let measure = path.measure
    guard let distance = distance(of: middle, on: path, within: turn),
      let (point, angle) = measure.point(onPathAt: distance)
    else { return nil }
    let halfAdvance = stretch * advance / textScale / 2
    return PlacedGlyph(
      transform: transform.concatenating(CGAffineTransform(scaleX: 1.0 / textScale, y: -1.0 / textScale))
        .concatenating(CGAffineTransform(translationX: -halfAdvance, y: y))
        .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
        .concatenating(CGAffineTransform(translationX: point.x, y: point.y)),
      advance: advance,
      warp: path.stretches
        ? GlyphWarp(
          measure: measure, transform: transform, start: distance - halfAdvance, y: y, textScale: textScale) : nil)
  }

  /// The geometry of each character of the text, as the SVG DOM finds it for the typographic character of the
  /// character, or `nil` for a character that isn't rendered, such as one whose glyph's middle isn't on its path.
  ///
  /// A character in a typographic character with others, such as the characters of a ligature, has the geometry of
  /// the typographic character.
  ///
  /// - Parameter count: The number of characters of the text.
  func characterGeometry(count: Int) -> [CharacterGeometry?] {
    var glyphsOfCharacters = [[PlacedGlyph]](repeating: [], count: count)
    for glyph in glyphs where glyphsOfCharacters.indices.contains(glyph.character) {
      glyphsOfCharacters[glyph.character].append(glyph)
    }
    var result = [CharacterGeometry?](repeating: nil, count: count)
    for index in 0..<count {
      let placed = glyphsOfCharacters[index]
      guard let first = placed.first, let last = placed.last else {
        // A character without glyphs of its own is in the typographic character before it, unless its glyphs
        // aren't placed.
        if !unplacedCharacters.contains(index), index > 0 {
          result[index] = result[index - 1]
        }
        continue
      }
      let (ascent, descent, textDescent) = metrics[first.owner] ?? (0, 0, 0)
      func point(_ glyph: PlacedGlyph, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let point = CGPoint(x: x, y: y)
        return glyph.warp?.point(point) ?? point.applying(glyph.transform)
      }
      // The direction of the line at the glyph, and of the outline of a glyph that stands upright.
      func direction(of transform: CGAffineTransform) -> CGPoint {
        if let warp = first.warp {
          let from = warp.point(.zero)
          let to = warp.point(CGPoint(x: max(first.advance, 1), y: 0))
          return CGPoint(x: to.x - from.x, y: to.y - from.y)
        }
        return CGPoint(x: transform.a, y: transform.b)
      }
      let line = direction(of: first.transform)
      let length = (line.x * line.x + line.y * line.y).squareRoot()
      // The baselines move the glyphs across the line from the current text position, which the characters are
      // aligned at.
      let offset = baselineOffsets.indices.contains(first.owner) ? baselineOffsets[first.owner] : 0
      let shift =
        length > 0 ? CGPoint(x: -line.y / length * offset, y: line.x / length * offset) : .zero
      func aligned(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - shift.x, y: point.y - shift.y)
      }
      // The glyphs are in the order of the line, so the first one is at the left of a right-to-left run.
      let (leading, trailing) = first.isRightToLeft ? (last, first) : (first, last)
      let start = aligned(point(leading, leading.isRightToLeft ? leading.advance : 0, 0))
      let end = aligned(point(trailing, trailing.isRightToLeft ? 0 : trailing.advance, 0))
      let corners = [
        point(first, 0, -descent), point(last, last.advance, -descent), point(last, last.advance, ascent),
        point(first, 0, ascent),
      ]
      let textCorners = [
        point(first, 0, -textDescent), point(last, last.advance, -textDescent), corners[2], corners[3],
      ]
      let axis = direction(of: first.outline ?? first.transform)
      // The caret goes from the descent to the ascent of the font, across the line from the start of the character.
      let origin = aligned(point(first, 0, 0))
      let top = point(first, 0, ascent)
      let bottom = point(first, 0, -textDescent)
      result[index] = CharacterGeometry(
        start: start, end: end, corners: corners, angle: atan2(axis.y, axis.x), textCorners: textCorners,
        ascent: CGPoint(x: top.x - origin.x, y: top.y - origin.y),
        descent: CGPoint(x: bottom.x - origin.x, y: bottom.y - origin.y))
    }
    return result
  }

  /// The cells of the glyphs of the owners, or of every glyph: the advance of each glyph by the ascent and the
  /// descent of its font, where each glyph is placed, as SVG 2 hit-tests text.
  func cells(of owners: Set<Int>? = nil) -> CGMutablePath {
    let boxes = CGMutablePath()
    for glyph in glyphs where owners?.contains(glyph.owner) ?? true {
      let (ascent, descent, _) = metrics[glyph.owner] ?? (0, 0, 0)
      glyph.add(CGRect(x: 0, y: -descent, width: glyph.advance, height: ascent + descent), to: boxes)
    }
    return boxes
  }

  /// The bounds of the glyphs of the elements as high as the fonts of the elements, which are larger than the bounds
  /// of their outlines.
  func frame(of owners: Set<Int>? = nil) -> CGRect {
    let boxes = cells(of: owners)
    if boxes.isEmpty { return glyphs.isEmpty && (owners?.contains(0) ?? true) ? emptyFrame : .null }
    return boxes.boundingBoxOfPath
  }

  /// A glyph placed with its middle at a distance along a path, or `nil` if the middle isn't on the path, from its
  /// transform to the coordinates whose origin is its start on the path, and whose x-axis is in the direction of the
  /// path. Its glyph isn't bent.
  ///
  /// - Parameters:
  ///   - turn: The part of a closed path that the glyphs are on, as ``turn(anchor:direction:)`` finds it.
  ///   - stretch: How much the frame stretches the glyph along the line.
  ///   - outline: The transform of the outline of a glyph that stands upright, or `nil` if it's in the line.
  private static func place(
    at middle: CGFloat, on path: TextPathLayout, within turn: ClosedRange<CGFloat>, advance: CGFloat, stretch: CGFloat,
    frame: CGAffineTransform, outline: CGAffineTransform?, textScale: CGFloat
  ) -> PlacedGlyph? {
    guard let distance = distance(of: middle, on: path, within: turn),
      let (point, angle) = path.measure.point(onPathAt: distance)
    else { return nil }
    let along = CGAffineTransform(translationX: -stretch * advance / textScale / 2, y: 0)
      .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
      .concatenating(CGAffineTransform(translationX: point.x, y: point.y))
    return PlacedGlyph(
      transform: frame.concatenating(along), advance: advance, outline: outline?.concatenating(along))
  }

  /// The distance along a path where the middle of a glyph is, or `nil` if the middle isn't on the path.
  ///
  /// For a path that's one closed subpath, the glyphs go around it once, over its start, in the turn around the start
  /// offset.
  private static func distance(
    of middle: CGFloat, on path: TextPathLayout, within turn: ClosedRange<CGFloat>
  ) -> CGFloat? {
    let measure = path.measure
    guard measure.isClosed else { return middle }
    guard measure.length > 0, turn.contains((middle - path.startOffset) / measure.length) else { return nil }
    let distance = middle.truncatingRemainder(dividingBy: measure.length)
    return distance < 0 ? distance + measure.length : distance
  }

  /// The turn around a closed path that text is on, from the start offset in lengths of the path: the one after it for
  /// text that starts there, the one before it for text that ends there, and a half on both sides of it for text whose
  /// middle is there.
  private static func turn(anchor: TextAnchor, direction: TextDirection) -> ClosedRange<CGFloat> {
    switch (anchor, direction) {
    case (.start, .ltr), (.end, .rtl): 0...1
    case (.middle, _): -0.5...0.5
    case (.end, .ltr), (.start, .rtl): -1...0
    }
  }

  /// Whether a character is a combining mark that starts an element after a character of another element, which
  /// splits a grapheme between the elements.
  static func isSplitMark(_ index: Int, in characters: [TextCharacter]) -> Bool {
    index > 0 && characters[index - 1].owner != characters[index].owner
      && characters[index].character.unicodeScalars.first?.properties.isGraphemeExtend == true
  }

  /// A rotation in degrees of glyphs about their origins, in the coordinates of their line.
  private static func rotation(of degrees: Double?) -> CGAffineTransform {
    // The y-axis of the line points up, so a clockwise rotation in the user space is counterclockwise here.
    degrees.map { CGAffineTransform(rotationAngle: -$0 * .pi / 180) } ?? .identity
  }

  /// The outlines of the glyphs of the elements.
  func path(of owners: Set<Int>? = nil) -> CGPath {
    let path = CGMutablePath()
    for glyph in glyphs where owners?.contains(glyph.owner) ?? true {
      guard let letter = glyph.letter else { continue }
      glyph.add(letter, to: path)
    }
    return path
  }

  /// The glyphs of the element that the fonts draw in their colors, such as emoji, which have no outlines.
  func colorGlyphs(of owner: Int) -> [ColorGlyph] {
    glyphs.compactMap { glyph in
      guard glyph.owner == owner, let font = glyph.font,
        CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs),
        CTFontCreatePathForGlyph(font, glyph.glyph, nil) == nil
      else { return nil }
      // A bent glyph is placed on its path unbent, as a bitmap doesn't bend.
      let transform = glyph.outline ?? glyph.transform
      let slant = glyph.synthesis?.transform(uprightCenter: glyph.uprightCenter)
      return ColorGlyph(font: font, glyph: glyph.glyph, transform: slant?.concatenating(transform) ?? transform)
    }
  }

  /// The outline of each glyph that has one, in the user space.
  func glyphPaths() -> [CGPath] {
    glyphs.compactMap { glyph in
      guard let letter = glyph.letter else { return nil }
      let path = CGMutablePath()
      glyph.add(letter, to: path)
      return path
    }
  }

  /// How far a font moves the outline of a character from where the character starts.
  private static func placement(of character: Character, in font: CTFont) -> CGFloat {
    let text = CFAttributedStringCreate(nil, String(character) as CFString, [kCTFontAttributeName: font] as CFDictionary)!
    return glyphRuns(of: FontServer.ask { CTLineCreateWithAttributedString(text) }).first?.positions.first?.x ?? 0
  }

  /// The advance down a vertical line of a character of East Asia that stands upright, and how far up a feature of its
  /// font moves its outline, or `nil` if the character has no vertical forms or more than one glyph.
  private static func verticalForm(
    of character: Character, in font: CTFont
  ) -> (advance: CGFloat, placement: CGFloat)? {
    guard SVGTextElement.isEastAsian(character) else { return nil }
    let attributes = [kCTFontAttributeName: font, kCTVerticalFormsAttributeName: true] as [CFString: Any]
    let text = CFAttributedStringCreate(nil, String(character) as CFString, attributes as CFDictionary)!
    let runs = glyphRuns(of: FontServer.ask { CTLineCreateWithAttributedString(text) })
    guard runs.count == 1, var glyph = runs[0].glyphs.first, runs[0].glyphs.count == 1 else { return nil }
    var translation = CGSize.zero
    CTFontGetVerticalTranslationsForGlyphs(font, &glyph, &translation, 1)
    // Core Text ends the line where the outline would end without being moved.
    let placement = runs[0].positions[0].y - translation.height
    return (runs[0].advances[0].width - placement, placement)
  }

  /// The font of each glyph run of a line, and the UTF-16 offsets of its characters.
  static func fontRanges(of line: CTLine) -> [(font: CTFont, range: Range<Int>)] {
    let glyphRuns = CTLineGetGlyphRuns(line)
    return (0..<CFArrayGetCount(glyphRuns)).map { index in
      let run = unsafeBitCast(CFArrayGetValueAtIndex(glyphRuns, index), to: CTRun.self)
      let font = CFDictionaryGetValue(
        CTRunGetAttributes(run), Unmanaged.passUnretained(kCTFontAttributeName).toOpaque())
      let range = CTRunGetStringRange(run)
      return (unsafeBitCast(font, to: CTFont.self), range.location..<range.location + range.length)
    }
  }

  /// The glyph runs of a line: the font, the glyphs, their positions, their advances and the UTF-16 offsets of their
  /// characters, the ascent, the descent and the leading of the font, in the coordinates of the line, and whether the
  /// run goes from right to left.
  static func glyphRuns(
    of line: CTLine
  ) -> [(
    font: CTFont, glyphs: [CGGlyph], positions: [CGPoint], advances: [CGSize], stringIndices: [Int], ascent: CGFloat,
    descent: CGFloat, leading: CGFloat, isRightToLeft: Bool
  )] {
    let glyphRuns = CTLineGetGlyphRuns(line)
    return (0..<CFArrayGetCount(glyphRuns)).map { i in
      let glyphRun = unsafeBitCast(CFArrayGetValueAtIndex(glyphRuns, i), to: CTRun.self)
      let fontPointer = CFDictionaryGetValue(
        CTRunGetAttributes(glyphRun), Unmanaged.passUnretained(kCTFontAttributeName).toOpaque())
      let runFont = unsafeBitCast(fontPointer, to: CTFont.self)
      let length = CTRunGetGlyphCount(glyphRun) as Int
      var glyphs = [CGGlyph](repeating: .init(), count: length)
      var positions = [CGPoint](repeating: CGPoint(), count: length)
      var advances = [CGSize](repeating: CGSize(), count: length)
      let range = CFRange(location: 0, length: length)
      CTRunGetGlyphs(glyphRun, range, &glyphs)
      CTRunGetPositions(glyphRun, range, &positions)
      CTRunGetAdvances(glyphRun, range, &advances)
      var stringIndices = [CFIndex](repeating: 0, count: length)
      CTRunGetStringIndices(glyphRun, range, &stringIndices)
      var ascent: CGFloat = 0
      var descent: CGFloat = 0
      var leading: CGFloat = 0
      CTRunGetTypographicBounds(glyphRun, CFRange(location: 0, length: 0), &ascent, &descent, &leading)
      let isRightToLeft = CTRunGetStatus(glyphRun).contains(.rightToLeft)
      return (runFont, glyphs, positions, advances, stringIndices, ascent, descent, leading, isRightToLeft)
    }
  }
}
