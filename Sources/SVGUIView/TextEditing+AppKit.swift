#if !canImport(UIKit)
public import AppKit
import SVGCore

/// What a person moves the caret over, and selects with more than one click.
enum TextUnit {
  case character, word, line, paragraph, document
}

// What the editing needs of AppKit.
extension TextEditingSession {
  /// The caret turns when the view shows the selection, which it does after every change.
  func turnCaret() {}

  // MARK: - What the input method is told

  func textWillChange() {}

  /// An app changed the text, so the input method forgets the characters that it composes.
  func textDidChange() {
    view?.inputContext?.discardMarkedText()
  }

  func selectionWillChange() {}

  func selectionDidChange() {
    view?.inputContext?.invalidateCharacterCoordinates()
  }

  /// Draws the caret, the selection and the line under the characters that are converted where they are now.
  func showSelection() {
    guard let view, hasBegun || caretView.superview != nil else { return }
    view.updateSelectedFont()
    let isActive = view.window?.isKeyWindow == true && view.window?.firstResponder === view
    let caret = view.caret(at: selection.lowerBound, in: self)
    let turned = CGPoint(x: caret.rect.midX, y: caret.rect.midY).applying(caret.transform)
    // The bar of the caret is upright before it's turned, and lies across a vertical line.
    let length = isVertical ? caret.rect.width : caret.rect.height
    let angle = atan2(caret.transform.b, caret.transform.a) + (isVertical ? .pi / 2 : 0)
    caretView.frameCenterRotation = 0
    caretView.frame = CGRect(x: turned.x - 1, y: turned.y - length / 2, width: 2, height: length)
    caretView.frameCenterRotation = angle * 180 / .pi
    caretView.displayMode = selection.isEmpty && view.window?.firstResponder === view ? .automatic : .hidden

    let area = CGMutablePath()
    for rect in view.selectedRects(of: selection, in: self) { area.addRect(rect.rect, transform: rect.transform) }
    let clauses = CGMutablePath()
    if let marked {
      for clause in convertedClauses {
        let range = (marked.lowerBound + clause.lowerBound)..<(marked.lowerBound + clause.upperBound)
        clauses.addPath(view.underline(of: range.clamped(to: marked), in: self))
      }
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for layer in [selectionLayer, clauseLayer, markLayer] { layer.contentsScale = view.displayScale }
    // The marked characters show what's converted with the line under them, as in a text view.
    selectionLayer.path = marked == nil ? area : nil
    clauseLayer.path = clauses
    view.effectiveAppearance.performAsCurrentDrawingAppearance {
      // The selection is over the document, so it lets the characters through.
      let color = isActive ? NSColor.controlAccentColor : .systemGray
      selectionLayer.fillColor = color.withAlphaComponent(0.3).cgColor
      markLayer.strokeColor = NSColor.controlAccentColor.cgColor
      clauseLayer.strokeColor = NSColor.controlAccentColor.cgColor
    }
    CATransaction.commit()
    view.inputContext?.invalidateCharacterCoordinates()
    view.window?.invalidateCursorRects(for: view)
  }

  // MARK: - Offsets in UTF-16 code units, which AppKit counts in

  /// The number of UTF-16 code units before an offset of the text.
  func utf16Offset(_ offset: Int) -> Int {
    text.prefix(offset).reduce(0) { $0 + $1.utf16.count }
  }

  func utf16Range(_ range: Range<Int>) -> NSRange {
    let start = utf16Offset(range.lowerBound)
    return NSRange(location: start, length: text[range].reduce(0) { $0 + $1.utf16.count })
  }

  /// The characters that a range in UTF-16 code units has a part of, or `nil` if it isn't a range in the text.
  func characters(in range: NSRange) -> Range<Int>? {
    guard range.location != NSNotFound, range.location >= 0, range.length >= 0 else { return nil }
    var units = 0
    var start: Int?
    for (offset, character) in text.enumerated() {
      let next = units + character.utf16.count
      if start == nil, range.location < next { start = offset }
      if let start, range.location + range.length <= units { return start..<max(start, offset) }
      units = next
    }
    return (start ?? text.count)..<text.count
  }
}

extension TextEditingSession {
  /// The selection is gray while the window doesn't get the keys.
  @objc func windowDidChangeKey() {
    showSelection()
  }
}

// MARK: - Beginning and ending

extension SVGUIView {
  /// Shows the caret and the selection for the editing of a text, and takes the keys.
  func beginInput(of session: TextEditingSession) {
    // The selection is over the document, and the caret over the selection.
    for (position, layer) in [session.selectionLayer, session.markLayer, session.clauseLayer].enumerated() {
      layer.zPosition = CGFloat(position + 1)
      viewLayer.addSublayer(layer)
    }
    session.markLayer.lineWidth = 1
    session.clauseLayer.fillColor = nil
    session.clauseLayer.lineWidth = 2
    session.caretView.displayMode = .hidden
    addSubview(session.caretView)
    session.caretView.layer?.zPosition = 4
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      NotificationCenter.default.addObserver(
        session, selector: #selector(TextEditingSession.windowDidChangeKey), name: name, object: window)
    }
    window?.makeFirstResponder(self)
    session.showSelection()
  }

  /// Hides the caret and the selection.
  func endInput(of session: TextEditingSession) {
    inputContext?.discardMarkedText()
    NotificationCenter.default.removeObserver(session)
    session.caretView.removeFromSuperview()
    session.selectionLayer.removeFromSuperlayer()
    session.clauseLayer.removeFromSuperlayer()
    window?.invalidateCursorRects(for: self)
  }

  /// Gives up the keys after the editing ended.
  func stopTakingKeys() {
    guard let window, window.firstResponder === self else { return }
    window.makeFirstResponder(nil)
  }

  /// The view draws the caret itself, which stays while the input method marks characters.
  func reactivateDisplay(of _: TextEditingSession) {}

  /// How far from the caret a click is still on it.
  static var caretReach: CGFloat { 4 }

  /// The selection has no handles on a Mac.
  func isOnSelectionHandle(_: CGPoint) -> Bool { false }

  /// The view takes the keys while it edits text.
  override public var acceptsFirstResponder: Bool { isEditingText }

  override public func becomeFirstResponder() -> Bool {
    defer { showSelectionAfterFocusChange() }
    return super.becomeFirstResponder()
  }

  /// The editing goes on without the keys, such as while a person types into another field, and a click on the text
  /// takes them again. The characters that the input method composes are committed.
  override public func resignFirstResponder() -> Bool {
    guard super.resignFirstResponder() else { return false }
    commitMarkedText()
    showSelectionAfterFocusChange()
    return true
  }

  /// Shows the caret or hides it, after the window has changed its first responder.
  private func showSelectionAfterFocusChange() {
    guard isEditingText else { return }
    Task { @MainActor [weak self] in self?.textEditing?.showSelection() }
  }

  override public func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    textEditing?.showSelection()
  }

  /// Commits the characters that the input method composes as they are, which it forgets.
  func commitMarkedText() {
    guard textEditing?.marked != nil else { return }
    inputContext?.discardMarkedText()
    unmarkText()
  }

  // MARK: - The mouse

  /// The pointer is an I-beam over the text that is edited.
  override public func resetCursorRects() {
    super.resetCursorRects()
    guard let session = textEditing, session.hasBegun else { return }
    let area = editedTextArea(of: session)
    addCursorRect(
      area.rect.applying(area.transform).intersection(bounds),
      cursor: session.isVertical ? .iBeamCursorForVerticalLayout : .iBeam)
  }

  /// Moves the caret to a click, or selects the word of a double click and the paragraph of a triple click, and returns
  /// whether the click is on the text. A click outside the text ends the editing, unless the delegate keeps it.
  func clickEditedText(with event: NSEvent) -> Bool {
    guard let session = textEditing, session.hasBegun else { return false }
    let point = convert(event.locationInWindow, from: nil)
    if isOutsideEditedText(point, of: session),
      textEditingDelegate?.svgView(self, shouldEndTextEditingAt: point) ?? true
    {
      endTextEditing()
      return false
    }
    if window?.firstResponder !== self { window?.makeFirstResponder(self) }
    // A click on the characters that the input method composes can be for it.
    if session.marked != nil, inputContext?.handleEvent(event) == true { return true }
    commitMarkedText()
    guard textEditing === session, let caret = closestOffset(to: point, in: 0..<(session.text.count + 1)) else {
      return true
    }
    let unit: TextUnit = event.clickCount == 1 ? .character : event.clickCount == 2 ? .word : .paragraph
    if event.modifierFlags.contains(.shift) {
      // The end of the selection that is farther from the click stays.
      let range = session.selection
      let anchor =
        currentEnds(of: session)?.anchor
        ?? (abs(caret - range.lowerBound) < abs(caret - range.upperBound) ? range.upperBound : range.lowerBound)
      session.drag = (.character, anchor..<anchor)
      select(from: anchor, to: caret)
      return true
    }
    let origin =
      unit == .character ? caret..<caret : self.range(of: unit, around: characterOffset(at: point, in: session))
    session.drag = (unit, origin)
    select(from: origin.lowerBound, to: origin.upperBound)
    return true
  }

  override public func mouseDragged(with event: NSEvent) {
    guard let session = textEditing, let drag = session.drag else {
      super.mouseDragged(with: event)
      return
    }
    autoscroll(with: event)
    let point = convert(event.locationInWindow, from: nil)
    let target: Range<Int>
    if let end = offset(outsideLinesAt: point, in: session) {
      target = end..<end
    } else if drag.unit == .character {
      guard let caret = closestOffset(to: point, in: 0..<(session.text.count + 1)) else { return }
      target = caret..<caret
    } else {
      target = range(of: drag.unit, around: characterOffset(at: point, in: session))
    }
    if target.lowerBound < drag.origin.lowerBound {
      select(from: drag.origin.upperBound, to: target.lowerBound)
    } else {
      select(from: drag.origin.lowerBound, to: max(target.upperBound, drag.origin.upperBound))
    }
  }

  override public func mouseUp(with event: NSEvent) {
    guard let session = textEditing, session.drag != nil else {
      super.mouseUp(with: event)
      return
    }
    session.drag = nil
  }

  /// The start of the text for a point before its first line, or the end for one after its last line, or `nil` for a
  /// point beside its lines, as a drag in a text view selects. The lines of a text on a path have no such sides.
  private func offset(outsideLinesAt point: CGPoint, in session: TextEditingSession) -> Int? {
    guard !session.isOnPath else { return nil }
    let area = editedTextArea(of: session)
    let local = point.applying(area.transform.inverted())
    let (before, after) =
      session.isVertical
      ? (local.x < area.rect.minX, local.x > area.rect.maxX) : (local.y < area.rect.minY, local.y > area.rect.maxY)
    guard before || after else { return nil }
    // The area of lines that go up is turned by a half turn more, so that their first line is on its right too.
    let startsAtRight =
      session.isVertical && (StyledTextContent.linesGoLeft(session.element) || StyledTextContent.goesUp(session.element))
    return before != startsAtRight ? 0 : session.text.count
  }

  /// The offset of the character that is the closest to a point.
  func characterOffset(at point: CGPoint, in session: TextEditingSession) -> Int {
    guard let caret = closestOffset(to: point, in: 0..<(session.text.count + 1)) else { return 0 }
    func distance(_ offset: Int) -> CGFloat {
      guard session.text.indices.contains(offset) else { return .infinity }
      return selectedRects(of: offset..<(offset + 1), in: session).map { $0.squaredDistance(to: point) }.min()
        ?? .infinity
    }
    return caret > 0 && distance(caret - 1) < distance(caret) ? caret - 1 : caret
  }

  // MARK: - The keys

  override public func keyDown(with event: NSEvent) {
    guard let session = textEditing, session.hasBegun else {
      super.keyDown(with: event)
      return
    }
    NSCursor.setHiddenUntilMouseMoves(true)
    guard !toggleAttribute(with: event) else { return }
    interpretKeyEvents([Self.arrowKeyAlongLines(event, in: session)])
  }

  /// The event of an arrow key as AppKit reads it for vertical text, whose lines it takes to go from right to left: the
  /// left and the right arrow change places where the lines go from left to right.
  private static func arrowKeyAlongLines(_ event: NSEvent, in session: TextEditingSession) -> NSEvent {
    let left = 123 as UInt16
    let right = 124 as UInt16
    guard session.isVertical, event.keyCode == left || event.keyCode == right,
      !StyledTextContent.linesGoLeft(session.element)
    else { return event }
    let isLeft = event.keyCode == left
    let key = String(UnicodeScalar(isLeft ? NSRightArrowFunctionKey : NSLeftArrowFunctionKey).map(Character.init) ?? " ")
    return NSEvent.keyEvent(
      with: event.type, location: event.locationInWindow, modifierFlags: event.modifierFlags,
      timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil, characters: key,
      charactersIgnoringModifiers: key, isARepeat: event.isARepeat, keyCode: isLeft ? right : left) ?? event
  }

  /// Does what the key bindings of the person give for a key, as a text view does.
  override public func doCommand(by selector: Selector) {
    guard textEditing != nil, perform(command: NSStringFromSelector(selector)) else {
      super.doCommand(by: selector)
      return
    }
  }

  /// Where a command moves the caret to.
  private enum Direction {
    case left, right, backward, forward, up, down
  }

  /// What the commands that move the caret move it over, by their names, which `AndModifySelection:` follows in the ones
  /// that extend the selection.
  private static let movements: [String: (TextUnit, Direction)] = [
    "moveLeft": (.character, .left), "moveRight": (.character, .right),
    "moveBackward": (.character, .backward), "moveForward": (.character, .forward),
    "moveUp": (.line, .up), "moveDown": (.line, .down),
    "moveWordLeft": (.word, .left), "moveWordRight": (.word, .right),
    "moveWordBackward": (.word, .backward), "moveWordForward": (.word, .forward),
    "moveToLeftEndOfLine": (.line, .left), "moveToRightEndOfLine": (.line, .right),
    "moveToBeginningOfLine": (.line, .backward), "moveToEndOfLine": (.line, .forward),
    "moveToBeginningOfParagraph": (.paragraph, .backward), "moveToEndOfParagraph": (.paragraph, .forward),
    "moveParagraphBackward": (.paragraph, .up), "moveParagraphForward": (.paragraph, .down),
    "moveToBeginningOfDocument": (.document, .backward), "moveToEndOfDocument": (.document, .forward),
  ]

  /// What the commands that delete text delete without a selection.
  private static let deletions: [String: (TextUnit, Direction)] = [
    "deleteBackward:": (.character, .backward), "deleteForward:": (.character, .forward),
    "deleteWordBackward:": (.word, .backward), "deleteWordForward:": (.word, .forward),
    "deleteToBeginningOfLine:": (.line, .backward), "deleteToEndOfLine:": (.line, .forward),
    "deleteToBeginningOfParagraph:": (.paragraph, .backward), "deleteToEndOfParagraph:": (.paragraph, .forward),
  ]

  /// Does a command of a key, and returns whether the view has such a command.
  private func perform(command: String) -> Bool {
    guard let session = textEditing else { return false }
    let extending = "AndModifySelection:"
    if command.hasSuffix(extending), let (unit, direction) = Self.movements[String(command.dropLast(extending.count))] {
      extendSelection(by: unit, direction, in: session)
      return true
    }
    if let (unit, direction) = Self.movements[String(command.dropLast())] {
      moveCaret(by: unit, direction, in: session)
      return true
    }
    if let (unit, direction) = Self.deletions[command] {
      delete(unit, direction, in: session)
      return true
    }
    switch command {
    case "insertNewline:", "insertLineBreak:", "insertNewlineIgnoringFieldEditor:", "insertParagraphSeparator:":
      type("\n")
    case "insertTab:", "insertTabIgnoringFieldEditor:":
      type("\t")
    case "deleteBackwardByDecomposingPreviousCharacter:":
      let scalars = session.text.prefix(session.selection.lowerBound).last.map {
        String($0).decomposedStringWithCanonicalMapping.unicodeScalars
      }
      guard session.selection.isEmpty, let scalars, scalars.count > 1, scalars.last?.properties.canonicalCombiningClass != .notReordered
      else {
        delete(.character, .backward, in: session)
        break
      }
      let caret = session.selection.lowerBound
      let rest = String(String.UnicodeScalarView(scalars.dropLast())).precomposedStringWithCanonicalMapping
      replace((caret - 1)..<caret, with: Array(rest), selection: caret..<caret, marked: nil)
    default:
      return false
    }
    return true
  }

  // MARK: - Moving the caret

  /// Selects the characters between an end that stays and one that moves.
  func select(from anchor: Int, to head: Int) {
    guard let session = textEditing else { return }
    changeSelection(to: min(anchor, head)..<max(anchor, head))
    session.ends = (anchor, head)
  }

  /// The ends of the selection that a person extended last, or `nil` if the selection changed since then.
  private func currentEnds(of session: TextEditingSession) -> (anchor: Int, head: Int)? {
    guard let ends = session.ends, min(ends.anchor, ends.head) == session.selection.lowerBound,
      max(ends.anchor, ends.head) == session.selection.upperBound
    else { return nil }
    return ends
  }

  private func moveCaret(by unit: TextUnit, _ direction: Direction, in session: TextEditingSession) {
    let selection = session.selection
    let goesForward = isForward(direction, unit, from: selection.upperBound, in: session)
    // A selection collapses to its end in the direction, and the caret moves on from there by more than a character.
    let start = goesForward ? selection.upperBound : selection.lowerBound
    if unit == .character, !selection.isEmpty {
      select(from: start, to: start)
      return
    }
    let target = offset(from: start, by: unit, direction, in: session)
    select(from: target.offset, to: target.offset)
    session.goal = target.goal.map { ($0, target.offset) }
  }

  private func extendSelection(by unit: TextUnit, _ direction: Direction, in session: TextEditingSession) {
    let selection = session.selection
    // The end of a selection that wasn't extended before moves, as in a text view.
    let (anchor, head) = currentEnds(of: session) ?? (selection.lowerBound, selection.upperBound)
    let target = offset(from: head, by: unit, direction, selects: true, in: session)
    // Past the end that stays, the selection keeps its characters as it grows by words, lines and more, as in a text
    // view: the end that moved stays from then on.
    let passes = (head - anchor).signum() * (target.offset - anchor).signum() < 0
    let keeps = passes && unit != .character && target.goal == nil
    select(from: keeps ? head : anchor, to: target.offset)
    session.goal = target.goal.map { ($0, target.offset) }
  }

  private func delete(_ unit: TextUnit, _ direction: Direction, in session: TextEditingSession) {
    var range = session.marked ?? session.selection
    if range.isEmpty {
      let caret = range.lowerBound
      var target = offset(from: caret, by: unit, direction, selects: true, in: session).offset
      // At the end of a line, its line feed is deleted.
      if target == caret, direction == .forward, unit == .line || unit == .paragraph {
        target = min(caret + 1, session.text.count)
      }
      range = min(caret, target)..<max(caret, target)
    }
    guard !range.isEmpty else { return }
    replace(range, with: [], selection: range.lowerBound..<range.lowerBound, marked: nil)
  }

  /// Whether a direction goes to the characters after an offset, which the left does in text from right to left. In
  /// vertical text, the left is the top, which the lines of `sideways-lr` go to.
  private func isForward(
    _ direction: Direction, _ unit: TextUnit, from offset: Int, in session: TextEditingSession
  ) -> Bool {
    switch direction {
    case .forward, .down: return true
    case .backward, .up: return false
    case .left, .right:
      let goesUp = !session.isOnPath && StyledTextContent.goesUp(session.element)
      let isRightToLeft =
        unit == .line
        ? (session.element.computedStyle.property("direction") == "rtl") != goesUp : isRightToLeftText(at: offset, in: session)
      return (direction == .right) != isRightToLeft
    }
  }

  /// Whether the character at an offset, or the one before it at the end of a line, goes on to the left of its line.
  private func isRightToLeftText(at offset: Int, in session: TextEditingSession) -> Bool {
    guard !session.isOnPath else { return false }
    let text = session.text
    let index = offset < text.count && text[offset] != "\n" ? offset : offset - 1
    guard text.indices.contains(index), text[index] != "\n" else { return false }
    let rendered = index - text[..<index].count(where: { $0 == "\n" })
    guard let characters = session.layout?.characters, characters.indices.contains(rendered),
      let character = characters[rendered]
    else { return false }
    return session.isVertical ? character.end.y < character.start.y : character.end.x < character.start.x
  }

  /// Where the caret goes from an offset, and where along its line it stays if it moves over lines.
  ///
  /// - Parameter selects: Whether the characters up to there are selected or deleted, so that the end of a line that
  ///   wraps is after its last character, where a caret would be at the start of the next line.
  private func offset(
    from offset: Int, by unit: TextUnit, _ direction: Direction, selects: Bool = false, in session: TextEditingSession
  ) -> (offset: Int, goal: CGFloat?) {
    let count = session.text.count
    let forward = isForward(direction, unit, from: offset, in: session)
    switch (unit, direction) {
    case (.character, _):
      return (min(max(offset + (forward ? 1 : -1), 0), count), nil)
    case (.word, _):
      return (wordEnd(from: offset, forward: forward, in: session), nil)
    case (.line, .up), (.line, .down):
      let goal =
        session.goal.flatMap { $0.head == offset ? $0.position : nil } ?? positionAlongLine(of: offset, in: session)
      return (self.offset(inLineFrom: offset, forward: forward, closestTo: goal, in: session), goal)
    case (.line, _):
      let line = line(at: offset, in: session)
      guard forward else { return (line.lowerBound, nil) }
      let wraps = line.upperBound < count && session.text[line.upperBound] != "\n"
      return (wraps && !selects ? max(line.upperBound - 1, line.lowerBound) : line.upperBound, nil)
    case (.paragraph, _):
      let paragraph = paragraph(at: offset, in: session)
      let end = forward ? paragraph.upperBound : paragraph.lowerBound
      // The commands that go on over paragraphs pass the line feed.
      guard end == offset, direction == .up || direction == .down else { return (end, nil) }
      let next = min(max(offset + (forward ? 1 : -1), 0), count)
      let other = self.paragraph(at: next, in: session)
      return (forward ? other.upperBound : other.lowerBound, nil)
    case (.document, _):
      return (forward ? count : 0, nil)
    }
  }

  /// The line of an offset, without its line feed.
  private func line(at offset: Int, in session: TextEditingSession) -> Range<Int> {
    let starts = session.lineStarts
    let index = starts.lastIndex { $0 <= offset } ?? 0
    return starts[index]..<lineEnd(index, of: starts, in: session)
  }

  /// The end of a line, before its line feed, or where it wraps into the next one.
  private func lineEnd(_ index: Int, of starts: [Int], in session: TextEditingSession) -> Int {
    guard starts.indices.contains(index + 1) else { return session.text.count }
    let next = starts[index + 1]
    return session.text[next - 1] == "\n" ? next - 1 : next
  }

  /// The characters between the line feeds around an offset.
  private func paragraph(at offset: Int, in session: TextEditingSession) -> Range<Int> {
    let text = session.text
    let start = text[..<offset].lastIndex(of: "\n").map { $0 + 1 } ?? 0
    return start..<(text[offset...].firstIndex(of: "\n") ?? text.count)
  }

  /// Where the caret at an offset stands along the direction of its line.
  private func positionAlongLine(of offset: Int, in session: TextEditingSession) -> CGFloat {
    let caret = caret(at: offset, in: session)
    let center = CGPoint(x: caret.rect.midX, y: caret.rect.midY).applying(caret.transform)
    let angle = session.angle + (session.isVertical ? .pi / 2 : 0)
    return center.x * cos(angle) + center.y * sin(angle)
  }

  /// The offset in the line before or after the one of an offset that is the closest to a position along it, or the
  /// start or the end of the text where there's no such line.
  private func offset(
    inLineFrom offset: Int, forward: Bool, closestTo goal: CGFloat, in session: TextEditingSession
  ) -> Int {
    let starts = session.lineStarts
    let target = (starts.lastIndex { $0 <= offset } ?? 0) + (forward ? 1 : -1)
    guard !session.isOnPath, starts.indices.contains(target) else { return forward ? session.text.count : 0 }
    let end = lineEnd(target, of: starts, in: session)
    // The caret at the offset where a line wraps is at the start of the next line.
    let wraps = starts.indices.contains(target + 1) && starts[target + 1] == end
    let offsets = starts[target]...(wraps ? max(end - 1, starts[target]) : end)
    return offsets.min {
      abs(positionAlongLine(of: $0, in: session) - goal) < abs(positionAlongLine(of: $1, in: session) - goal)
    } ?? starts[target]
  }

  /// The end of the word after an offset, or the start of the one before it, or the end or the start of the text.
  private func wordEnd(from offset: Int, forward: Bool, in session: TextEditingSession) -> Int {
    let text = String(session.text)
    let position = text.index(text.startIndex, offsetBy: offset)
    var end = forward ? text.endIndex : text.startIndex
    text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { string, word, _, stop in
      // In text with Japanese, the spaces and the punctuation between the words are found too.
      guard string?.contains(where: { $0.isLetter || $0.isNumber }) == true else { return }
      if forward {
        guard word.upperBound > position else { return }
        end = word.upperBound
        stop = true
      } else if word.lowerBound < position {
        end = word.lowerBound
      } else {
        stop = true
      }
    }
    return text.distance(from: text.startIndex, to: end)
  }

  /// The word or the paragraph with its line feed around the character at an offset.
  func range(of unit: TextUnit, around offset: Int) -> Range<Int> {
    guard let session = textEditing, !session.text.isEmpty else { return 0..<0 }
    let count = session.text.count
    if unit == .word {
      let index = min(offset, count - 1)
      let string = NSAttributedString(string: String(session.text))
      return session.characters(in: string.doubleClick(at: session.utf16Offset(index))) ?? index..<(index + 1)
    }
    let paragraph = paragraph(at: min(offset, count), in: session)
    return paragraph.lowerBound..<min(paragraph.upperBound + 1, count)
  }

  // MARK: - Attributes of runs

  /// Sets an attribute of the characters of a range of the text that is edited, or removes it if the value is `nil`,
  /// such as `font-weight` to `bold` or `fill` to `red`. The characters are written as a `tspan` element of a run
  /// with the attribute.
  ///
  /// Without characters in the range, the attribute is set for the characters that are typed next at the caret,
  /// until the selection moves. The attributes that place characters, such as `x` and `dy`, aren't set.
  ///
  /// ```swift
  /// svgView.setTextAttribute("font-weight", to: "bold")
  /// ```
  ///
  /// - Parameters:
  ///   - name: The name of the attribute, which is a presentation attribute of `tspan` elements, such as `fill`.
  ///   - value: The value of the attribute, or `nil` to remove it.
  ///   - range: The characters, or `nil` for the selection.
  public func setTextAttribute(_ name: String, to value: String?, in range: Range<Int>? = nil) {
    setTextAttribute(name, to: value, ofCharactersIn: range)
  }

  /// The attributes that every character of a range of the text that is edited has with the same value, or the
  /// attributes of the characters that are typed next at the caret without characters in the range, which an app
  /// shows in its controls, such as whether bold is on.
  ///
  /// - Parameter range: The characters, or `nil` for the selection.
  public func textAttributes(in range: Range<Int>? = nil) -> [String: String] {
    textAttributes(ofCharactersIn: range)
  }
}

// MARK: - NSTextInputClient

extension SVGUIView: @MainActor NSTextInputClient {
  private static func string(_ text: Any) -> String {
    (text as? NSAttributedString)?.string ?? text as? String ?? ""
  }

  public func insertText(_ string: Any, replacementRange: NSRange) {
    guard let session = textEditing else { return }
    type(Self.string(string), in: session.characters(in: replacementRange))
  }

  public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    guard let session = textEditing else { return }
    // The input method marks the characters that it converts now with a thick line.
    session.convertedClauses = []
    if let text = string as? NSAttributedString {
      let characters = text.string
      text.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
        guard let style = value as? Int, style & 0xF == NSUnderlineStyle.thick.rawValue,
          let clause = Range(range, in: characters)
        else { return }
        let start = characters.distance(from: characters.startIndex, to: clause.lowerBound)
        session.convertedClauses.append(start..<(start + characters[clause].count))
      }
    }
    mark(
      Self.string(string), selecting: selectedRange, in: session.characters(in: replacementRange))
  }

  public func selectedRange() -> NSRange {
    guard let session = textEditing else { return NSRange(location: NSNotFound, length: 0) }
    return session.utf16Range(session.selection)
  }

  public func markedRange() -> NSRange {
    guard let session = textEditing, let marked = session.marked else { return NSRange(location: NSNotFound, length: 0) }
    return session.utf16Range(marked)
  }

  public func hasMarkedText() -> Bool {
    textEditing?.marked != nil
  }

  public func attributedSubstring(
    forProposedRange range: NSRange, actualRange: NSRangePointer?
  ) -> NSAttributedString? {
    guard let session = textEditing, let characters = session.characters(in: range), !characters.isEmpty else {
      return nil
    }
    actualRange?.pointee = session.utf16Range(characters)
    return NSAttributedString(string: String(session.text[characters]))
  }

  public func validAttributesForMarkedText() -> [NSAttributedString.Key] {
    [.underlineStyle, .markedClauseSegment]
  }

  /// The place of the first line of characters on the screen, which the input method shows its candidates beside.
  public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
    guard let session = textEditing, let window, let characters = session.characters(in: range) else { return .zero }
    let line = line(at: characters.lowerBound, in: session)
    let first = characters.lowerBound..<max(characters.lowerBound, min(characters.upperBound, line.upperBound))
    actualRange?.pointee = session.utf16Range(first)
    return window.convertToScreen(convert(frame(of: first, in: session), to: nil))
  }

  public func characterIndex(for point: NSPoint) -> Int {
    guard let session = textEditing, let window, !session.text.isEmpty else { return NSNotFound }
    let point = convert(window.convertPoint(fromScreen: point), from: nil)
    guard !isOutsideEditedText(point, of: session) else { return NSNotFound }
    return session.utf16Offset(characterOffset(at: point, in: session))
  }

  public func drawsVerticallyForCharacter(at _: Int) -> Bool {
    textEditing?.isVertical ?? false
  }
}
#endif
