#if !canImport(UIKit)
public import AppKit
import SVGCore

// The actions of the Edit and the Format menu, and of the menu of a right click, for the text that is edited.
extension SVGUIView {
  // MARK: - The Edit menu

  /// Copies the selected characters of the text that is edited, without their attributes.
  @objc public func copy(_: Any?) {
    guard let session = textEditing, !session.selection.isEmpty else { return }
    session.pasteboard.clearContents()
    session.pasteboard.setString(String(session.text[session.selection]), forType: .string)
  }

  /// Copies the selected characters of the text that is edited, and deletes them.
  @objc public func cut(_ sender: Any?) {
    commitMarkedText()
    copy(sender)
    delete(sender)
  }

  /// Replaces the selection of the text that is edited with the text of the pasteboard, which takes the attributes of
  /// the characters around it.
  @objc public func paste(_: Any?) {
    guard let string = textEditing?.pasteboard.string(forType: .string) else { return }
    commitMarkedText()
    guard let session = textEditing else { return }
    let characters = characters(of: string, in: session)
    let caret = session.selection.lowerBound + characters.count
    replace(session.selection, with: characters, selection: caret..<caret, marked: nil)
  }

  /// Pastes as ``paste(_:)`` does, for Paste and Match Style of the Edit menu.
  @objc public func pasteAsPlainText(_ sender: Any?) {
    paste(sender)
  }

  /// Deletes the selected characters of the text that is edited.
  @objc public func delete(_: Any?) {
    commitMarkedText()
    guard let session = textEditing, !session.selection.isEmpty else { return }
    let start = session.selection.lowerBound
    replace(session.selection, with: [], selection: start..<start, marked: nil)
  }

  /// Selects the whole text that is edited.
  override public func selectAll(_: Any?) {
    commitMarkedText()
    guard let session = textEditing else { return }
    select(from: 0, to: session.text.count)
  }

  // MARK: - The Format menu

  /// Underlines the selection of the text that is edited, or removes its underline if all of it has one, with
  /// ``allowsEditingTextAttributes``.
  @objc public func underline(_: Any?) {
    guard offersTextAttributes else { return }
    commitMarkedText()
    toggleUnderline()
  }

  /// Bold and Italic of the Format menu change the font of the first responder, which the session of the editing
  /// answers for the view while a person can change the attributes.
  override public func supplementalTarget(forAction action: Selector, sender: Any?) -> Any? {
    if action == #selector(TextEditingSession.changeFont(_:)), let session = textEditing, offersTextAttributes {
      return session
    }
    return super.supplementalTarget(forAction: action, sender: sender)
  }

  /// Tells the font manager whether the selection is bold and italic, so that Bold and Italic of the Format menu have
  /// a check mark, and turn off what is on.
  func updateSelectedFont() {
    guard offersTextAttributes, window?.firstResponder === self else { return }
    let font = Self.font(isBold: isBold, isItalic: isItalic)
    guard NSFontManager.shared.selectedFont != font else { return }
    NSFontManager.shared.setSelectedFont(font, isMultiple: false)
  }

  /// A font with the traits of the selection. It isn't the font of the text, which can have no bold or italic face,
  /// where the characters get the trait all the same.
  fileprivate static func font(isBold: Bool, isItalic: Bool) -> NSFont {
    let name = ["Helvetica", "Helvetica-Bold", "Helvetica-Oblique", "Helvetica-BoldOblique"][
      (isBold ? 1 : 0) + (isItalic ? 2 : 0)]
    return NSFont(name: name, size: 12) ?? .systemFont(ofSize: 12)
  }

  /// Toggles bold, italic or underline with ⌘B, ⌘I or ⌘U, and returns whether the event is one of them. A menu item or
  /// a button of the app with the same keys gets them before the view.
  func toggleAttribute(with event: NSEvent) -> Bool {
    guard offersTextAttributes,
      event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
    else { return false }
    let toggle: () -> Void
    switch event.charactersIgnoringModifiers {
    case "b": toggle = toggleBold
    case "i": toggle = toggleItalic
    case "u": toggle = toggleUnderline
    default: return false
    }
    commitMarkedText()
    toggle()
    return true
  }

  // MARK: - The menu of a right click

  /// The menu of a right click on the text that is edited: Cut, Copy and Paste, and Bold, Italic and Underline with
  /// ``allowsEditingTextAttributes``. A click on a word outside the selection selects the word, as in a text view.
  override public func menu(for event: NSEvent) -> NSMenu? {
    guard let session = textEditing, session.hasBegun else { return super.menu(for: event) }
    let point = convert(event.locationInWindow, from: nil)
    guard !isOutsideEditedText(point, of: session) else { return super.menu(for: event) }
    if window?.firstResponder !== self { window?.makeFirstResponder(self) }
    commitMarkedText()
    guard textEditing === session else { return nil }
    let offset = characterOffset(at: point, in: session)
    if session.text.indices.contains(offset), !session.selection.contains(offset),
      selectedRects(of: offset..<(offset + 1), in: session).contains(where: { $0.contains(point) })
    {
      let word = range(of: .word, around: offset)
      select(from: word.lowerBound, to: word.upperBound)
    }
    return editMenu()
  }

  /// The items of the menu of a text view that the view has the actions of, with their titles in the language of the
  /// app.
  private func editMenu() -> NSMenu {
    let menu = NSMenu()
    let items = NSTextView.defaultMenu?.items ?? []
    func add(_ item: NSMenuItem) {
      guard let item = item.copy() as? NSMenuItem else { return }
      menu.addItem(item)
    }
    let actions = [#selector(cut(_:)), #selector(NSText.copy(_:)), #selector(paste(_:))]
    for item in items where item.action.map(actions.contains) == true { add(item) }
    guard offersTextAttributes else { return menu }
    menu.addItem(.separator())
    let traits = [NSFontTraitMask.boldFontMask, .italicFontMask].map { Int($0.rawValue) }
    for item in items.compactMap(\.submenu).flatMap(\.items) {
      let isTrait = item.action == #selector(NSFontManager.addFontTrait(_:)) && traits.contains(item.tag)
      if isTrait || item.action == #selector(underline(_:)) { add(item) }
    }
    return menu
  }
}

extension TextEditingSession {
  /// Makes the selection bold or italic, or neither, as the font manager converts a font.
  @objc func changeFont(_ sender: Any?) {
    guard let view, view.offersTextAttributes, let manager = sender as? NSFontManager else { return }
    view.commitMarkedText()
    guard view.textEditing === self else { return }
    let (isBold, isItalic) = (view.isBold, view.isItalic)
    let traits = manager.traits(of: manager.convert(SVGUIView.font(isBold: isBold, isItalic: isItalic)))
    if traits.contains(.boldFontMask) != isBold { view.toggleBold() }
    if traits.contains(.italicFontMask) != isItalic { view.toggleItalic() }
  }
}

// MARK: - Which actions a menu offers

extension SVGUIView: @MainActor NSMenuItemValidation, @MainActor NSUserInterfaceValidations {
  /// Whether a menu offers an action for the text that is edited, as a text view offers it: Cut, Copy and Delete with a
  /// selection, Paste with text to paste, Select All, and Underline with ``allowsEditingTextAttributes``, except in text
  /// that it or an element around it underlines, which the action can't remove.
  public func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
    guard let session = textEditing else { return false }
    switch item.action {
    case #selector(NSText.copy(_:)), #selector(cut(_:)), #selector(delete(_:)):
      return !session.selection.isEmpty
    case #selector(paste(_:)), #selector(pasteAsPlainText(_:)):
      return session.pasteboard.availableType(from: [.string]) != nil
    case #selector(underline(_:)):
      return offersTextAttributes && !session.element.hasUnderlineInEffect
    default:
      return true
    }
  }

  /// Does what ``validateUserInterfaceItem(_:)`` does, and puts a check mark at Underline where the selection is
  /// underlined.
  public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(underline(_:)) {
      menuItem.state = offersTextAttributes && isUnderlined ? .on : .off
    }
    return validateUserInterfaceItem(menuItem)
  }
}
#endif
