#if canImport(UIKit)
import SVGCore
public import UIKit

/// A position in the text that is edited, as the number of characters before it.
final class TextEditingPosition: UITextPosition {
  let offset: Int

  init(_ offset: Int) {
    self.offset = offset
  }

  override var description: String { "\(offset)" }
}

/// A range of the text that is edited.
final class TextEditingRange: UITextRange {
  let range: Range<Int>

  init(_ range: Range<Int>) {
    self.range = range
  }

  override var start: UITextPosition { TextEditingPosition(range.lowerBound) }
  override var end: UITextPosition { TextEditingPosition(range.upperBound) }
  override var isEmpty: Bool { range.isEmpty }
}

/// The rectangle of a line of the selection.
final class TextEditingSelectionRect: UITextSelectionRect {
  private let storedRect: CGRect
  private let storedContainsStart: Bool
  private let storedContainsEnd: Bool
  private let storedIsVertical: Bool
  private let storedTransform: CGAffineTransform

  init(rect: CGRect, containsStart: Bool, containsEnd: Bool, isVertical: Bool, transform: CGAffineTransform) {
    storedRect = rect
    storedContainsStart = containsStart
    storedContainsEnd = containsEnd
    storedIsVertical = isVertical
    storedTransform = transform
  }

  override var rect: CGRect { storedRect }
  override var writingDirection: NSWritingDirection { .natural }
  override var containsStart: Bool { storedContainsStart }
  override var containsEnd: Bool { storedContainsEnd }
  override var isVertical: Bool { storedIsVertical }
  override var transform: CGAffineTransform { storedTransform }
}

/// The view that draws the caret of the text that is edited, which turns its bar by the angle of the text.
///
/// The caret of a turned text is an upright rectangle at its center, without a transform. UIKit places this view
/// there, and also places a copy of it, of the same class, while a person drags the caret with the loupe, so both turn
/// the bar about their centers. The view finds the angle in the `SVGUIView` that it's in, which is the one of the caret
/// in a text on a path, and turns again where the caret moves.
final class TextCursorView: UIStandardTextCursorView {
  override func didMoveToSuperview() {
    super.didMoveToSuperview()
    session?.cursorViews.add(self)
    setNeedsLayout()
  }

  /// The editing of the view that the caret is in.
  private var session: TextEditingSession? {
    var ancestor = superview
    while let view = ancestor {
      if let view = view as? SVGUIView { return view.textEditing }
      ancestor = view.superview
    }
    return nil
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let angle = session?.caretAngle ?? 0
    layer.sublayerTransform =
      angle == 0 ? CATransform3DIdentity : CATransform3DMakeAffineTransform(CGAffineTransform(rotationAngle: angle))
  }
}

// What the editing needs of UIKit, which draws the caret and the selection and shows the menu.
extension TextEditingSession: UITextInteractionDelegate, UITextSelectionDisplayInteractionDelegate {
  func interactionShouldBegin(_ interaction: UITextInteraction, at point: CGPoint) -> Bool {
    guard let view else { return true }
    // A tap outside the text ends the editing, unless the delegate keeps it, as a tap outside a text view does.
    guard view.isOutsideEditedText(point, of: self) else { return true }
    if view.textEditingDelegate?.svgView(view, shouldEndTextEditingAt: point) ?? true {
      view.endTextEditing()
      return false
    }
    return true
  }

  /// Turns the carets again, where the text, its place or the selection changed. A view that only moves doesn't lay
  /// itself out.
  func turnCaret() {
    for view in cursorViews.allObjects { view.setNeedsLayout() }
  }

  // MARK: - What the keyboard is told

  func textWillChange() {
    view.map { inputDelegate?.textWillChange($0) }
  }

  func textDidChange() {
    view.map { inputDelegate?.textDidChange($0) }
  }

  func selectionWillChange() {
    view.map { inputDelegate?.selectionWillChange($0) }
  }

  func selectionDidChange() {
    view.map { inputDelegate?.selectionDidChange($0) }
  }

  /// Draws the caret or the selection again, where it is now.
  func showSelection() {
    display?.setNeedsSelectionUpdate()
  }
}

// MARK: - Beginning and ending

extension SVGUIView {
  /// Shows the caret, the selection and the keyboard for the editing of a text.
  func beginInput(of session: TextEditingSession) {
    session.interaction.textInput = self
    session.interaction.delegate = session
    addInteraction(session.interaction)
    // The loupe is the gesture of the interaction that a person holds, which is a long press.
    for gesture in session.interaction.gesturesForFailureRequirements where gesture is UILongPressGestureRecognizer {
      gesture.addTarget(session, action: #selector(TextEditingSession.pressCaret(_:)))
    }
    session.handlePan.addTarget(session, action: #selector(TextEditingSession.dragHandle(_:)))
    session.handlePan.delegate = session
    addGestureRecognizer(session.handlePan)
    addInteraction(session.editMenu)
    // The caret and the selection are drawn by the display interaction, which a custom text view activates when it
    // becomes the first responder, as Apple's "Adopting system selection UI in custom text views" describes.
    if let display = interactions.lazy.compactMap({ $0 as? UITextSelectionDisplayInteraction }).first {
      session.display = display
    } else {
      let display = UITextSelectionDisplayInteraction(textInput: self, delegate: session)
      addInteraction(display)
      session.display = display
      session.addsDisplay = true
    }
    layer.addSublayer(session.markLayer)
    updateMarkColor(of: session)
    if let display = session.display {
      session.replacedCursorView = display.cursorView
      display.cursorView = TextCursorView(frame: .zero)
    }
    becomeFirstResponder()
    session.display?.isActivated = true
    session.display?.setNeedsSelectionUpdate()
    // The interaction shows the caret where the selection is, once the keyboard is connected to the view, which
    // gives the view its input delegate after it becomes the first responder.
    Task { @MainActor [weak self] in
      await Task.yield()
      guard let self, textEditing === session else { return }
      session.inputDelegate?.selectionWillChange(self)
      session.inputDelegate?.selectionDidChange(self)
    }
    Task { @MainActor [weak self] in
      await Task.yield()
      self?.prepareSpellChecker()
    }
  }

  /// Hides the caret, the selection and the menu.
  func endInput(of session: TextEditingSession) {
    session.display?.isActivated = false
    if let display = session.display, let cursorView = session.replacedCursorView {
      display.cursorView = cursorView
    }
    if session.addsDisplay, let display = session.display {
      removeInteraction(display)
    }
    removeInteraction(session.interaction)
    removeGestureRecognizer(session.handlePan)
    session.handleLoupe?.invalidate()
    session.dismissEditMenu()
    removeInteraction(session.editMenu)
  }

  /// Gives up the keyboard after the editing ended.
  func stopTakingKeys() {
    resignFirstResponder()
  }

  /// How far from the caret a tap is still on it, as near as a finger holds a handle.
  static var caretReach: CGFloat { selectionHandleReach }

  /// Whether a point is on a handle of the selection.
  func isOnSelectionHandle(_ point: CGPoint) -> Bool {
    selectionHandle(at: point) != nil
  }

  /// The languages that `UITextChecker` guessed words in, in the process, which it's ready for.
  private static var spellCheckerLanguages: Set<String> = []

  /// Asks `UITextChecker` for the words that can replace a word, in each language that Replace… of the edit menu
  /// guesses words in, so that it readies itself before the edit menu asks, as a text view checks the spelling while a
  /// person types.
  ///
  /// `UITextChecker` readies itself for a language the first time that it's asked in a process, and guesses no words
  /// until it's ready, which takes a moment on a slow device.
  private func prepareSpellChecker() {
    for language in checkedLanguages where !Self.spellCheckerLanguages.contains(language) {
      let guesses = UITextChecker().guesses(forWordRange: NSRange(location: 0, length: 3), in: "teh", language: language)
      if guesses != nil { Self.spellCheckerLanguages.insert(language) }
    }
  }

  /// Activates the display of the selection again, after the marked characters or where they are change.
  ///
  /// When the keyboard begins or ends marking characters, UIKit deactivates the selection display of a view whose text
  /// interaction the view adds itself, right after it sets or commits them, which hides the caret until the editing
  /// ends. The display also keeps the selection that it had when the keyboard began marking, since the keyboard isn't
  /// told that the selection changes while it marks. Activating the display again reads the selection again.
  func reactivateDisplay(of session: TextEditingSession) {
    Task { @MainActor [weak self] in
      guard let self, textEditing === session, let display = session.display else { return }
      display.isActivated = false
      display.isActivated = true
      display.setNeedsSelectionUpdate()
    }
  }

  /// Colors the line under the marked characters with the tint of the view in its appearance, as a text view does.
  func updateMarkColor(of session: TextEditingSession) {
    session.markLayer.strokeColor = tintColor.resolvedColor(with: traitCollection).cgColor
  }

  /// The view takes the input of the keyboard while it edits text.
  override public var canBecomeFirstResponder: Bool {
    textEditing != nil
  }

  override public func tintColorDidChange() {
    super.tintColorDidChange()
    textEditing.map(updateMarkColor(of:))
  }
}

// MARK: - UITextInput

extension SVGUIView: UITextInput {
  public var hasText: Bool {
    !(textEditing?.text.isEmpty ?? true)
  }

  public func insertText(_ text: String) {
    type(text)
  }

  public func deleteBackward() {
    guard let session = textEditing else { return }
    var range = session.marked ?? session.selection
    if range.isEmpty {
      guard range.lowerBound > 0 else { return }
      range = (range.lowerBound - 1)..<range.lowerBound
    }
    replace(range, with: [], selection: range.lowerBound..<range.lowerBound, marked: nil)
  }

  public func text(in range: UITextRange) -> String? {
    guard let session = textEditing, let range = range as? TextEditingRange else { return nil }
    return String(session.text[range.range.clamped(to: 0..<session.text.count)])
  }

  /// The menu of the text interaction, which offers Replace… with the words that can replace a selected word, as a
  /// text view does.
  ///
  /// UIKit suggests a Replace… command whose action a text view performs, but that action isn't API. The view offers
  /// a menu of its own in its place, with the words that `UITextChecker` guesses for the word in the language of the
  /// keyboard, and with the title of the command that UIKit suggests, which UIKit translates. The view offers no
  /// menu, as a text view does, where the selection isn't a word or where no word can replace it, such as in Japanese.
  public func editMenu(for textRange: UITextRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
    guard let session = textEditing, let range = (textRange as? TextEditingRange)?.range else { return nil }
    let words = replacements(for: range)
    guard !words.isEmpty else { return nil }
    let original = String(session.text[range])
    var offersReplace = false
    let actions = suggestedActions.map { element -> UIMenuElement in
      guard let menu = element as? UIMenu, menu.identifier == .replace,
        let title = menu.children.first(where: { $0 is UICommand })?.title
      else { return element }
      offersReplace = true
      let replace = UIMenu(
        title: title,
        children: words.map { word in
          UIAction(title: word) { [weak self] _ in self?.replaceWord(original, in: range, with: word) }
        })
      return menu.replacingChildren([replace] + menu.children)
    }
    return offersReplace ? UIMenu(children: actions) : nil
  }

  /// The words that can replace the characters in a range of the text, which Replace… of the edit menu offers: up to
  /// three words that `UITextChecker` guesses for the characters where they're a word, as a text view offers, in the
  /// first language of the keyboard and of the person that it guesses words in.
  func replacements(for range: Range<Int>) -> [String] {
    guard let session = textEditing, !range.isEmpty, range.upperBound <= session.text.count,
      let word = tokenizer.rangeEnclosingPosition(
        TextEditingPosition(range.lowerBound), with: .word, inDirection: .storage(.forward)) as? TextEditingRange,
      word.range == range
    else { return [] }
    let text = String(session.text)
    let wordRange = NSRange(
      location: String(session.text[..<range.lowerBound]).utf16.count, length: String(session.text[range]).utf16.count)
    let checker = UITextChecker()
    for language in checkedLanguages {
      let guesses = checker.guesses(forWordRange: wordRange, in: text, language: language) ?? []
      if !guesses.isEmpty { return Array(guesses.prefix(3)) }
    }
    return []
  }

  /// The languages that `UITextChecker` knows, such as `en_US`, of the keyboard and of the person, in that order.
  private var checkedLanguages: [String] {
    let available = UITextChecker.availableLanguages
    var preferred = spellingLanguages()
    if preferred.isEmpty {
      preferred = [textInputMode?.primaryLanguage].compactMap { $0 } + Locale.preferredLanguages
    }
    var languages: [String] = []
    for identifier in preferred {
      let identifier = identifier.replacingOccurrences(of: "-", with: "_")
      let language = identifier.prefix { $0 != "_" }
      let match =
        available.contains(identifier)
        ? identifier : available.first { $0 == language || $0.hasPrefix("\(language)_") }
      if let match, !languages.contains(match) { languages.append(match) }
    }
    return languages
  }

  /// Replaces the word in a range with another word, which a person chose under Replace…, and puts the caret after
  /// it, as a text view does. Nothing changes if the text changed after the edit menu offered the word.
  private func replaceWord(_ original: String, in range: Range<Int>, with word: String) {
    guard let session = textEditing, range.upperBound <= session.text.count,
      String(session.text[range]) == original
    else { return }
    let characters = Array(word)
    let caret = range.lowerBound + characters.count
    replace(range, with: characters, selection: caret..<caret, marked: nil, notifies: true)
  }

  public func replace(_ range: UITextRange, withText text: String) {
    guard let session = textEditing, let range = range as? TextEditingRange else { return }
    let characters = characters(of: text, in: session)
    let caret = range.range.lowerBound + characters.count
    replace(range.range, with: characters, selection: caret..<caret, marked: nil)
  }

  public var selectedTextRange: UITextRange? {
    get { textEditing.map { TextEditingRange($0.selection) } }
    set { (newValue as? TextEditingRange).map { changeSelection(to: $0.range) } }
  }

  public var markedTextRange: UITextRange? {
    textEditing?.marked.map { TextEditingRange($0) }
  }

  public var markedTextStyle: [NSAttributedString.Key: Any]? {
    get { textEditing?.markedTextStyle }
    set { textEditing?.markedTextStyle = newValue }
  }

  public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
    mark(markedText ?? "", selecting: selectedRange)
  }

  public var beginningOfDocument: UITextPosition {
    TextEditingPosition(0)
  }

  public var endOfDocument: UITextPosition {
    TextEditingPosition(textEditing?.text.count ?? 0)
  }

  public func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
    guard let from = fromPosition as? TextEditingPosition, let to = toPosition as? TextEditingPosition else {
      return nil
    }
    return TextEditingRange(min(from.offset, to.offset)..<max(from.offset, to.offset))
  }

  public func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
    guard let position = position as? TextEditingPosition, let count = textEditing?.text.count else { return nil }
    let moved = position.offset + offset
    return (0...count).contains(moved) ? TextEditingPosition(moved) : nil
  }

  public func position(
    from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int
  ) -> UITextPosition? {
    guard let session = textEditing, let position = position as? TextEditingPosition else { return nil }
    switch direction {
    case .left: return self.position(from: position, offset: -offset)
    case .right: return self.position(from: position, offset: offset)
    case .up, .down:
      return self.offset(from: position.offset, movedByLines: direction == .down ? offset : -offset, in: session)
        .map { TextEditingPosition($0) }
    @unknown default:
      return nil
    }
  }

  public func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
    guard let position = position as? TextEditingPosition, let other = other as? TextEditingPosition else {
      return .orderedSame
    }
    return position.offset < other.offset
      ? .orderedAscending : position.offset > other.offset ? .orderedDescending : .orderedSame
  }

  public func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
    guard let from = from as? TextEditingPosition, let to = toPosition as? TextEditingPosition else { return 0 }
    return to.offset - from.offset
  }

  public var inputDelegate: (any UITextInputDelegate)? {
    get { textEditing?.inputDelegate }
    set { textEditing?.inputDelegate = newValue }
  }

  public var tokenizer: any UITextInputTokenizer {
    UITextInputStringTokenizer(textInput: self)
  }

  public func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
    guard let range = range as? TextEditingRange else { return nil }
    switch direction {
    case .left, .up: return TextEditingPosition(range.range.lowerBound)
    default: return TextEditingPosition(range.range.upperBound)
    }
  }

  public func characterRange(
    byExtending position: UITextPosition, in direction: UITextLayoutDirection
  ) -> UITextRange? {
    guard let position = position as? TextEditingPosition, let count = textEditing?.text.count else { return nil }
    switch direction {
    case .left, .up: return TextEditingRange(max(position.offset - 1, 0)..<position.offset)
    default: return TextEditingRange(position.offset..<min(position.offset + 1, count))
    }
  }

  public func baseWritingDirection(
    for _: UITextPosition, in _: UITextStorageDirection
  ) -> NSWritingDirection {
    .natural
  }

  public func setBaseWritingDirection(_: NSWritingDirection, for _: UITextRange) {}

  public func firstRect(for range: UITextRange) -> CGRect {
    guard let range = range as? TextEditingRange else { return .null }
    return selectionRects(for: range).first?.rect ?? caretRect(for: range.start)
  }

  public func caretRect(for position: UITextPosition) -> CGRect {
    guard let session = textEditing, let position = position as? TextEditingPosition else { return .null }
    return caret(at: position.offset, in: session).rect
  }

  /// The transform of the caret, which is always the identity: the caret of a turned text is an upright rectangle at
  /// its center, as ``caretRect(for:)`` gives it, and the view that draws the caret turns its bar by the angle of the
  /// text. UIKit draws the caret that a person drags, with the loupe, with a copy of that view that doesn't get the
  /// transform of the caret, so the view turns the bar instead, as it does for both.
  public func caretTransform(for position: UITextPosition) -> CGAffineTransform {
    .identity
  }

  /// The rectangles as UIKit takes them, where the first one has the start of the range, and the last one its end.
  public func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
    guard let session = textEditing, let range = range as? TextEditingRange else { return [] }
    let rects = selectedRects(of: range.range, in: session)
    return rects.enumerated().map { index, rect in
      TextEditingSelectionRect(
        rect: rect.rect, containsStart: index == 0, containsEnd: index == rects.count - 1,
        isVertical: session.isVertical, transform: rect.transform)
    }
  }

  public func closestPosition(to point: CGPoint) -> UITextPosition? {
    guard let session = textEditing else { return nil }
    return closestOffset(to: point, in: 0..<(session.text.count + 1)).map { TextEditingPosition($0) }
  }

  public func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
    guard let range = range as? TextEditingRange else { return nil }
    return closestOffset(to: point, in: range.range.lowerBound..<(range.range.upperBound + 1)).map { TextEditingPosition($0) }
  }

  public func characterRange(at point: CGPoint) -> UITextRange? {
    guard let session = textEditing, let position = closestPosition(to: point) as? TextEditingPosition else {
      return nil
    }
    let start = min(position.offset, max(session.text.count - 1, 0))
    return TextEditingRange(start..<min(start + 1, session.text.count))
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
  public func setTextAttribute(_ name: String, to value: String?, in range: UITextRange? = nil) {
    setTextAttribute(name, to: value, ofCharactersIn: (range as? TextEditingRange)?.range)
  }

  /// The attributes that every character of a range of the text that is edited has with the same value, or the
  /// attributes of the characters that are typed next at the caret without characters in the range, which an app
  /// shows in its controls, such as whether bold is on.
  ///
  /// - Parameter range: The characters, or `nil` for the selection.
  public func textAttributes(in range: UITextRange? = nil) -> [String: String] {
    textAttributes(ofCharactersIn: (range as? TextEditingRange)?.range)
  }

  /// Whether the edit menu and the keyboard offer an action for the text that is edited, as a text view offers it:
  /// Cut and Copy with a selection, Select and Select All with a caret in text, Paste with text to paste, and the
  /// toggles of bold, italic and underline with ``allowsEditingTextAttributes``, except underline in text that it or an
  /// element around it underlines, which the toggle can't remove.
  override public func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    guard let session = textEditing else { return super.canPerformAction(action, withSender: sender) }
    switch action {
    case #selector(toggleBoldface(_:)), #selector(toggleItalics(_:)):
      return offersTextAttributes
    case #selector(toggleUnderline(_:)):
      // The underline of the text or of an element around it is on every character, and no run can remove it.
      return offersTextAttributes && !session.element.hasUnderlineInEffect
    case #selector(cut(_:)), #selector(copy(_:)):
      return !session.selection.isEmpty
    case #selector(select(_:)):
      return session.selection.isEmpty && !session.text.isEmpty
    case #selector(selectAll(_:)):
      return session.selection.isEmpty && !session.text.isEmpty
    case #selector(paste(_:)):
      return UIPasteboard.general.hasStrings
    default:
      return super.canPerformAction(action, withSender: sender)
    }
  }

  /// Selects the word at the caret, or the word before it where the caret isn't in a word, as the Select action of a
  /// text view does.
  override public func select(_: Any?) {
    guard let session = textEditing, session.selection.isEmpty else { return }
    let caret = TextEditingPosition(session.selection.lowerBound)
    let word =
      tokenizer.rangeEnclosingPosition(caret, with: .word, inDirection: .storage(.forward))
      ?? tokenizer.rangeEnclosingPosition(caret, with: .word, inDirection: .storage(.backward))
    guard let range = (word as? TextEditingRange)?.range, !range.isEmpty else { return }
    session.inputDelegate?.selectionWillChange(self)
    session.selection = range
    session.typingAttributes = nil
    session.inputDelegate?.selectionDidChange(self)
    session.display?.setNeedsSelectionUpdate()
  }

  override public func toggleBoldface(_: Any?) {
    guard offersTextAttributes else { return }
    toggleBold()
  }

  override public func toggleItalics(_: Any?) {
    guard offersTextAttributes else { return }
    toggleItalic()
  }

  override public func toggleUnderline(_: Any?) {
    guard offersTextAttributes else { return }
    toggleUnderline()
  }

  // MARK: - Editing actions

  override public func copy(_: Any?) {
    guard let session = textEditing, !session.selection.isEmpty else { return }
    UIPasteboard.general.string = String(session.text[session.selection])
  }

  override public func cut(_ sender: Any?) {
    guard let session = textEditing, !session.selection.isEmpty else { return }
    copy(sender)
    let start = session.selection.lowerBound
    replace(session.selection, with: [], selection: start..<start, marked: nil, notifies: true)
  }

  override public func paste(_: Any?) {
    guard let session = textEditing, let string = UIPasteboard.general.string else { return }
    let characters = characters(of: string, in: session)
    let caret = session.selection.lowerBound + characters.count
    replace(session.selection, with: characters, selection: caret..<caret, marked: nil, notifies: true)
  }

  override public func selectAll(_: Any?) {
    guard let session = textEditing else { return }
    session.inputDelegate?.selectionWillChange(self)
    session.selection = 0..<session.text.count
    session.inputDelegate?.selectionDidChange(self)
    session.display?.setNeedsSelectionUpdate()
  }
}
#endif
