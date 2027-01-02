import Foundation

/// The text of a `text` element with the attributes of its runs, such as a
/// range in bold or in another color, which
/// ``SVGDocument/Element/styledText`` reads and
/// ``SVGDocument/Element/setStyledText(_:selecting:)`` writes.
///
/// A run is characters with the same attributes, which are the attributes of
/// the `tspan` element that the run is written as, such as `font-weight` or
/// `fill`. Characters without attributes are written as the character data of
/// the line. A line feed separates the lines, which are written as `tspan`
/// elements, as the characters that a person types are.
///
/// ```swift
/// let text = SVGStyledText(runs: [
///   .init("Hello, "),
///   .init("world", attributes: ["font-weight": "bold"]),
/// ])
/// element.setStyledText(text)
/// // <text x="10" y="50">Hello, <tspan font-weight="bold">world</tspan></text>
/// ```
public struct SVGStyledText: Equatable, Sendable {
  /// Characters with the same attributes.
  public struct Run: Equatable, Sendable {
    /// The characters of the run.
    public var text: String
    /// The attributes of the `tspan` element of the run, by their names, or
    /// none for characters that aren't in a `tspan` element.
    public var attributes: [String: String]

    /// Characters with attributes.
    public init(_ text: String, attributes: [String: String] = [:]) {
      self.text = text
      self.attributes = attributes
    }
  }

  /// The runs, without empty runs, and with the runs of the same attributes
  /// next to each other joined.
  public let runs: [Run]

  /// Text of runs, which are joined where they're next to each other and
  /// have the same attributes.
  public init(runs: [Run]) {
    var joined = [Run]()
    for run in runs where !run.text.isEmpty {
      if let last = joined.last, last.attributes == run.attributes {
        joined[joined.count - 1].text += run.text
      } else {
        joined.append(run)
      }
    }
    self.runs = joined
  }

  /// Text without attributes.
  public init(_ string: String) {
    self.init(runs: [Run(string)])
  }

  /// The characters of the text, without the attributes.
  public var string: String {
    runs.map(\.text).joined()
  }

  /// Text of characters with the attributes of each character.
  init(characters: [Character], attributes: [[String: String]]) {
    var runs = [Run]()
    for (character, attributes) in zip(characters, attributes) {
      if let last = runs.last, last.attributes == attributes {
        runs[runs.count - 1].text.append(character)
      } else {
        runs.append(Run(String(character), attributes: attributes))
      }
    }
    self.init(runs: runs)
  }

  /// The attributes of each character.
  var characterAttributes: [[String: String]] {
    runs.flatMap { run in Array(repeating: run.attributes, count: run.text.count) }
  }

  /// The runs of each line, without the line feeds.
  var lines: [[Run]] {
    var lines: [[Run]] = [[]]
    for run in runs {
      let parts = run.text.split(separator: "\n", omittingEmptySubsequences: false)
      for (index, part) in parts.enumerated() {
        if index > 0 { lines.append([]) }
        if !part.isEmpty { lines[lines.count - 1].append(Run(String(part), attributes: run.attributes)) }
      }
    }
    return lines
  }
}

/// How the runs of a `text` element are written as its content: the lines as `tspan` elements with the attribute of
/// the line position, and the runs with attributes as `tspan` elements in the lines.
@MainActor
enum StyledTextContent {
  /// The attributes that place characters, which a `tspan` of a run doesn't have, so that the lines stay where the
  /// line `tspan` elements put them in any renderer.
  static let positionAttributes: Set<String> = ["x", "y", "dx", "dy", "rotate", "textLength", "lengthAdjust"]

  /// The attribute that starts each line: `x` for horizontal lines, and `y` for vertical ones.
  static func lineAttribute(of text: SVGDocument.Element) -> String {
    isVertical(text) ? "y" : "x"
  }

  /// Whether the lines of a text are vertical, which `writing-mode` decides.
  static func isVertical(_ text: SVGDocument.Element) -> Bool {
    let writingMode = text.computedStyle.property("writing-mode") ?? "horizontal-tb"
    return writingMode.hasPrefix("vertical") || writingMode.hasPrefix("sideways")
  }

  /// Whether each vertical line of a text is on the left of the one before it, which `writing-mode` decides.
  static func linesGoLeft(_ text: SVGDocument.Element) -> Bool {
    (text.computedStyle.property("writing-mode") ?? "").hasSuffix("-rl")
  }

  /// Whether the vertical lines of a text go from the bottom to the top, which `writing-mode` decides.
  static func goesUp(_ text: SVGDocument.Element) -> Bool {
    text.computedStyle.property("writing-mode") == "sideways-lr"
  }

  /// Whether an element is the `tspan` of a run: one without position attributes or child elements.
  private static func isRun(_ element: SVGDocument.Element) -> Bool {
    element.localName == "tspan" && element.children.isEmpty
      && element.attributes.keys.allSatisfy { !positionAttributes.contains($0) }
  }

  /// Whether an element is the `tspan` of a line: one with the line attribute, whose children are runs.
  private static func isLine(_ element: SVGDocument.Element, lineAttribute: String) -> Bool {
    element.localName == "tspan" && element.attribute(lineAttribute) != nil && element.children.allSatisfy(isRun)
  }

  /// The `textPath` of a text that is only on a path, whose children are runs, or `nil` if the text isn't one.
  static func textPath(of text: SVGDocument.Element) -> SVGDocument.Element? {
    let children = text.children
    guard children.count == 1, let textPath = children.first, textPath.localName == "textPath",
      textPath.children.allSatisfy(isRun), text.characterData.allSatisfy({ $0.allSatisfy(\.isWhitespace) })
    else { return nil }
    return textPath
  }

  /// The characters of a text on a path, which is one line: a space in place of each line break, as it's rendered.
  static func onOneLine(_ characters: some Sequence<Character>) -> [Character] {
    characters.map { $0.isNewline ? " " : $0 }
  }

  /// Runs with a space in place of each line break.
  private static func onOneLine(_ runs: [SVGStyledText.Run]) -> [SVGStyledText.Run] {
    runs.map { SVGStyledText.Run(String(onOneLine($0.text)), attributes: $0.attributes) }
  }

  /// The runs of a `textPath`, with the white space that the rendering collapses left out, so that the characters
  /// stay where they are when the editing keeps the spaces.
  private static func runs(ofTextPath textPath: SVGDocument.Element) -> [SVGStyledText.Run] {
    let runs = onOneLine(Self.runs(of: textPath))
    guard !(textPath.computedStyle.property("white-space") ?? "normal").hasPrefix("pre") else { return runs }
    var afterSpace = true
    var collapsed = runs.map { run in
      var text = ""
      for character in run.text {
        let isSpace = character == " " || character == "\t"
        if !(isSpace && afterSpace) { text.append(isSpace ? " " : character) }
        afterSpace = isSpace
      }
      return SVGStyledText.Run(text, attributes: run.attributes)
    }
    if let last = collapsed.lastIndex(where: { !$0.text.isEmpty }), collapsed[last].text.last == " " {
      collapsed[last].text.removeLast()
    }
    return collapsed
  }

  /// The runs of the character data and the run `tspan` elements of a line or of a text of one line.
  private static func runs(of container: SVGDocument.Element) -> [SVGStyledText.Run] {
    let texts = container.characterData
    var runs = [SVGStyledText.Run(texts.first ?? "")]
    for (child, text) in zip(container.children, texts.dropFirst()) {
      runs.append(SVGStyledText.Run(child.textContent, attributes: child.attributes))
      runs.append(SVGStyledText.Run(text))
    }
    return runs
  }

  /// Whether an element is the `tspan` of a paragraph of a text that wraps: one without position attributes, whose
  /// children are the lines that the paragraph wraps into.
  private static func isParagraph(_ element: SVGDocument.Element, lineAttribute: String) -> Bool {
    let children = element.children
    return element.localName == "tspan" && !children.isEmpty
      && element.attributes.keys.allSatisfy { !positionAttributes.contains($0) }
      && children.allSatisfy { isLine($0, lineAttribute: lineAttribute) }
  }

  /// The paragraphs of a text that wraps, or `nil` if its children aren't paragraphs.
  private static func paragraphs(of text: SVGDocument.Element) -> [SVGDocument.Element]? {
    paragraphs(of: text, lineAttribute: lineAttribute(of: text))
  }

  /// The paragraphs of a text that wraps, whose lines start with an attribute, or `nil` if its children aren't
  /// paragraphs.
  private static func paragraphs(of text: SVGDocument.Element, lineAttribute: String) -> [SVGDocument.Element]? {
    let children = text.children
    guard !children.isEmpty, children.allSatisfy({ isParagraph($0, lineAttribute: lineAttribute) }) else { return nil }
    return children
  }

  /// The offsets in the text where the lines that a paragraph wraps into start, after the first line of each
  /// paragraph. The text has a line feed between the paragraphs and none where a paragraph wraps.
  static func wrapOffsets(of text: SVGDocument.Element) -> [Int] {
    guard let paragraphs = paragraphs(of: text) else { return [] }
    var offsets = [Int]()
    var offset = 0
    for (index, paragraph) in paragraphs.enumerated() {
      if index > 0 { offset += 1 }
      for (line, element) in paragraph.children.enumerated() {
        if line > 0 { offsets.append(offset) }
        offset += element.textContent.count
      }
    }
    return offsets
  }

  /// The styled text of a `text` element, or `nil` if it isn't one line of character data and run `tspan` elements,
  /// lines of them, paragraphs of such lines, or a `textPath` with one line.
  static func read(_ text: SVGDocument.Element) -> SVGStyledText? {
    guard text.localName == "text" else { return nil }
    if let textPath = textPath(of: text) {
      return SVGStyledText(runs: runs(ofTextPath: textPath))
    }
    let children = text.children
    let lineAttribute = lineAttribute(of: text)
    if let paragraphs = paragraphs(of: text) {
      // The lines that a paragraph wraps into are one line of the text.
      var runs = [SVGStyledText.Run]()
      for (index, paragraph) in paragraphs.enumerated() {
        if index > 0 { runs.append(SVGStyledText.Run("\n")) }
        for line in paragraph.children { runs += Self.runs(of: line) }
      }
      return SVGStyledText(runs: runs)
    }
    if !children.isEmpty, children.allSatisfy({ isLine($0, lineAttribute: lineAttribute) }) {
      // The character data between the lines isn't part of the text.
      var runs = [SVGStyledText.Run]()
      for (index, line) in children.enumerated() {
        if index > 0 { runs.append(SVGStyledText.Run("\n")) }
        runs += Self.runs(of: line)
      }
      return SVGStyledText(runs: runs)
    }
    guard children.allSatisfy(isRun) else { return nil }
    return SVGStyledText(runs: runs(of: text))
  }

  /// Writes styled text into a `text` element: one line into the element itself, and more as `tspan` elements, with
  /// the runs that have attributes as `tspan` elements in the line. The elements of the lines and of the runs that
  /// are there are kept where they're written the same, so that typing changes only the character data. A text on a
  /// path is written into its `textPath`, as one line.
  static func write(_ styled: SVGStyledText, into text: SVGDocument.Element) {
    if let textPath = textPath(of: text) {
      // The white space around the `textPath` would be characters of the text with the spaces kept.
      if text.characterData.contains(where: { !$0.isEmpty }) { text.characterData = ["", ""] }
      // The runs with the same attributes on both sides of a line break are one run with the space between them.
      write(SVGStyledText(runs: onOneLine(styled.runs)).runs, into: textPath)
      return
    }
    if let width = inlineSize(of: text) {
      writeWrapped(styled, width: width, into: text)
      return
    }
    let lines = styled.lines
    let lineAttribute = lineAttribute(of: text)
    guard lines.count > 1 else {
      write(lines.first ?? [], into: text)
      return
    }
    var children = text.children
    if children.count != lines.count || !children.allSatisfy({ isLine($0, lineAttribute: lineAttribute) }) {
      // The lines start where the text does, and each one is 1.2em after the one before it.
      let start =
        text.attribute(lineAttribute)?.split(whereSeparator: { $0 == " " || $0 == "," }).first
        .map(String.init) ?? "0"
      let advance = lineAdvance(of: text)
      text.textContent = ""
      children = []
      for index in lines.indices {
        let tspan = text.document.createElement("tspan")
        tspan.setAttribute(lineAttribute, to: start)
        tspan.setAttribute(advance.name, to: index == 0 ? "0" : advance.value)
        try? text.append(tspan)
        children.append(tspan)
      }
    } else if text.characterData.contains(where: { !$0.isEmpty }) {
      // Character data between the lines would be rendered with the spaces kept.
      text.characterData = Array(repeating: "", count: children.count + 1)
    }
    for (line, runs) in zip(children, lines) {
      write(runs, into: line)
    }
  }

  // MARK: - Wrapping

  /// The width that the lines of a text wrap in, in its user space, or `nil` if its `inline-size` is `auto` or it's
  /// on a path, where text doesn't wrap.
  static func inlineSize(of text: SVGDocument.Element) -> CGFloat? {
    guard textPath(of: text) == nil, let value = text.computedStyle.property("inline-size"), value.hasSuffix("px"),
      let width = Double(value.dropLast(2)), width > 0
    else { return nil }
    return CGFloat(width)
  }

  /// The attribute that moves each line after the first one, and its value: `dy` for horizontal lines, and `dx` for
  /// vertical ones, which go to the left in `vertical-rl` and `sideways-rl`.
  private static func lineAdvance(of text: SVGDocument.Element) -> (name: String, value: String) {
    guard isVertical(text) else { return ("dy", "1.2em") }
    return linesGoLeft(text) ? ("dx", "-1.2em") : ("dx", "1.2em")
  }

  /// The first number of the line attribute of a text, where its lines start.
  private static func lineStart(of text: SVGDocument.Element) -> String {
    text.attribute(lineAttribute(of: text))?.split(whereSeparator: { $0 == " " || $0 == "," }).first
      .map(String.init) ?? "0"
  }

  /// How the lines of a text that wraps are written: the attribute that starts each line, where they start, and the
  /// attribute that moves each line after the first one. They're read from the text in the document that the view
  /// shows, whose computed style a scratch copy of the document may not have.
  private struct LineForm {
    let isVertical: Bool
    let attribute: String
    let start: String
    let advance: (name: String, value: String)

    @MainActor
    init(of text: SVGDocument.Element) {
      isVertical = StyledTextContent.isVertical(text)
      attribute = isVertical ? "y" : "x"
      start = StyledTextContent.lineStart(of: text)
      advance = StyledTextContent.lineAdvance(of: text)
    }
  }

  /// Writes the paragraphs of styled text into a text that wraps in a width: each paragraph as a `tspan` element, with
  /// the lines that it wraps into as line `tspan` elements in it. The lines are found where the characters are when
  /// each paragraph is one line, which the view that shows the document measures in a scratch copy of it, so that the
  /// document changes once. Without a view, each paragraph is one line.
  private static func writeWrapped(_ styled: SVGStyledText, width: CGFloat, into text: SVGDocument.Element) {
    // The spaces at the ends of the lines are kept, so that the lines of a paragraph join into its characters.
    if text.attribute("xml:space") != "preserve" { text.setAttribute("xml:space", to: "preserve") }
    let form = LineForm(of: text)
    let paragraphs = styled.lines
    let oneLine = paragraphs.map { [$0] }
    writeParagraphs(wrapped(paragraphs, in: width, of: text, form: form) ?? oneLine, into: text, form: form)
  }

  /// The lines that the paragraphs of a text wrap into in a width, which the view that shows the document finds where
  /// the characters are when each paragraph is one line, or `nil` without a view or if the characters aren't found.
  private static func wrapped(
    _ paragraphs: [[SVGStyledText.Run]], in width: CGFloat, of text: SVGDocument.Element, form: LineForm
  ) -> [[[SVGStyledText.Run]]]? {
    guard let view = text.document.host as? SVGUIView, view.document === text.document else { return nil }
    let scratch = text.document.scratchCopy()
    writeParagraphs(paragraphs.map { [$0] }, into: SVGDocument.Element(document: scratch, id: text.id), form: form)
    guard let measured = view.characterGeometry(of: text.id, writtenIn: scratch) else { return nil }
    let characters = paragraphs.map { runs in Array(runs.map(\.text).joined()) }
    // The rendered characters are the characters without the line feeds, when the spaces are kept.
    guard measured.text == Array(characters.joined()), measured.characters.count == measured.text.count else {
      return nil
    }
    var rendered = 0
    var wrapped = [[[SVGStyledText.Run]]]()
    for (runs, characters) in zip(paragraphs, characters) {
      let advances = characters.indices.map { index -> CGFloat in
        guard let geometry = measured.characters[rendered + index] else { return 0 }
        return form.isVertical ? abs(geometry.end.y - geometry.start.y) : abs(geometry.end.x - geometry.start.x)
      }
      rendered += characters.count
      let breaks = TextWrapping.breaks(of: characters, advances: advances, width: width)
      wrapped.append(split(runs, at: breaks))
    }
    return wrapped
  }

  /// The runs of a paragraph, split into lines at offsets of its characters.
  private static func split(_ runs: [SVGStyledText.Run], at breaks: [Int]) -> [[SVGStyledText.Run]] {
    var lines: [[SVGStyledText.Run]] = [[]]
    var offset = 0
    var breaks = breaks[...]
    for run in runs {
      var text = run.text[...]
      while let next = breaks.first, next < offset + text.count {
        let head = text.prefix(next - offset)
        if !head.isEmpty { lines[lines.count - 1].append(SVGStyledText.Run(String(head), attributes: run.attributes)) }
        lines.append([])
        text = text.dropFirst(head.count)
        offset = next
        breaks = breaks.dropFirst()
      }
      if !text.isEmpty { lines[lines.count - 1].append(SVGStyledText.Run(String(text), attributes: run.attributes)) }
      offset += text.count
    }
    return lines
  }

  /// Writes paragraphs of lines into a text, keeping the elements of the paragraphs and of the lines that are there
  /// where there are as many as before, so that typing changes only the character data where no line wraps anew.
  private static func writeParagraphs(
    _ paragraphs: [[[SVGStyledText.Run]]], into text: SVGDocument.Element, form: LineForm
  ) {
    var existing = Self.paragraphs(of: text, lineAttribute: form.attribute)
    if existing?.count != paragraphs.count
      || zip(existing ?? [], paragraphs).contains(where: { $0.children.count != $1.count })
    {
      text.textContent = ""
      existing = paragraphs.enumerated().map { index, lines in
        let paragraph = text.document.createElement("tspan")
        for line in lines.indices {
          let tspan = text.document.createElement("tspan")
          tspan.setAttribute(form.attribute, to: form.start)
          tspan.setAttribute(form.advance.name, to: index == 0 && line == 0 ? "0" : form.advance.value)
          try? paragraph.append(tspan)
        }
        try? text.append(paragraph)
        return paragraph
      }
    }
    // Character data between the paragraphs and the lines would be rendered with the spaces kept.
    if text.characterData.contains(where: { !$0.isEmpty }) {
      text.characterData = Array(repeating: "", count: paragraphs.count + 1)
    }
    for (paragraph, lines) in zip(existing ?? [], paragraphs) {
      let elements = paragraph.children
      if paragraph.characterData.contains(where: { !$0.isEmpty }) {
        paragraph.characterData = Array(repeating: "", count: elements.count + 1)
      }
      for (element, runs) in zip(elements, lines) {
        write(runs, into: element)
      }
    }
  }

  /// Writes the runs of a line into a line `tspan` or a text: the runs without attributes as character data, and the
  /// others as `tspan` elements.
  private static func write(_ runs: [SVGStyledText.Run], into container: SVGDocument.Element) {
    var texts = [""]
    var styled = [SVGStyledText.Run]()
    for run in runs {
      if run.attributes.isEmpty {
        texts[texts.count - 1] += run.text
      } else {
        styled.append(run)
        texts.append("")
      }
    }
    let children = container.children
    if children.count == styled.count,
      zip(children, styled).allSatisfy({ isRun($0) && $0.attributes == $1.attributes })
    {
      for (child, run) in zip(children, styled) where child.textContent != run.text {
        child.textContent = run.text
      }
      container.characterData = texts
      return
    }
    if styled.isEmpty {
      container.textContent = texts[0]
      return
    }
    container.textContent = ""
    for run in styled {
      let tspan = container.document.createElement("tspan")
      for (name, value) in run.attributes.sorted(by: { $0.key < $1.key }) {
        tspan.setAttribute(name, to: value)
      }
      tspan.textContent = run.text
      try? container.append(tspan)
    }
    container.characterData = texts
  }
}

@MainActor
extension SVGDocument.Element {
  /// The text of a `text` element with the attributes of its runs, or `nil`
  /// if the element isn't a `text` element whose content is a line of
  /// character data and `tspan` elements without positions and child
  /// elements, or lines of them, as ``SVGUIView/SVGUIView/beginTextEditing(of:selecting:)``
  /// writes them, or a `textPath` element with such a line.
  ///
  /// Text on a path is one line, so a line break in its `textPath` is a space.
  public var styledText: SVGStyledText? {
    StyledTextContent.read(self)
  }

  /// Replaces the content of a `text` element with styled text: one line as
  /// its character data and the `tspan` elements of its runs with attributes,
  /// and more lines as `tspan` elements 1.2em apart. The text of a `text`
  /// element whose content is a `textPath` element is written into the
  /// `textPath`, as one line with a space in place of each line feed. It does
  /// nothing for another element.
  ///
  /// Use it to undo a change of the text that a person types, with the text
  /// and the selection that
  /// ``SVGUIView/SVGUIViewTextEditingDelegate/svgView(_:didChangeTextOf:fromStyledText:selection:)``
  /// gives. The text that a view edits takes the new text, and selects the
  /// characters of the range, as a text view selects the characters that
  /// undo puts back.
  ///
  /// ```swift
  /// func svgView(
  ///   _ view: SVGUIView, didChangeTextOf element: SVGDocument.Element,
  ///   fromStyledText oldText: SVGStyledText, selection: Range<Int>
  /// ) {
  ///   undoManager?.registerUndo(withTarget: element.document) { _ in
  ///     element.setStyledText(oldText, selecting: selection)
  ///   }
  /// }
  /// ```
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - range: The characters that a view that edits the text selects, as
  ///     offsets of the characters of the text, or `nil` to keep its
  ///     selection where it is. The range is cut to the text, and a view
  ///     that doesn't edit the element ignores it.
  public func setStyledText(_ text: SVGStyledText, selecting range: Range<Int>? = nil) {
    guard localName == "text" else { return }
    StyledTextContent.write(text, into: self)
    (document.host as? SVGUIView)?.textDidChange(of: self, selecting: range)
  }

  /// The width that the lines of a `text` element wrap in, in its user
  /// space, or `nil` if they don't wrap, which is its `inline-size`.
  ///
  /// Setting it writes the width as the `inline-size` property of the
  /// `style` attribute, and writes the lines that each paragraph wraps
  /// into as `tspan` elements, as typing into the text writes them: each
  /// paragraph is a `tspan` element, with the lines in it. The paragraphs
  /// are what a line feed separates in ``styledText``, which doesn't have the
  /// lines that a paragraph wraps into. Setting `nil` removes the width and
  /// writes each paragraph as one line. It does nothing for an element other
  /// than a `text` element whose ``styledText`` isn't `nil`, or for a text on
  /// a path, which doesn't wrap.
  ///
  /// SVGUIView, like browsers, doesn't wrap text by `inline-size`, although
  /// SVG 2 defines how, so the lines are written as elements, which every
  /// renderer draws. A renderer that wraps text by `inline-size` ignores the
  /// positions of the lines, as SVG 2 defines, and wraps the text itself.
  /// The view that shows the document measures the characters to
  /// wrap them, so a text that no view shows has each paragraph as one line
  /// until it's written again in a view.
  ///
  /// ```swift
  /// // A box of text 200 wide, whose lines wrap as a person types.
  /// let text = document.createElement("text")
  /// text.setAttribute("x", to: "20")
  /// text.setAttribute("y", to: "40")
  /// try document.rootElement?.append(text)
  /// text.inlineSize = 200
  /// view.beginTextEditing(of: text)
  /// ```
  public var inlineSize: CGFloat? {
    get { localName == "text" ? StyledTextContent.inlineSize(of: self) : nil }
    nonmutating set {
      guard localName == "text", StyledTextContent.textPath(of: self) == nil, let styled = styledText else { return }
      if let newValue, newValue > 0 {
        let number = newValue.rounded() == newValue ? String(Int(newValue)) : String(Double(newValue))
        style.setProperty("inline-size", to: number + "px")
      } else {
        style.removeProperty("inline-size")
      }
      StyledTextContent.write(styled, into: self)
      (document.host as? SVGUIView)?.textDidChange(of: self)
    }
  }
}
