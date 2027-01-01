import CoreGraphics
import CoreText
import Foundation

enum TextAnchor: String, CaseIterable {
  case start
  case middle
  case end
}

/// The values of `direction`.
enum TextDirection: String, CaseIterable, Sendable {
  case ltr
  case rtl
}

/// The values of `text-orientation`.
enum TextOrientation: String, CaseIterable, Sendable {
  case mixed
  case upright
  case sideways
}

/// The values of `unicode-bidi`.
enum UnicodeBidi: String, CaseIterable, Sendable {
  case normal
  case embed
  case isolate
  case bidiOverride = "bidi-override"
  case isolateOverride = "isolate-override"
  case plaintext
}

final class SVGTextElement: ShapeGeometry {
  static var type: SVGElementName {
    .text
  }

  var type: SVGElementName {
    .text
  }

  let base: SVGBaseElement
  /// The `<tspan>` and `<textPath>` children.
  let children: [any SVGElement]
  /// The characters of the text and its spans, with every `<textPath>` in it.
  private let content: TextContent

  /// The characters of the text and its `<tspan>` and `<textPath>` descendants, with their white space processed.
  var characters: [TextCharacter] { content.characters }

  /// The characters of the text, with their white space processed.
  var text: String { String(characters.map(\.character)) }

  /// Whether the text has characters that fonts can draw in their colors, such as emoji, which are drawn apart from
  /// the outlines of the other glyphs.
  let mayHaveColorGlyphs: Bool

  init(base: SVGBaseElement, contents children: [any SVGElement]) {
    self.base = base
    self.children = children
    content = TextContent(base: base, children: children) { _ in true }
    mayHaveColorGlyphs = content.characters.contains { character in
      character.character.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
    }
  }

  convenience init(base: SVGBaseElement, text _: String, attributes _: [String: String]) {
    self.init(base: base, contents: [])
  }

  /// The elements that the characters belong to: the text itself and its `<tspan>` and `<textPath>` descendants
  /// that aren't `display: none`, in document order.
  private func owners(of content: TextContent) -> [any SVGDrawableElement] {
    content.owners.map { span -> any SVGDrawableElement in
      if let span { span } else { self }
    }
  }

  /// The computed values of the parts of the `::first-letter` pseudo-element of the text, one for each element that has
  /// some of its characters.
  var firstLetterStyles: [ComputedStyle] {
    base.cascaded.firstLetter == nil ? [] : content.owners.compactMap { $0?.isFirstLetter == true ? $0?.style : nil }
  }

  /// The positions that the text gives its characters.
  var positions: CharacterPositions { CharacterPositions(attributes: base.attributes) }

  /// The characters of the text and its spans, and the paths of its `<textPath>` elements. A `<textPath>` without a
  /// path isn't rendered, with its characters.
  private func renderedContent(in context: any GeometryContext) -> (content: TextContent, paths: [PathMeasure]) {
    let paths = content.textPaths.map { context.path(of: $0) }
    if !paths.contains(where: { $0 == nil }) { return (content, paths.compactMap(\.self)) }
    let rendered = Set(zip(content.textPaths, paths).compactMap { $1 == nil ? nil : ObjectIdentifier($0) })
    let content = TextContent(base: base, children: children) { rendered.contains(ObjectIdentifier($0)) }
    return (content, content.textPaths.compactMap { context.path(of: $0) })
  }

  /// The text laid out with the positions of its characters, or `nil` if it isn't drawn.
  private func layout(of content: TextContent, paths: [PathMeasure], context: any GeometryContext) -> TextLayout? {
    var characters = content.characters
    // The closest element of a character gives it its position, and the descendants come after their ancestors.
    for (span, range) in zip(content.owners, content.ranges).reversed() {
      (span?.positions ?? positions).apply(to: &characters[range], context: context)
    }
    TextCharacter.carryLaterShifts(in: &characters)
    let owners = owners(of: content)
    let writingMode = owners[0].style.writingMode
    let isVertical = writingMode.isVertical
    let uprights = writingMode.hasVerticalTypography ? characters.map { Self.isUpright($0, style: owners[$0.owner].style) } : []
    guard
      let line = Self.line(
        of: characters, owners: owners, parents: content.parents, uprights: uprights, context: context)
    else {
      return nil
    }
    let pathLayouts = zip(content.textPaths, paths).map { textPath, measure in
      TextPathLayout(
        measure: measure, startOffset: textPath.startOffset(on: measure, context: context),
        stretches: textPath.stretchesGlyphs)
    }
    // A percentage of `textLength` is of the width of the viewport, or of its height in vertical text.
    let lengthAdjustments = zip(content.owners, content.ranges).reversed().compactMap {
      span, range -> TextLengthAdjustment? in
      guard !range.isEmpty, let (length, stretches) = TextLengthAdjustment.length(attributes: (span?.base ?? base).attributes)
      else { return nil }
      return TextLengthAdjustment(
        characters: range, length: length.value(context: context, mode: isVertical ? .height : .width),
        stretchesGlyphs: stretches)
    }
    return TextLayout(
      characters: characters, line: line, anchors: owners.map(\.style.textAnchor),
      directions: owners.map(\.style.direction),
      baselineOffsets: baselineOffsets(of: content, context: context), textScale: context.textScale,
      paths: pathLayouts, isVertical: isVertical, goesUp: writingMode.goesUp, uprights: uprights,
      centralBaselines: isVertical
        ? owners.map { owner in
          Self.usedFont(of: owner.style, context: context).map { Self.position(of: .central, in: $0.font) / context.textScale } ?? 0
        } : [], lengthAdjustments: lengthAdjustments)
  }

  /// The text laid out, with the characters that it's laid out from, or `nil` if it isn't drawn.
  private func layout(context: any GeometryContext) -> (layout: TextLayout, content: TextContent)? {
    let (content, paths) = renderedContent(in: context)
    return layout(of: content, paths: paths, context: context).map { ($0, content) }
  }

  /// The shapes that the elements of the text draw with their styles, in the order that they're drawn, or `nil` if
  /// the text isn't drawn.
  ///
  /// Each element that has glyphs or draws lines of `text-decoration` has a shape of its glyphs, and its underlines
  /// and overlines, which are drawn under the glyphs of the elements after it. Its lines through the text come after
  /// all the glyphs.
  ///
  /// - Parameter includesCells: Whether to find the cells of the glyphs of each span, which hit testing needs.
  func spans(in context: any GeometryContext, includesCells: Bool = false) -> [TextSpan]? {
    guard let (layout, content) = layout(context: context) else { return nil }
    let owners = owners(of: content)
    let glyphs = Set(layout.glyphs.map(\.owner)).union(layout.glyphs.isEmpty ? [0] : [])
    // The glyphs that `rotate` turns are painted in the user space as the other glyphs, also with a gradient or a
    // pattern, as Chrome and Firefox paint them.
    let lines = decorationLines(of: layout, content: content, context: context)
    // The spans that each owner is in, from the outermost one, and the owner itself if it's a span.
    func spansAround(_ owner: Int) -> [any SVGDrawableElement] {
      var chain = [any SVGDrawableElement]()
      var current: Int? = owner
      while let index = current, index != 0 {
        chain.insert(owners[index], at: 0)
        current = content.parents[index]
      }
      return chain
    }
    var spans = [TextSpan]()
    // The lines that elements outside the text declare are drawn under the ones of the text and its spans, the lines
    // of the outer elements first, without the effects of the spans, which those elements apply around the text.
    let outside = lines.decorators.indices.dropFirst(owners.count)
    for decorator in outside {
      guard let under = lines.under[decorator] else { continue }
      spans.append(TextSpan(element: lines.decorators[decorator], path: under, frame: .null, isAroundText: true))
    }
    for owner in owners.indices where glyphs.contains(owner) || lines.under[owner] != nil {
      var span = TextSpan(
        element: owners[owner], path: glyphs.contains(owner) ? layout.path(of: [owner]) : CGMutablePath(),
        frame: layout.frame(of: [owner]), spans: spansAround(owner))
      span.lines = lines.under[owner]
      if mayHaveColorGlyphs {
        span.colorGlyphs = layout.colorGlyphs(of: owner)
      }
      if includesCells {
        span.cells = layout.cells(of: [owner])
      }
      spans.append(span)
    }
    for decorator in outside {
      guard let through = lines.through[decorator] else { continue }
      spans.append(TextSpan(element: lines.decorators[decorator], path: through, frame: .null, isAroundText: true))
    }
    for owner in owners.indices {
      guard let through = lines.through[owner] else { continue }
      spans.append(TextSpan(element: owners[owner], path: through, frame: .null, spans: spansAround(owner)))
    }
    return spans
  }

  /// The lines of `text-decoration` that each element draws: its underlines and overlines, and its lines through the
  /// text, in the user space.
  ///
  /// A line decorates the characters of the element that declares it and of its descendants, and it's drawn with
  /// the styles and the font of that element, which can be an element around the text, as Chrome draws it. Such an
  /// element follows the owners in the decorators, from the outermost one.
  ///
  /// The glyphs of an element next to each other on a horizontal baseline have one line, and each other glyph, such as
  /// one on a path or a rotated one, has a piece of the line of its own.
  private func decorationLines(
    of layout: TextLayout, content: TextContent, context: any GeometryContext
  ) -> (under: [Int: CGMutablePath], through: [Int: CGMutablePath], decorators: [any SVGDrawableElement]) {
    var under = [Int: CGMutablePath]()
    var through = [Int: CGMutablePath]()
    let owners = owners(of: content)
    let decorators = owners + outsideDecorators(context: context)
    // The sideways modes have the lines where horizontal text has them, as browsers draw them.
    let isVertical = style.writingMode.hasVerticalTypography
    // The glyphs that have one line, with their first glyph and their advance in the coordinates of the line.
    var segments = [(glyph: PlacedGlyph, advance: CGFloat)]()
    for glyph in layout.glyphs {
      if glyph.isStraight, let last = segments.last, last.glyph.isStraight, last.glyph.owner == glyph.owner {
        let a = last.glyph.transform
        let b = glyph.transform
        // The next glyph starts where the line of the last one ends, along the line.
        if a.a == b.a, a.b == b.b, a.c == b.c, a.d == b.d, abs(a.tx + a.a * last.advance - b.tx) < 1e-6,
          abs(a.ty + a.b * last.advance - b.ty) < 1e-6
        {
          segments[segments.count - 1].advance += glyph.advance
          continue
        }
      }
      segments.append((glyph, glyph.advance))
    }
    // How far each line of each decorator has gone, so that the dots, the dashes and the waves of a line go on
    // across its pieces.
    var distances = [Int: CGFloat]()
    for (glyph, advance) in segments {
      for (lineIndex, line) in [TextDecorationLines.underline, .overline, .lineThrough].enumerated()
      where owners[glyph.owner].style.textDecorationsInEffect.contains(line) {
        for decorator in self.decorators(
          of: line, for: glyph.owner, content: content, decorators: decorators, owners: owners.count)
        {
          let decoratorStyle = decorators[decorator].style
          guard let used = Self.usedFont(of: decoratorStyle, context: context) else { continue }
          let font = used.font
          var fontThickness = CTFontGetUnderlineThickness(font)
          // The edge of the line of the font closest to the text, and which way the line grows from it across the line,
          // or the middle of the line through the text, which grows both ways. A thicker line keeps the edge, so that
          // it doesn't cover the glyphs.
          let edge: CGFloat
          let direction: CGFloat
          switch line {
          case .underline where isVertical:
            // In vertical text, the line turned clockwise has its top on the right. The underline goes along the right
            // side of the em box around the central baseline, and the overline along its left side, as Chrome and
            // Firefox draw them, and the line through the text is on the central baseline.
            edge = Self.position(of: .central, in: font) + CTFontGetSize(font) / 2
            direction = 1
          case .overline where isVertical:
            edge = Self.position(of: .central, in: font) - CTFontGetSize(font) / 2
            direction = -1
          case .underline:
            edge = CTFontGetUnderlinePosition(font) + fontThickness / 2
            direction = -1
          case .overline:
            edge = CTFontGetAscent(font) - fontThickness / 2
            direction = 1
          default:
            let strikeout = Self.strikeout(of: font)
            edge = isVertical ? Self.position(of: .central, in: font) : strikeout?.position ?? CTFontGetXHeight(font) / 2
            direction = 0
            fontThickness = strikeout?.thickness ?? fontThickness
          }
          let thickness = Self.thickness(
            decoratorStyle.textDecorationThickness, size: used.size, from: fontThickness, context: context)
          let lineStyle = decoratorStyle.textDecorationStyle
          let band = lineStyle.bandHeight(thickness: thickness)
          let minY =
            switch direction {
            case 0: edge - band / 2
            case 1: edge
            default: edge - band
            }
          let key = decorator * 3 + lineIndex
          let start = distances[key] ?? 0
          distances[key] = start + advance
          let paths = line == .lineThrough ? through : under
          let path = paths[decorator] ?? CGMutablePath()
          lineStyle.addShape(minY: minY, thickness: thickness, advance: advance, start: start, glyph: glyph, to: path)
          if line == .lineThrough {
            through[decorator] = path
          } else {
            under[decorator] = path
          }
        }
      }
    }
    return (under, through, decorators)
  }

  /// How thick a line of `text-decoration` is, in the coordinates of a font, which are scaled by the text scale:
  /// the thickness of the line of the font for `auto` and `from-font`, as browsers draw `auto`, or a length, where a
  /// percentage is of the computed size of the font. A negative thickness draws no line.
  private static func thickness(
    _ thickness: TextDecorationThickness, size: CGFloat, from fontThickness: CGFloat, context: any GeometryContext
  ) -> CGFloat {
    let value: CGFloat
    switch thickness {
    case .auto, .fromFont:
      return fontThickness
    case .length(.percent(let percent)):
      value = percent / 100 * size
    case .length(let length):
      // A percentage in a sum, which an animation makes, is of the size of the font too.
      value = length.value(total: size / context.textScale, context: context) * context.textScale
    }
    return value.isFinite ? max(value, 0) : 0
  }

  /// The position of the line through text above the baseline, and its thickness, from the OS/2 table of a font,
  /// or `nil` if the font has none. Core Text gives the underline of a font, but not this line.
  private static func strikeout(of font: CTFont) -> (position: CGFloat, thickness: CGFloat)? {
    // yStrikeoutPosition and yStrikeoutSize.
    guard let position = os2Value(of: font, at: 28), let thickness = os2Value(of: font, at: 26) else { return nil }
    return (position, thickness)
  }

  /// A value of the OS/2 table of a font, an `FWORD` at a byte offset, in the coordinates of the font, or `nil` if
  /// the font has no such table.
  private static func os2Value(of font: CTFont, at offset: Int) -> CGFloat? {
    guard let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableOS2), []) as Data?, table.count >= offset + 2
    else { return nil }
    let start = table.startIndex + offset
    let value = Int16(bitPattern: UInt16(table[start]) << 8 | UInt16(table[start + 1]))
    return CGFloat(value) * CTFontGetSize(font) / CGFloat(CTFontGetUnitsPerEm(font))
  }

  /// How far down the glyphs of each owner are drawn from the current text position, in the user space: the
  /// position of the baseline that it aligns by, minus the sum of the `baseline-shift` of the tspans from the text
  /// to the owner.
  private func baselineOffsets(of content: TextContent, context: any GeometryContext) -> [CGFloat] {
    let isVertical = style.writingMode.isVertical
    let owners = owners(of: content)
    let parents = content.parents
    let textScale = context.textScale
    var shifts = [CGFloat]()
    var offsets = [CGFloat]()
    for owner in owners.indices {
      let style = owners[owner].style
      guard let used = Self.usedFont(of: style, context: context) else {
        shifts.append(parents[owner].map { shifts[$0] } ?? 0)
        offsets.append(0)
        continue
      }
      let font = used.font
      // The baseline-shift of a tspan adds to the ones of the tspans that it's in.
      var shift = parents[owner].map { shifts[$0] } ?? 0
      if owner != 0 {
        switch style.baselineShift {
        case .baseline:
          break
        case .sub:
          // Half of the height of the font, as browsers do. The subscript offset of the font is much smaller.
          shift -= (CTFontGetAscent(font) + CTFontGetDescent(font)) / 2 / textScale
        case .super:
          shift += (CTFontGetAscent(font) + CTFontGetDescent(font)) / 2 / textScale
        case .length(.percent(let percent)):
          shift += percent / 100 * used.size / textScale
        case .length(let length):
          // A percentage in a sum, which an animation makes, is of the size of the font too.
          shift += length.value(total: used.size / textScale, context: context)
        }
      }
      shifts.append(shift)
      // Vertical text aligns by its central baseline by default, also where its glyphs are turned with the line: CSS
      // Inline 3 has the origin of the glyphs of SVG text on it in every vertical writing mode.
      let dominant: TextBaseline =
        isVertical && [.auto, .useScript].contains(style.dominantBaseline) ? .central : style.dominantBaseline.baseline
      let baseline = style.alignmentBaseline.baseline ?? dominant
      offsets.append(Self.position(of: baseline, in: font) / textScale - shift)
    }
    return offsets
  }

  /// The position of a baseline above the alphabetic baseline, in the coordinates of a font.
  ///
  /// Core Text gives the ascent, the descent and the x-height, and the other baselines are placed from them as
  /// browsers do: the hanging baseline at 0.8 of the ascent, and the mathematical baseline at half of it.
  private static func position(of baseline: TextBaseline, in font: CTFont) -> CGFloat {
    let ascent = CTFontGetAscent(font)
    let descent = CTFontGetDescent(font)
    return switch baseline {
    case .alphabetic: 0
    case .ideographic, .textAfterEdge: -descent
    case .textBeforeEdge: ascent
    case .hanging: ascent * 0.8
    case .mathematical: ascent / 2
    case .central: (ascent - descent) / 2
    case .middle: CTFontGetXHeight(font) / 2
    }
  }

  /// The elements that draw a line of `text-decoration` on the characters of an element, as indices of the
  /// decorators: each element of the text, from the element to the text, and each element around the text that
  /// declares the line, as CSS draws a line for each element that declares it, or else the text itself.
  ///
  /// - Parameter owners: The number of the elements of the text, which come first in the decorators.
  private func decorators(
    of line: TextDecorationLines, for owner: Int, content: TextContent, decorators: [any SVGDrawableElement],
    owners: Int
  ) -> [Int] {
    var found = [Int]()
    for index in decorators.indices.dropFirst(owners) where decorators[index].style.textDecorationLine.contains(line) {
      found.append(index)
    }
    var element: Int? = owner
    var inside = [Int]()
    while let current = element {
      if decorators[current].style.textDecorationLine.contains(line) {
        inside.append(current)
      }
      element = content.parents[current]
    }
    found += inside.reversed()
    return found.isEmpty ? [0] : found
  }

  /// The elements around the text that declare lines of `text-decoration` on its characters, from the outermost one.
  private func outsideDecorators(context: any GeometryContext) -> [any SVGDrawableElement] {
    context.textDecorators.elements
  }

  /// The characters of text as one line, each in the font of its element and spaced by its `letter-spacing` and
  /// `word-spacing`, or `nil` if none of them are drawn. The characters of an element without a font aren't drawn,
  /// and text without characters is an empty line if the text has a font.
  ///
  /// The line is a paragraph in the `direction` of the text, and each element whose `unicode-bidi` isn't `normal`
  /// embeds its characters in its `direction`, or overrides their directions. `isolate` and `plaintext` embed, and
  /// `isolate-override` overrides, as Core Text has no isolates in its attributes. Characters of cursive scripts
  /// aren't spaced by `letter-spacing`, as CSS Text says.
  ///
  /// The characters of East Asia that stand upright in vertical text take their vertical forms, such as those of
  /// punctuation.
  ///
  /// - Parameters:
  ///   - parents: The element that each element is in, or `nil` for the text itself.
  ///   - uprights: Whether each character stands upright in vertical text.
  private static func line(
    of characters: [TextCharacter], owners: [any SVGDrawableElement], parents: [Int?], uprights: [Bool],
    context: any SVGLengthContext
  ) -> TextLine? {
    let usedFonts = owners.map { usedFont(of: $0.style, context: context) }
    let fonts = usedFonts.map(\.?.font)
    let languages = owners.map { $0.style.language?.tag }
    guard let text = CFAttributedStringCreateMutable(kCFAllocatorDefault, 0) else { return nil }
    if characters.isEmpty {
      guard fonts.first.flatMap(\.self) != nil else { return nil }
      return TextLine(line: FontServer.ask { CTLineCreateWithAttributedString(text) }, characters: [], spacings: [])
    }
    // The line is in the fonts, which are scaled by the text scale. A percentage is of the computed size
    // of the font.
    func spacing(_ length: SVGLength, size: CGFloat) -> CGFloat {
      let value: CGFloat =
        if case .percent(let percent) = length {
          percent / 100 * size
        } else {
          // A percentage in a sum, which an animation makes, is of the size of the font too.
          length.value(total: size / context.textScale, context: context) * context.textScale
        }
      return value.isFinite ? value : 0
    }
    let spacings = owners.indices.map { owner -> (letter: CGFloat, word: CGFloat) in
      guard let size = usedFonts[owner]?.size else { return (0, 0) }
      let style = owners[owner].style
      return (spacing(style.letterSpacing, size: size), spacing(style.wordSpacing, size: size))
    }
    // The embeddings of the characters of each element, from the outermost one, as Core Text takes them.
    var embeddings = [[NSNumber]]()
    for owner in owners.indices {
      var levels = parents[owner].map { embeddings[$0] } ?? []
      let style = owners[owner].style
      if style.unicodeBidi != .normal {
        let direction = style.direction == .rtl ? CTWritingDirection.rightToLeft : .leftToRight
        let overrides = style.unicodeBidi == .bidiOverride || style.unicodeBidi == .isolateOverride
        levels.append(NSNumber(value: Int(direction.rawValue) | (overrides ? kCTWritingDirectionOverride : 0)))
      }
      embeddings.append(levels)
    }
    // The features of the fonts, which few elements set.
    let variants = owners.map(\.style.fontVariants)
    let hasVariants = variants.contains { $0 != .initial }
    var characterOfIndex = [Int]()
    var kerns = [CGFloat](repeating: 0, count: characters.count)
    /// Sets the text to the characters, each in the font of its element, or in its shape.
    func setText(shapes: [CharacterShape?]? = nil) {
      CFAttributedStringBeginEditing(text)
      CFAttributedStringReplaceString(text, CFRange(location: 0, length: characterOfIndex.count), "" as CFString)
      characterOfIndex.removeAll(keepingCapacity: true)
      for (index, character) in characters.enumerated() {
        guard let elementFont = fonts[character.owner] else { continue }
        let shape = shapes?[index]
        var font = shape?.font ?? elementFont
        // A combining mark that starts an element, which splits a grapheme between elements, is a glyph of its own, as
        // Firefox and Safari draw it, instead of joining the glyph of the character before it in the other element. A
        // zero width space before the mark, which belongs to the mark, keeps Core Text from composing them in some
        // fonts, and in the others, such as Times, only a font of another size does, which puts the mark in a run of
        // its own.
        let splits = TextLayout.isSplitMark(index, in: characters)
        if splits { font = CTFontCreateCopyWithAttributes(font, CTFontGetSize(font) * 1.00001, nil, nil) }
        let string = (splits ? "\u{200B}" : "") + (shape?.text ?? String(character.character))
        let location = characterOfIndex.count
        let length = string.utf16.count
        CFAttributedStringReplaceString(text, CFRange(location: location, length: 0), string as CFString)
        characterOfIndex += Array(repeating: index, count: length)
        var attributes: [CFString: Any] = [kCTFontAttributeName: font]
        // The vertical forms of a font turn Latin letters, so only the characters that stand upright in mixed text
        // take them.
        if uprights.indices.contains(index) && uprights[index] && Self.isEastAsian(character.character) {
          attributes[kCTVerticalFormsAttributeName] = true
        }
        if !embeddings[character.owner].isEmpty {
          attributes[kCTWritingDirectionAttributeName] = embeddings[character.owner]
        }
        // The language chooses the glyphs of the language in a font, such as the forms of Han characters.
        if let language = languages[character.owner] {
          attributes[kCTLanguageAttributeName] = language
        }
        // A kern of 0 turns the kerning of the font off, so text without spacings has no kern. word-spacing applies to
        // the spaces that separate words.
        let (letter, word) = spacings[character.owner]
        let isCursive = Self.isCursive(character.character)
        let kern =
          (isCursive ? 0 : letter)
          + (character.character == " " || character.character == "\u{A0}" ? word : 0)
        let isKerned = !hasVariants || variants[character.owner].isKerned
        if kern != 0 {
          attributes[isKerned ? kCTKernAttributeName : kCTTrackingAttributeName] = kern
          kerns[index] = kern
        }
        if !isKerned { attributes[kCTKernAttributeName] = 0 }
        // Letters that are spaced aren't joined by ligatures, unless `font-feature-settings` turns them on.
        if letter != 0, !isCursive, !hasVariants || !variants[character.owner].setsLigatures {
          attributes[kCTLigatureAttributeName] = 0
        }
        // Characters added to the string take the attributes of the character before them, which are replaced.
        CFAttributedStringSetAttributes(
          text, CFRange(location: location, length: length), attributes as CFDictionary, true)
        if splits {
          // The space adds no spacing of its own.
          CFAttributedStringRemoveAttribute(text, CFRange(location: location, length: 1), kCTKernAttributeName)
          CFAttributedStringRemoveAttribute(text, CFRange(location: location, length: 1), kCTTrackingAttributeName)
        } else if shape?.isSmallCapital == true, kern != 0, length > 1 {
          // A letter whose capital is more letters, such as SS for ß, is spaced once, after them.
          let start = CFRange(location: location, length: length - 1)
          CFAttributedStringRemoveAttribute(text, start, isKerned ? kCTKernAttributeName : kCTTrackingAttributeName)
        }
      }
      var direction = owners[0].style.direction == .rtl ? CTWritingDirection.rightToLeft : .leftToRight
      let paragraph = withUnsafeBytes(of: &direction) { bytes in
        var setting = CTParagraphStyleSetting(
          spec: .baseWritingDirection, valueSize: MemoryLayout<CTWritingDirection>.size, value: bytes.baseAddress!)
        return CTParagraphStyleCreate(&setting, 1)
      }
      CFAttributedStringSetAttribute(
        text, CFRange(location: 0, length: characterOfIndex.count), kCTParagraphStyleAttributeName, paragraph)
      CFAttributedStringEndEditing(text)
    }
    setText()
    guard !characterOfIndex.isEmpty else { return nil }
    var line = FontServer.ask { CTLineCreateWithAttributedString(text) }
    var smallCapitals = Set<Int>()
    var movesGlyphs = false
    // The fonts that Core Text found, in their own sizes, which few elements ask for.
    var adjusted: [CharacterShape?]?
    if usedFonts.contains(where: { $0?.adjustsFallbacks == true }) {
      adjusted = adjustedShapes(of: characters, in: line, characterOfIndex: characterOfIndex, fonts: usedFonts)
      if let adjusted {
        setText(shapes: adjusted)
        line = FontServer.ask { CTLineCreateWithAttributedString(text) }
      }
    }
    if hasVariants {
      let features = owners.indices.map { owner in
        variants[owner].features(isSpaced: spacings[owner].letter != 0, isVertical: !uprights.isEmpty)
      }
      if var shapes = shapes(
        of: characters, in: line, characterOfIndex: characterOfIndex, variants: variants, features: features,
        languages: languages)
      {
        if let adjusted { shapes = zip(shapes, adjusted).map { $0 ?? $1 } }
        setText(shapes: shapes)
        line = FontServer.ask { CTLineCreateWithAttributedString(text) }
        smallCapitals = Set(shapes.indices.filter { shapes[$0]?.isSmallCapital == true })
        movesGlyphs = features.contains { features in
          FontVariants.placingTags.contains { features[$0] ?? 0 > 0 }
        }
      }
    }
    return TextLine(
      line: line, characters: characterOfIndex, spacings: kerns, syntheses: usedFonts.map { $0?.synthesis },
      smallCapitals: smallCapitals, movesGlyphs: movesGlyphs)
  }

  /// How the characters are drawn in the fonts that Core Text found for them, which `font-size-adjust`, or `size-adjust`
  /// for the font of the element, gives other sizes than the font of the element, or `nil` if there are none.
  ///
  /// Core Text finds a font in the size of the font of the element, so the letters of the fonts of a line would look as
  /// large as each other only where the fonts have the same metrics.
  private static func adjustedShapes(
    of characters: [TextCharacter], in line: CTLine, characterOfIndex: [Int], fonts: [SVGUIFont.UsedFont?]
  ) -> [CharacterShape?]? {
    var shapes: [CharacterShape?]?
    for run in TextLayout.fontRanges(of: line) {
      var found = [Int: CTFont?]()
      for index in run.range {
        let character = characterOfIndex[index]
        let owner = characters[character].owner
        let font = found[owner] ?? fonts[owner]?.adjusted(run.font)
        found[owner] = .some(font)
        guard let font else { continue }
        var all = shapes ?? [CharacterShape?](repeating: nil, count: characters.count)
        all[character] = CharacterShape(text: String(characters[character].character), font: font)
        shapes = all
      }
    }
    return shapes
  }

  /// How the characters whose elements set features of fonts are drawn, or `nil` if none of them do.
  ///
  /// Core Text doesn't carry the features of a font over to the fonts that it finds for the characters that the font has
  /// no glyphs for, such as Japanese in Helvetica. So the features are set in the fonts of the line that it made.
  private static func shapes(
    of characters: [TextCharacter], in line: CTLine, characterOfIndex: [Int], variants: [FontVariants],
    features: [[String: Int]], languages: [String?]
  ) -> [CharacterShape?]? {
    var shapes: [CharacterShape?]?
    for run in TextLayout.fontRanges(of: line) {
      var members = [Int: [Int]]()
      for index in run.range {
        let character = characterOfIndex[index]
        let owner = characters[character].owner
        guard !features[owner].isEmpty || variants[owner].caps != .normal, members[owner]?.last != character else { continue }
        members[owner, default: []].append(character)
      }
      for (owner, members) in members {
        let found = variants[owner].shapes(
          of: members.map { characters[$0].character }, in: run.font, features: features[owner],
          language: languages[owner])
        var all = shapes ?? [CharacterShape?](repeating: nil, count: characters.count)
        for (character, shape) in zip(members, found) { all[character] = shape }
        shapes = all
      }
    }
    return shapes
  }

  /// Whether a character stands upright in vertical text, by the `text-orientation` of its element, or by its
  /// `glyph-orientation-vertical` if it isn't `auto`. With `mixed`, the characters of East Asia stand upright, and
  /// the others are turned with the line.
  private static func isUpright(_ character: TextCharacter, style: ComputedStyle) -> Bool {
    switch style.glyphOrientationVertical ?? style.textOrientation {
    case .upright: true
    case .sideways: false
    case .mixed: isEastAsian(character.character)
    }
  }

  /// Whether a character is of the scripts and the symbols of East Asia, whose Vertical_Orientation of Unicode is
  /// mostly U, Tu or Tr.
  static func isEastAsian(_ character: Character) -> Bool {
    guard let scalar = character.unicodeScalars.first?.value else { return false }
    let ranges: [ClosedRange<UInt32>] = [
      0x1100...0x11FF, 0x2E80...0x2FFF, 0x3000...0x303F, 0x3040...0x30FF, 0x3100...0x318F, 0x3190...0x31FF,
      0x3200...0x33FF, 0x3400...0x4DBF, 0x4DC0...0x4DFF, 0x4E00...0x9FFF, 0xA000...0xA4CF, 0xA960...0xA97F,
      0xAC00...0xD7FF, 0xF900...0xFAFF, 0xFE10...0xFE1F, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFEF,
      0x1F000...0x1FAFF, 0x20000...0x3FFFF,
    ]
    return ranges.contains { $0.contains(scalar) }
  }

  /// Whether a character is of a cursive script, whose letters join: Arabic, Syriac, N'Ko, Mandaic, Mongolian,
  /// Phags-pa and Hanifi Rohingya.
  private static func isCursive(_ character: Character) -> Bool {
    guard let scalar = character.unicodeScalars.first?.value else { return false }
    let ranges: [ClosedRange<UInt32>] = [
      0x0600...0x06FF, 0x0700...0x074F, 0x0750...0x077F, 0x07C0...0x07FF, 0x0840...0x085F, 0x0860...0x086F,
      0x0870...0x089F, 0x08A0...0x08FF, 0x1800...0x18AF, 0xA840...0xA87F, 0xFB50...0xFDFF, 0xFE70...0xFEFF,
      0x10D00...0x10D3F, 0x10EC0...0x10EFF, 0x11660...0x1167F,
    ]
    return ranges.contains { $0.contains(scalar) }
  }

  /// The font of a style, scaled by the text scale, or `nil` if its text isn't drawn.
  private static func usedFont(of style: ComputedStyle, context: any SVGLengthContext) -> SVGUIFont.UsedFont? {
    let font = style.font
    let modifiedFont: SVGUIFont? = {
      switch font.size {
      case .length(.number(let value)), .length(.pixel(let value)):
        if value == 0 {
          return nil
        }
        if value < 0 {
          return SVGUIFont(
            name: style.fontFamily, size: .medium, weight: style.fontWeight, style: style.fontStyle,
            width: style.fontStretch, synthesisWeight: style.fontSynthesisWeight, synthesisStyle: style.fontSynthesisStyle,
            sizeAdjust: style.fontSizeAdjust, variationSettings: style.fontVariationSettings, language: style.language?.tag)
        }
      default:
        break
      }
      return font
    }()
    guard let modifiedFont = modifiedFont else { return nil }
    return modifiedFont.usedFont(context: context, textScale: context.textScale)
  }

  /// The bounds of the lines of text, which are larger than the bounds of its glyphs.
  func frame(in context: any GeometryContext, path _: CGPath?) -> CGRect {
    layout(context: context)?.layout.frame() ?? .zero
  }

  /// The cells of the glyphs of the text and its `<tspan>` descendants, where SVG 2 hit-tests text, or `nil` if it
  /// can't be laid out.
  func cells(in context: any GeometryContext) -> CGPath? {
    layout(context: context)?.layout.cells()
  }

  /// The outlines of the glyphs of the text and its `<tspan>` descendants, and the lines of their `text-decoration`.
  func path(in context: any GeometryContext) -> CGPath? {
    guard let (layout, content) = layout(context: context) else { return nil }
    let owners = owners(of: content)
    guard content.characters.contains(where: { !owners[$0.owner].style.textDecorationsInEffect.isEmpty }) else {
      return layout.path()
    }
    let path = CGMutablePath()
    path.addPath(layout.path())
    let lines = decorationLines(of: layout, content: content, context: context)
    for line in Array(lines.under.values) + Array(lines.through.values) {
      path.addPath(line)
    }
    return path
  }

  /// The shape and the bounds of a `<tspan>` or `<textPath>` element of the text, in the user space of the text: the
  /// outlines of the glyphs of its characters and of its descendants, with the lines of `text-decoration` that they
  /// declare, and the union of the cells of those glyphs, as SVG 2 has the bounding box of a text content element.
  /// It's `nil` if the text isn't drawn, or if the element isn't one whose characters are laid out, such as one with
  /// `display: none`.
  func spanGeometry(of span: ElementID, in context: any GeometryContext) -> (path: CGPath?, frame: CGRect)? {
    guard let (layout, content) = layout(context: context),
      let index = content.owners.firstIndex(where: { $0?.base.elementID == span })
    else { return nil }
    // The span and the spans in it.
    let spans = Set(
      content.owners.indices.filter { owner in
        var current: Int? = owner
        while let candidate = current {
          if candidate == index { return true }
          current = content.parents[candidate]
        }
        return false
      })
    let frame = layout.frame(of: spans)
    guard !frame.isNull else { return (nil, .zero) }
    let path = CGMutablePath()
    path.addPath(layout.path(of: spans))
    let owners = owners(of: content)
    if spans.contains(where: { !owners[$0].style.textDecorationsInEffect.isEmpty }) {
      let lines = decorationLines(of: layout, content: content, context: context)
      for (owner, line) in lines.under where spans.contains(owner) {
        path.addPath(line)
      }
      for (owner, line) in lines.through where spans.contains(owner) {
        path.addPath(line)
      }
    }
    return (path, frame)
  }

  /// The characters that the text or one of its spans renders, with their white space processed, and where each of
  /// them is in the user space of the text, or `nil` for a character that isn't rendered, or `nil` if the text has no
  /// such span.
  ///
  /// The characters of a span are its own and the ones of the spans in it. A span with `display: none` has none.
  ///
  /// - Parameter span: A `<tspan>` or `<textPath>` element of the text, or `nil` for the text itself.
  func characterGeometry(
    of span: ElementID?, in context: any GeometryContext
  ) -> (text: [Character], characters: [CharacterGeometry?])? {
    let (content, paths) = renderedContent(in: context)
    let range: Range<Int>
    if let span {
      guard let index = content.owners.firstIndex(where: { $0?.base.elementID == span }) else {
        return ([], [])
      }
      range = content.ranges[index]
    } else {
      range = content.characters.indices
    }
    let text = content.characters[range].map(\.character)
    guard let layout = layout(of: content, paths: paths, context: context) else {
      return (text, Array(repeating: nil, count: text.count))
    }
    let geometry = layout.characterGeometry(count: content.characters.count)
    return (text, Array(geometry[range]))
  }

  /// How each glyph of the text is synthesized, or `nil` if the text isn't drawn, which tests read.
  func glyphSyntheses(in context: any GeometryContext) -> [GlyphSynthesis?]? {
    layout(context: context)?.layout.glyphs.map(\.synthesis)
  }

  /// The outlines of the glyphs of the text and its `<tspan>` descendants, each glyph apart, and then the lines of
  /// their `text-decoration` as one path, which a clip path fills one by one with its clip rule, so that glyphs over
  /// each other don't cut holes in each other.
  func clipPaths(in context: any GeometryContext) -> [CGPath] {
    guard let (layout, content) = layout(context: context) else { return [] }
    var paths = layout.glyphPaths()
    let owners = owners(of: content)
    if content.characters.contains(where: { !owners[$0.owner].style.textDecorationsInEffect.isEmpty }) {
      let lines = decorationLines(of: layout, content: content, context: context)
      let path = CGMutablePath()
      for line in Array(lines.under.values) + Array(lines.through.values) {
        path.addPath(line)
      }
      paths.append(path)
    }
    return paths
  }

  static func withUnsafeMutablePointer<T>(array: inout [T], from: Int) -> UnsafeMutablePointer<T> {
    let baseAddress = array.withUnsafeMutableBufferPointer { $0.baseAddress! }
    return baseAddress.advanced(by: from)
  }
}

/// The glyphs of an element of text, which are drawn with its styles.
struct TextSpan {
  let element: any SVGDrawableElement
  let path: CGPath
  /// The underlines and the overlines that the element declares, which are painted apart from the glyphs, before
  /// them in each step of the paint order, so that where they cross the glyphs, the outlines of the two don't cancel
  /// each other out, as browsers paint them.
  var lines: CGPath?
  /// The bounds of the lines of the glyphs.
  let frame: CGRect
  /// The `<tspan>` and `<textPath>` elements that the shape is in, from the outermost one, with its element if it's
  /// one of them, whose opacity, clip path, mask and filter apply to it.
  var spans: [any SVGDrawableElement] = []
  /// The glyphs that the fonts draw in their colors, such as emoji, which are drawn after the other glyphs.
  var colorGlyphs: [ColorGlyph] = []
  /// Whether the element is around the text, which declares the lines of `text-decoration` of the shape.
  var isAroundText = false
  /// The cells of the glyphs, if they were asked for.
  var cells: CGPath?
}

/// The characters of text and its spans, and the elements that they belong to.
private struct TextContent {
  /// The characters, with their white space processed.
  private(set) var characters: [TextCharacter]
  /// The spans that aren't `display: none`, in document order, after `nil` for the text itself, which the
  /// characters belong to. A part of the `::first-letter` pseudo-element follows the element that it's in.
  private(set) var owners: [SVGTSpanElement?]
  /// The characters of each owner and its descendants.
  private(set) var ranges: [Range<Int>]
  /// The owner that each owner is in, or `nil` for the text itself.
  private(set) var parents: [Int?]
  /// The `<textPath>` elements whose characters are laid out along their paths, which the paths of the characters
  /// index.
  let textPaths: [SVGTSpanElement]

  /// - Parameter rendersTextPath: Whether a `<textPath>` child of the text is rendered. One that isn't is left out
  ///   with its characters.
  init(base: SVGBaseElement, children: [any SVGElement], rendersTextPath: @escaping (SVGTSpanElement) -> Bool) {
    var collector = TextCollector(rendersTextPath: rendersTextPath)
    collector.collect(base: base, children: children, owner: nil)
    characters = collector.finished()
    owners = collector.owners
    ranges = collector.ranges
    parents = collector.parents
    textPaths = collector.textPaths
    if let cascade = base.cascaded.firstLetter, let root = base.firstLetterRoot,
      let letter = FirstLetter.range(in: characters.map(\.character))
    {
      splitFirstLetter(letter, of: base, cascade: cascade, root: root)
    }
  }

  /// Puts the characters of the `::first-letter` pseudo-element in spans of its own, one in each element that has some
  /// of them, so that they're drawn as those of a `<tspan>` there.
  private mutating func splitFirstLetter(
    _ letter: Range<Int>, of base: SVGBaseElement, cascade: FirstLetterCascade, root: ComputedStyle
  ) {
    // The characters of each element in the letter. The parts of an element around a span are of one part of the
    // pseudo-element.
    var parts = [Int: Range<Int>]()
    for index in letter {
      let owner = characters[index].owner
      parts[owner] = (parts[owner]?.lowerBound ?? index)..<(index + 1)
    }
    let collected = (owners: owners, ranges: ranges, parents: parents)
    // Where each element goes, with the parts of the elements before it after them.
    var places = [Int]()
    owners = []
    ranges = []
    parents = []
    for owner in collected.owners.indices {
      let place = owners.count
      places.append(place)
      owners.append(collected.owners[owner])
      ranges.append(collected.ranges[owner])
      parents.append(collected.parents[owner].map { places[$0] })
      guard let part = parts[owner] else { continue }
      owners.append(
        SVGTSpanElement(firstLetterIn: collected.owners[owner]?.base ?? base, cascade: cascade, root: root))
      ranges.append(part)
      parents.append(place)
    }
    for index in characters.indices {
      let place = places[characters[index].owner]
      characters[index].owner = letter.contains(index) ? place + 1 : place
    }
  }
}

/// Collects the characters of text and its spans in document order, processing their white space across the
/// elements.
private struct TextCollector {
  let rendersTextPath: (SVGTSpanElement) -> Bool
  var characters = [TextCharacter]()
  /// The spans that the characters belong to, or `nil` for the text itself.
  var owners = [SVGTSpanElement?]()
  var ranges = [Range<Int>]()
  /// The owner that each owner is in, or `nil` for the text itself.
  var parents = [Int?]()
  var textPaths = [SVGTSpanElement]()
  /// The `<textPath>` whose characters are being collected, as an index into the text paths.
  private var path: Int?
  /// The owner whose characters are being collected.
  private var current: Int?
  /// Whether the spaces of each owner collapse.
  private var collapses = [Bool]()
  /// Whether the last character kept is a space, which a collapsible space after it collapses into. The start of
  /// the text collapses the spaces at its start.
  private var afterSpace = true

  init(rendersTextPath: @escaping (SVGTSpanElement) -> Bool) {
    self.rendersTextPath = rendersTextPath
  }

  mutating func collect(base: SVGBaseElement, children: [any SVGElement], owner element: SVGTSpanElement?) {
    let owner = owners.count
    owners.append(element)
    parents.append(current)
    let outer = current
    current = owner
    defer { current = outer }
    let collapses = base.style.whiteSpace.collapsesSpaces
    self.collapses.append(collapses)
    ranges.append(characters.count..<characters.count)
    let start = characters.count
    for (index, text) in base.texts.enumerated() {
      for character in CSSWhiteSpace.spaced(text) {
        if collapses, character == " ", afterSpace { continue }
        characters.append(TextCharacter(character: character, owner: owner, path: path))
        afterSpace = character == " "
      }
      if index < children.count, let tspan = children[index] as? SVGTSpanElement, tspan.base.passesConditions,
        tspan.display != CSSDisplay.none
      {
        if tspan.type == .textPath {
          guard rendersTextPath(tspan) else { continue }
          path = textPaths.count
          textPaths.append(tspan)
          collect(base: tspan.base, children: tspan.children, owner: tspan)
          path = nil
        } else {
          collect(base: tspan.base, children: tspan.children, owner: tspan)
        }
      }
    }
    ranges[owner] = start..<characters.count
  }

  /// The characters, without the collapsible spaces at the end of the text.
  mutating func finished() -> [TextCharacter] {
    while let last = characters.last, last.character == " ", collapses[last.owner] {
      characters.removeLast()
    }
    for index in ranges.indices {
      ranges[index] = ranges[index].clamped(to: 0..<characters.count)
    }
    return characters
  }
}
