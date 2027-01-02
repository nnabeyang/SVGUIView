import SVGUIView
import SwiftUI

/// The picture of the text demonstration with its texts: the one that is selected, where the texts are, and the changes
/// that undo puts back.
@MainActor
@Observable
final class TextDemoModel {
  let document = SVGDocument(data: Data(picture.utf8))
  /// The editing of a text, which has the text, the selection and the place of the caret.
  let editing = SVGTextEditing()
  var fill = Color.white
  var fontSize = 36
  var anchor = "start"
  var outlined = true
  /// Whether the picture is narrower, which changes the size of the view.
  var isNarrow = false
  #if os(macOS)
  /// What a person does to a text, which the hints say.
  private static let tap = "Click"
  #else
  /// What a person does to a text, which the hints say.
  private static let tap = "Tap"
  #endif
  /// What a person can do while no text is edited, or until the edited text changes.
  private(set) var hint = "\(TextDemoModel.tap) to add text, or drag to add a box of text."
  /// Whether the edited text changed since its editing began, so that its count shows.
  private(set) var showsCount = false
  /// The selected text, which the controls change.
  private(set) var element: SVGDocument.Element?
  /// The frame of the selected text, or `nil` until it's found, and while a text is edited.
  private(set) var selectionFrame: SelectionFrame?
  /// The corners of the box of the edited text whose lines wrap in a width: as wide as the width and as tall as its
  /// lines, in the user space of the document.
  private(set) var editFrame: [CGPoint]?
  /// The box that a finger draws across the picture to add a text whose lines wrap in its width.
  private(set) var drawnBox: CGRect?
  /// How far the picture is moved up, so that the keyboard doesn't cover the edited text.
  private(set) var shift: CGFloat = 0
  private(set) var canUndo = false

  /// The top of the keyboard on the screen, or `nil` while it's hidden.
  @ObservationIgnored var keyboardTop: CGFloat?
  /// Where the view of the picture is on the screen, without the move for the keyboard.
  @ObservationIgnored var viewFrame = CGRect.zero
  /// The placement of each text, which the gestures change.
  @ObservationIgnored private var placements = [SVGDocument.Element: Placement]()
  /// What the finger on the picture does, or `nil` while there's none.
  @ObservationIgnored private var drag: Drag?
  /// The angle of the selected text when two fingers began to turn it.
  @ObservationIgnored private var startAngle: CGFloat?
  /// The number of the latest search for the frames, and of the one whose frame shows, so that a search that began
  /// before a change of the text, and ends after a later one, doesn't put the old frame back. The searches aren't
  /// stopped, so that the frame follows a finger that moves on.
  @ObservationIgnored private var frameSearches = (latest: 0, shown: 0)
  /// The changes of the texts, the latest last.
  @ObservationIgnored private var undoStack = [Change]()

  /// The frame of the selected text in the user space of the document. The views place it where the picture is, so that
  /// it also follows the picture while its size changes in an animation.
  nonisolated struct SelectionFrame {
    let corners: [CGPoint]
    /// The handle on the side of the frame that changes the width that the lines wrap in, or on the path of the text
    /// where the text starts, which moves the text along the path.
    let handle: CGPoint
    /// The width that the lines wrap in, or the width of the glyphs if they don't wrap, in the user space of the text.
    let width: CGFloat
    /// The transform of the text to the document, which finds the place on its path for the finger.
    let transform: CGAffineTransform
  }

  /// Whether a finger at a point of the view is on the handle of the selected text.
  private func isOnHandle(_ point: CGPoint) -> Bool {
    guard let handle = selectionFrame?.handle.applying(Self.pictureTransform(in: viewFrame.size)) else { return false }
    return hypot(point.x - handle.x, point.y - handle.y) < 22
  }

  /// The transform of the user space of the document to a view of a size, which shows the picture, 360 by 480, as large
  /// as it fits, in its center.
  nonisolated static func pictureTransform(in size: CGSize) -> CGAffineTransform {
    let scale = min(size.width / 360, size.height / 480)
    return CGAffineTransform(
      a: scale, b: 0, c: 0, d: scale, tx: (size.width - 360 * scale) / 2, ty: (size.height - 480 * scale) / 2)
  }

  /// What the finger that drags does.
  private enum Drag {
    /// It moves the selected text, from the place when it began.
    case move(start: Placement)
    /// It draws a box to add a text in.
    case box
    /// It changes the width that the lines of the selected text wrap in, from the width when it began.
    case width(start: CGFloat, old: CGFloat?)
    /// It moves the selected text along its path, from the place when it began.
    case path(old: TextPlace)
  }

  /// A change that undo puts back.
  private enum Change {
    /// A text was added, which undo removes.
    case added(SVGDocument.Element)
    /// The styled text of a text changed from the one before, with the selection before it, which undo selects again.
    case text(SVGDocument.Element, SVGStyledText, selection: Range<Int>)
    /// The width that the lines of a text wrap in changed from the one before, which is `nil` for a text whose lines
    /// don't wrap.
    case width(SVGDocument.Element, CGFloat?)
    /// A text was put on a path, moved along it or taken off it, from where it was before.
    case place(SVGDocument.Element, TextPlace)

    var element: SVGDocument.Element {
      switch self {
      case .added(let element), .text(let element, _, _), .width(let element, _), .place(let element, _): element
      }
    }
  }

  /// A picture in place of a photo: a sky, a sun and hills.
  private static let picture = #"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 480" font-family="Helvetica" font-weight="bold">
    <defs><linearGradient id="sky" x2="0" y2="1"><stop offset="0" stop-color="#4a90d9"/><stop offset="1" stop-color="#f5c27a"/></linearGradient></defs>
    <rect width="360" height="480" fill="url(#sky)"/>
    <circle cx="260" cy="150" r="50" fill="#ffd54a"/>
    <circle id="ring" cx="260" cy="150" r="62" fill="none"/>
    <text font-size="24" text-anchor="middle" fill="white"><textPath href="#ring" startOffset="75%">Good day</textPath></text>
    <path d="M0 360 Q90 280 180 350 T360 330 V480 H0 Z" fill="#3f7d4a"/>
    </svg>
    """#

  init() {
    #if os(macOS)
    // ⌘B, ⌘I and ⌘U change the selection, as the buttons do.
    editing.allowsEditingTextAttributes = true
    #endif
  }

  // MARK: - Selecting

  /// The text at a point of the view: a `text` element, or the one of a line that a `tspan` element is.
  private func text(at point: CGPoint) async -> SVGDocument.Element? {
    // The hit is the text, or a tspan in it: a line, a run, or a line in a paragraph of a text that wraps. A text on a
    // path has its characters in a textPath.
    var element = await document.element(at: point, tolerance: 8)
    while let current = element, ["tspan", "textPath"].contains(current.localName) { element = current.parent }
    return element?.localName == "text" ? element : nil
  }

  /// Edits the selected text where a finger taps it, selects another one, or adds a text where there's none.
  func tap(at point: CGPoint) async {
    let text = await text(at: point)
    if let edited = editing.element {
      // The tap before this one, which came just before it, began the editing, which a tap outside the text ends.
      if text != edited { editing.end() }
      return
    }
    if let text {
      if text == element {
        await editing.begin(text)
      } else {
        select(text)
      }
    } else if element != nil {
      // A tap outside the selected text deselects it.
      select(nil)
    } else {
      await addText(at: point)
    }
  }

  /// Edits the text at a point, or makes the lines of the selected text not wrap where its handle is.
  func doubleTap(at point: CGPoint) async {
    if isOnHandle(point), let element {
      guard let old = element.inlineSize else { return }
      element.inlineSize = nil
      register(.width(element, old))
      updateFrames()
      return
    }
    guard let text = await text(at: point) else { return }
    select(text)
    // As in Markup, the caret is at the end of the text.
    await editing.begin(text)
  }

  private func select(_ element: SVGDocument.Element?) {
    self.element = element
    if let element {
      read(element)
      hint =
        element.textPath != nil
        ? "Drag the handle along the path, or \(Self.tap.lowercased()) the text to type."
        : "Drag or turn the text, drag the handle to wrap it, or \(Self.tap.lowercased()) it to type."
    } else {
      hint = "\(Self.tap) to add text, drag to add a box of text, or \(Self.tap.lowercased()) a text to select it."
    }
    updateFrames()
  }

  // MARK: - Dragging and turning

  /// Follows a finger that touched a point of the view and is at another.
  func drag(from touch: CGPoint, to location: CGPoint) {
    if drag == nil { drag = beginDrag(at: touch) }
    switch drag {
    case .box:
      drawnBox = CGRect(
        x: min(touch.x, location.x), y: min(touch.y, location.y), width: abs(location.x - touch.x),
        height: abs(location.y - touch.y))
    case .move(let start):
      guard let element else { return }
      // The finger moves in the view, which shows the document at another scale.
      var placement = placements[element] ?? start
      placement.offset = CGPoint(
        x: start.offset.x + (location.x - touch.x) / scale, y: start.offset.y + (location.y - touch.y) / scale)
      place(element, placement)
    case .width(let start, _):
      changeWidth(from: start, by: CGSize(width: location.x - touch.x, height: location.y - touch.y))
    case .path:
      moveAlongPath(to: location)
    case nil:
      break
    }
  }

  /// What a finger that touched a point of the view drags: the handle, the selected text, or a box with nothing selected.
  private func beginDrag(at touch: CGPoint) -> Drag? {
    guard let element else { return .box }
    guard let selectionFrame else { return nil }
    if isOnHandle(touch) {
      return element.textPath == nil
        ? .width(start: element.inlineSize ?? selectionFrame.width, old: element.inlineSize)
        : .path(old: TextPlace(of: element, placement: placements[element]))
    }
    return .move(start: placements[element] ?? Placement())
  }

  /// Ends the drag where the finger left the view, or where the system canceled it, which adds no box. A drag that has
  /// ended doesn't end again.
  func endDrag(isCanceled: Bool = false) {
    let ended = drag
    let box = drawnBox
    drag = nil
    drawnBox = nil
    switch ended {
    case .box:
      // A short drag adds no box.
      guard !isCanceled, let box, box.width >= 30 else { return }
      let x = anchor == "middle" ? box.midX : anchor == "end" ? box.maxX : box.minX
      // The first line is below the top of the box by about the ascent of the font.
      let baseline = CGPoint(x: x, y: box.minY + 0.8 * CGFloat(fontSize) * scale)
      Task { await addText(at: baseline, width: box.width / scale) }
    case .width(_, let old):
      if let element, element.inlineSize != old { register(.width(element, old)) }
    case .path(let old):
      if let element, element.textPath != old.path { register(.place(element, old)) }
    case .move, nil:
      break
    }
  }

  /// Changes the width that the lines of the selected text wrap in, as the finger moves the handle along the text.
  private func changeWidth(from start: CGFloat, by translation: CGSize) {
    guard let element else { return }
    let angle = (placements[element]?.angle ?? 0) * .pi / 180
    // How far the finger moved along the text, in its user space.
    let along = (translation.width * cos(angle) + translation.height * sin(angle)) / scale
    // The handle is on the side that moves: the right one, or the left one for text that ends at its x. Text centered
    // on its x grows on both sides.
    let anchor = element.attribute("text-anchor") ?? "start"
    let change = anchor == "end" ? -along : anchor == "middle" ? 2 * along : along
    element.inlineSize = max(20, start + change)
    updateFrames()
  }

  /// Moves the selected text along its path to the place that's closest to the finger, and to the other side of the path
  /// where the finger is away from the path there.
  private func moveAlongPath(to location: CGPoint) {
    guard let element, var path = element.textPath, let selectionFrame else { return }
    let transform = selectionFrame.transform.concatenating(Self.pictureTransform(in: viewFrame.size))
    guard
      let position = element.textPathPosition(
        closestTo: location.applying(transform.inverted()), sideTolerance: 24 / scale)
    else { return }
    path.startOffset = position.startOffset
    path.side = position.side
    element.textPath = path
    updateFrames()
  }

  /// Turns the selected text by an angle in degrees since the fingers touched.
  func turn(by angle: CGFloat) {
    guard let element else { return }
    var placement = placements[element] ?? Placement()
    let start = startAngle ?? placement.angle
    startAngle = start
    placement.angle = start + angle
    place(element, placement)
  }

  func endTurn() {
    startAngle = nil
  }

  // MARK: - Texts

  /// The points of the view in a unit of the document, for the moves of the fingers.
  private var scale: CGFloat {
    Self.pictureTransform(in: viewFrame.size).a
  }

  private func addText(at point: CGPoint, width: CGFloat? = nil) async {
    guard let root = document.rootElement, let transform = await root.transformToView() else { return }
    let location = point.applying(transform.inverted())
    let text = document.createElement("text")
    text.setAttribute("x", to: "\(Int(location.x))")
    text.setAttribute("y", to: "\(Int(location.y))")
    try? root.append(text)
    register(.added(text))
    // The text gets the style of the controls.
    element = text
    text.setAttribute("fill", to: fillValue)
    applyFontSize()
    applyAnchor()
    applyOutline()
    select(text)
    text.inlineSize = width
    await editing.begin(text)
  }

  /// Sets the placement of a text with its `transform` attribute. The document is small, so the text is moved as the
  /// fingers move; a large document moves a stand-in instead, as the drag demonstration does.
  private func place(_ element: SVGDocument.Element, _ placement: Placement?) {
    placements[element] = placement
    if let placement {
      element.setAttribute("transform", to: placement.attribute)
    } else {
      element.removeAttribute("transform")
    }
    updateFrames()
  }

  /// Puts the selected text on the circle around the sun, or takes it off its path, which leaves it where it started.
  func togglePath() {
    guard let element else { return }
    let old = TextPlace(of: element, placement: placements[element])
    if element.textPath != nil {
      element.textPath = nil
    } else {
      guard let ring = document.element(id: "ring") else { return }
      // The text starts, is centered or ends where its anchor is, and leaves the place that it was moved to. A circle
      // begins at its right and goes clockwise, so its upper half is the second half of its length.
      let anchor = element.attribute("text-anchor") ?? "start"
      element.textPath = SVGTextPath(shape: ring, startOffset: anchor == "end" ? 1 : anchor == "middle" ? 0.75 : 0.5)
      place(element, nil)
    }
    register(.place(element, old))
    if editing.element == nil {
      select(element)
    } else {
      updateFrames()
    }
  }

  /// Removes a text, and deselects it.
  private func remove(_ element: SVGDocument.Element) {
    element.remove()
    placements[element] = nil
    // Undo can't put back the changes of a text that was removed.
    undoStack.removeAll { $0.element == element }
    canUndo = !undoStack.isEmpty
    select(nil)
  }

  // MARK: - Editing

  /// Shows the style of a text whose editing began.
  func editingDidBegin(_ element: SVGDocument.Element) {
    self.element = element
    read(element)
    selectionFrame = nil
    showsCount = false
    hint = "Type. \(Self.tap) outside the text to finish."
    updateFrames()
  }

  /// Remembers a change of the edited text, which undo puts back with the selection before it.
  func textDidChange(_ change: SVGTextChange) {
    register(.text(change.element, change.oldText, selection: change.oldSelection))
  }

  /// Shows the count of the edited text after it changed, also while the keyboard composes characters.
  func editedTextDidChange() {
    showsCount = true
    updateFrames()
  }

  /// Removes a text that is left empty, and selects one with text.
  func editingDidEnd(_ element: SVGDocument.Element) {
    guard element.isConnected else { return }
    if element.textContent.isEmpty {
      remove(element)
    } else {
      select(element)
    }
  }

  /// Moves the picture up as far as the keyboard would cover the edited text, with a margin, and back when it wouldn't.
  func avoidKeyboard() {
    var shift: CGFloat = 0
    if let keyboardTop, let text = editing.textFrame, let caret = editing.caretFrame {
      shift = min(0, keyboardTop - 16 - viewFrame.minY - text.maxY)
      // A tall text, such as a box whose lines wrap, moves only as far as its top stays in the view, unless the caret
      // would be under the keyboard.
      shift = min(max(shift, min(-text.minY, 0)), min(0, keyboardTop - 16 - viewFrame.minY - caret.maxY))
    }
    guard shift != self.shift else { return }
    withAnimation(.easeInOut(duration: 0.25)) { self.shift = shift }
  }

  // MARK: - Undo

  private func register(_ change: Change) {
    undoStack.append(change)
    canUndo = true
  }

  /// Puts the latest change of a text back: its text before, or no text where it was added.
  func undo() {
    guard let change = undoStack.popLast() else { return }
    canUndo = !undoStack.isEmpty
    switch change {
    case .added(let element):
      // The end of the editing removes a text that is empty.
      if editing.element == element { editing.end() }
      if element.isConnected { remove(element) }
    case .text(let element, let oldText, let selection):
      element.setStyledText(oldText, selecting: selection)
    case .width(let element, let oldWidth):
      element.inlineSize = oldWidth
    case .place(let element, let oldPlace):
      oldPlace.apply(to: element)
      place(element, oldPlace.placement)
    }
    updateFrames()
  }

  // MARK: - Style

  /// The fill of the controls as an SVG color.
  private var fillValue: String {
    let color = fill.resolve(in: EnvironmentValues())
    let values = [color.red, color.green, color.blue].map { String(Int(($0 * 255).rounded())) }
    return "rgb(\(values.joined(separator: ", ")))"
  }

  /// Sets the fill of the selection while a text is edited, or of the selected text otherwise.
  func applyFill() {
    if editing.element != nil {
      editing.setAttribute("fill", to: fillValue)
    } else {
      element?.setAttribute("fill", to: fillValue)
    }
  }

  /// Sets the size of the selected text.
  func applyFontSize() {
    element?.setAttribute("font-size", to: "\(fontSize)")
    updateFrames()
  }

  /// Sets the alignment of the selected text.
  func applyAnchor() {
    element?.setAttribute("text-anchor", to: anchor)
    updateFrames()
  }

  /// Outlines the selected text, or removes its outline.
  func applyOutline() {
    guard let element else { return }
    let outline = [("stroke", "black"), ("stroke-width", "4"), ("stroke-linejoin", "round"), ("paint-order", "stroke")]
    for (name, value) in outline {
      if outlined {
        element.style.setProperty(name, to: value)
      } else {
        element.style.removeProperty(name)
      }
    }
  }

  /// A style that the buttons set and remove.
  enum Style {
    case bold, italic, underline
  }

  /// Sets a style of the selection while a text is edited, or of the selected text otherwise, or removes it where all of
  /// it has the style.
  func toggle(_ style: Style) {
    guard editing.element == nil else {
      // The editing toggles the selection as it looks, also where the text inherits the style.
      switch style {
      case .bold: editing.toggleBold()
      case .italic: editing.toggleItalic()
      case .underline: editing.toggleUnderline()
      }
      return
    }
    guard let element else { return }
    let (name, value) =
      switch style {
      case .bold: ("font-weight", "bold")
      case .italic: ("font-style", "italic")
      case .underline: ("text-decoration", "underline")
      }
    if element.attribute(name) == value {
      element.removeAttribute(name)
    } else {
      element.setAttribute(name, to: value)
    }
    updateFrames()
  }

  /// Shows the style of a text in the controls, which leaves the text as it is.
  func read(_ element: SVGDocument.Element) {
    fontSize = Int(element.attribute("font-size") ?? "") ?? fontSize
    anchor = element.attribute("text-anchor") ?? anchor
    outlined = element.computedStyle.property("stroke") != "none"
    // The computed value of a color is such as `rgb(255, 255, 255)`.
    if let value = element.computedStyle.property("fill"), value.hasPrefix("rgb(") {
      let numbers = value.dropFirst(4).dropLast().split(separator: ",").compactMap {
        Double($0.trimmingCharacters(in: .whitespaces))
      }
      if numbers.count == 3 {
        fill = Color(red: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255)
      }
    }
  }

  // MARK: - Frames

  /// Finds the frame of the selected text, or the box of the edited one, after the text or the view changed.
  func updateFrames() {
    frameSearches.latest += 1
    let search = frameSearches.latest
    let edited = editing.element
    let selected = element
    Task {
      let editFrame = if let edited { await editFrame(of: edited) } else { [CGPoint]?.none }
      let selectionFrame =
        if edited == nil, let selected { await selectionFrame(of: selected) } else { SelectionFrame?.none }
      guard search > frameSearches.shown, edited == editing.element, selected == element else { return }
      frameSearches.shown = search
      self.editFrame = editFrame
      self.selectionFrame = selectionFrame
      avoidKeyboard()
    }
  }

  /// The rectangle of the outlines of the glyphs of a text. The bounding box spans the ascent and the descent of the
  /// font, which leaves more room below the letters than above them. The outlines give the same room on each side, and
  /// a text of spaces, which has no outlines, keeps its bounding box.
  private func glyphBox(of element: SVGDocument.Element, in box: CGRect) async -> CGRect {
    let outlines = await element.path()?.boundingBoxOfPath ?? .null
    return outlines.isNull || outlines.isEmpty ? box : outlines
  }

  /// The left side of the box that the lines of a text wrap in, from where its anchor puts it.
  private func left(of element: SVGDocument.Element, x: CGFloat, width: CGFloat) -> CGFloat {
    switch element.attribute("text-anchor") {
    case "middle": x - width / 2
    case "end": x - width
    default: x
    }
  }

  /// The transform of a text to the user space of the document.
  private func transformToDocument(of element: SVGDocument.Element) async -> CGAffineTransform? {
    // The document has no transform between them but the ones of the text.
    guard let root = document.rootElement, let transform = await element.transformToView(),
      let rootTransform = await root.transformToView()
    else { return nil }
    return transform.concatenating(rootTransform.inverted())
  }

  private func corners(of frame: CGRect, applying transform: CGAffineTransform) -> [CGPoint] {
    [
      CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
      CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY),
    ].map { $0.applying(transform) }
  }

  /// The frame of a text: the box around the outlines of its glyphs with its transform. A text without characters,
  /// which undo can leave, has none.
  private func selectionFrame(of element: SVGDocument.Element) async -> SelectionFrame? {
    guard !element.textContent.isEmpty, let box = await element.boundingBox(),
      let transform = await transformToDocument(of: element)
    else { return nil }
    let glyphs = await glyphBox(of: element, in: box)
    // A text turns about its center, which is found once, before it's moved or turned.
    if placements[element] == nil {
      placements[element] = Placement(center: CGPoint(x: box.midX, y: box.midY))
    }
    // The frame of a text whose lines wrap is as wide as the width that they wrap in.
    var area = glyphs
    if let width = element.inlineSize, let x = Double(element.attribute("x") ?? "") {
      area = CGRect(x: left(of: element, x: x, width: width), y: glyphs.minY, width: width, height: glyphs.height)
    }
    let frame = area.insetBy(dx: -6, dy: -6)
    // The handle is beside the first line, so that it stays on the screen when the text is long. The one of a text on a
    // path is on the path, where the text starts.
    let handle =
      element.textPath.flatMap { element.textPathPoint(at: $0.startOffset)?.location }
      ?? CGPoint(
        x: element.attribute("text-anchor") == "end" ? frame.minX : frame.maxX, y: min(frame.midY, frame.minY + 24))
    return SelectionFrame(
      corners: corners(of: frame, applying: transform), handle: handle.applying(transform),
      width: element.inlineSize ?? glyphs.width, transform: transform)
  }

  /// The corners of the box of the edited text whose lines wrap in a width: as wide as the width and as tall as its
  /// lines. A text whose lines don't wrap has no box.
  private func editFrame(of element: SVGDocument.Element) async -> [CGPoint]? {
    guard let box = await element.boundingBox(), let transform = await transformToDocument(of: element),
      let width = element.inlineSize, let x = Double(element.attribute("x") ?? ""),
      let y = Double(element.attribute("y") ?? "")
    else { return nil }
    // An empty text is as tall as a line of capitals of its font.
    let glyphs = await glyphBox(of: element, in: box)
    let capitals = 0.72 * (Double(element.attribute("font-size") ?? "") ?? 16)
    let lines = glyphs.height > 0 ? glyphs : CGRect(x: x, y: y - capitals, width: 0, height: capitals)
    let frame = CGRect(x: left(of: element, x: x, width: width), y: lines.minY, width: width, height: lines.height)
    return corners(of: frame.insetBy(dx: -6, dy: -6), applying: transform)
  }
}

extension SVGTextEditing {
  /// The rectangle around the edited text and the caret at its end in the coordinates of the view, or `nil` while no
  /// text is edited.
  var textFrame: CGRect? {
    guard let count = text?.count, let characters = frame(of: 0..<count), let end = frame(of: count..<count) else {
      return nil
    }
    return characters.union(end)
  }
}

/// Where a text is moved and how far it's turned, which its `transform` attribute has.
struct Placement {
  var offset = CGPoint.zero
  /// The angle in degrees, about the center of the text.
  var angle: CGFloat = 0
  /// The center of the text in its user space, without the transform, which it turns about.
  var center = CGPoint.zero

  var attribute: String {
    "translate(\(offset.x) \(offset.y)) rotate(\(angle) \(center.x) \(center.y))"
  }
}

/// Where a text is: the path that it's on, or the lines, the width and the place that it has without one, which taking
/// it off a path doesn't bring back.
struct TextPlace {
  let path: SVGTextPath?
  let text: SVGStyledText?
  let x: String?
  let y: String?
  let width: CGFloat?
  let placement: Placement?

  @MainActor
  init(of element: SVGDocument.Element, placement: Placement?) {
    path = element.textPath
    text = element.styledText
    x = element.attribute("x")
    y = element.attribute("y")
    width = element.inlineSize
    self.placement = placement
  }

  /// Puts a text back in the place, without its placement.
  @MainActor
  func apply(to element: SVGDocument.Element) {
    element.textPath = path
    guard path == nil else { return }
    for (name, value) in [("x", x), ("y", y)] {
      if let value { element.setAttribute(name, to: value) } else { element.removeAttribute(name) }
    }
    element.inlineSize = width
    if let text { element.setStyledText(text) }
  }
}
