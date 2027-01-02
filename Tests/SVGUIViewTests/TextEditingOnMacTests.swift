#if !canImport(UIKit)
import AppKit
import Foundation
import Testing

@testable import SVGUIView

/// Tests that a person types into a `text` element with the keys and the mouse of a Mac, as into a text view.
@MainActor
@Suite("Text editing on a Mac", .serialized, .endsAfterPatience)
struct TextEditingOnMacTests {
  private let window = TestWindow(width: 400, height: 300)

  private func view(_ content: String) -> SVGUIView {
    let view = SVGUIView(
      frame: CGRect(x: 0, y: 0, width: 400, height: 300),
      data: Data(
        (##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300" font-family="Helvetica" font-size="20">"##
          + content + "</svg>").utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: patience, animation: .none)
    window.addSubview(view)
    return view
  }

  /// A view that edits a text, with a part of it selected.
  private func editing(
    _ text: String, selecting range: Range<Int>? = nil, attributes: String = #"x="20" y="40""#,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async throws -> (view: SVGUIView, session: TextEditingSession) {
    let view = view(#"<text id="t" \#(attributes)></text>"#)
    let element = try #require(view.document.element(id: "t"), sourceLocation: sourceLocation)
    #expect(await view.beginTextEditing(of: element), sourceLocation: sourceLocation)
    if !text.isEmpty { view.insertText(text, replacementRange: Self.none) }
    let session = try #require(view.textEditing, sourceLocation: sourceLocation)
    if let range { view.changeSelection(to: range) }
    return (view, session)
  }

  private static let none = NSRange(location: NSNotFound, length: 0)

  private func event(
    _ type: NSEvent.EventType, at point: CGPoint, in view: SVGUIView, clicks: Int = 1,
    modifiers: NSEvent.ModifierFlags = []
  ) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: view.convert(point, to: nil), modifierFlags: modifiers, timestamp: 0,
        windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
  }

  private func click(
    _ point: CGPoint, in view: SVGUIView, clicks: Int = 1, modifiers: NSEvent.ModifierFlags = []
  ) throws {
    view.mouseDown(with: try event(.leftMouseDown, at: point, in: view, clicks: clicks, modifiers: modifiers))
    view.mouseUp(with: try event(.leftMouseUp, at: point, in: view, clicks: clicks, modifiers: modifiers))
  }

  /// The center of the caret at an offset.
  private func center(_ offset: Int, in view: SVGUIView) throws -> CGPoint {
    let caret = view.caret(at: offset, in: try #require(view.textEditing))
    return CGPoint(x: caret.rect.midX, y: caret.rect.midY)
  }

  // MARK: - The keys

  /// A text, the selection, and the commands that the keys give one after another.
  struct Commands: CustomTestStringConvertible, Sendable {
    var text: String
    var selection: Range<Int>
    var commands: [String]
    var testDescription: String { "\(text.debugDescription) \(selection) \(commands.joined(separator: " "))" }
  }

  private nonisolated static let moves: [Commands] = {
    let text = "foo bar, baz-qux. it's\nab\n\nlast line"
    let names = [
      "moveLeft", "moveRight", "moveBackward", "moveForward", "moveUp", "moveDown", "moveWordLeft", "moveWordRight",
      "moveWordBackward", "moveWordForward", "moveToLeftEndOfLine", "moveToRightEndOfLine", "moveToBeginningOfLine",
      "moveToEndOfLine", "moveToBeginningOfParagraph", "moveToEndOfParagraph", "moveToBeginningOfDocument",
      "moveToEndOfDocument",
    ]
    var moves = [Commands]()
    for name in names {
      for selection in [0..<0, 5..<5, 22..<22, 23..<23, 24..<24, 26..<26, 36..<36, 4..<7] {
        moves.append(Commands(text: text, selection: selection, commands: [name + ":"]))
        moves.append(Commands(text: text, selection: selection, commands: [name + "AndModifySelection:"]))
      }
    }
    for (one, other) in [
      ("moveLeft", "moveRight"), ("moveWordLeft", "moveWordRight"), ("moveToLeftEndOfLine", "moveToRightEndOfLine"),
      ("moveToBeginningOfDocument", "moveToEndOfDocument"), ("moveParagraphBackward", "moveParagraphForward"),
    ] {
      let (one, other) = (one + "AndModifySelection:", other + "AndModifySelection:")
      for start in [5, 24] {
        moves.append(Commands(text: text, selection: start..<start, commands: [one, other, other, one]))
        moves.append(Commands(text: text, selection: start..<start, commands: [other, one, one, other]))
      }
    }
    let japanese = "日本語を入力する。次の文"
    moves.append(Commands(text: japanese, selection: 0..<0, commands: Array(repeating: "moveWordRight:", count: 8)))
    moves.append(Commands(text: japanese, selection: 12..<12, commands: Array(repeating: "moveWordLeft:", count: 8)))
    for text in ["a 😀 b-c_d 3.5 e😀f", "です。 (SVG) です！ 100円"] {
      moves.append(Commands(text: text, selection: 0..<0, commands: Array(repeating: "moveWordRight:", count: 9)))
      moves.append(
        Commands(text: text, selection: text.count..<text.count, commands: Array(repeating: "moveWordLeft:", count: 9)))
    }
    for command in ["moveLeft:", "moveRight:", "moveWordLeft:", "moveLeftAndModifySelection:"] {
      moves.append(Commands(text: "שלום", selection: 2..<2, commands: [command]))
    }
    return moves
  }()

  private nonisolated static let deletions: [Commands] =
    [
      "deleteBackward:", "deleteForward:", "deleteWordBackward:", "deleteWordForward:", "deleteToBeginningOfLine:",
      "deleteToEndOfLine:", "deleteToBeginningOfParagraph:", "deleteToEndOfParagraph:",
      "deleteBackwardByDecomposingPreviousCharacter:", "insertNewline:", "insertTab:",
    ].flatMap { command in
      [0..<0, 5..<5, 8..<8, 9..<9, 12..<12, 3..<5].map {
        Commands(text: "ab cd ef\nghが", selection: $0, commands: [command])
      }
    }

  @Test("the commands of the keys move the caret, select and delete as in NSTextView", arguments: moves + deletions)
  func commands(_ commands: Commands) async throws {
    let (view, session) = try await editing(commands.text, selecting: commands.selection)
    let textView = NSTextView(frame: CGRect(x: 0, y: 0, width: 1000, height: 400))
    textView.font = NSFont(name: "Helvetica", size: 20)
    textView.string = commands.text
    textView.setSelectedRange(session.utf16Range(commands.selection))
    for command in commands.commands {
      view.doCommand(by: NSSelectorFromString(command))
      textView.doCommand(by: NSSelectorFromString(command))
      #expect(view.editedText == textView.string, "\(command)")
      #expect(view.selectedRange() == textView.selectedRange(), "\(command)")
    }
  }

  @Test("the caret goes on along the same way after shorter lines, and to the ends of the text past its lines")
  func movingOverLines() async throws {
    let (view, session) = try await editing("abcdef\nab\n\nabcdefgh", selecting: 5..<5)
    var offsets = [Int]()
    for command in ["moveDown:", "moveDown:", "moveDown:", "moveDown:", "moveUp:", "moveUp:", "moveUp:", "moveUp:"] {
      view.doCommand(by: NSSelectorFromString(command))
      offsets.append(session.selection.lowerBound)
    }
    #expect(offsets == [9, 10, 16, 19, 10, 9, 5, 0])
  }

  @Test("a line that wraps has its ends where it wraps")
  func wrappedLines() async throws {
    let (view, session) = try await editing("aaa bbb ccc ddd", attributes: #"x="20" y="40" style="inline-size: 80px""#)
    let wrap = try #require(session.lineStarts.dropFirst().first)
    view.changeSelection(to: 1..<1)
    view.doCommand(by: #selector(NSResponder.moveToEndOfLine(_:)))
    #expect(session.selection == (wrap - 1)..<(wrap - 1))
    view.doCommand(by: #selector(NSResponder.moveToEndOfLine(_:)))
    #expect(session.selection == (wrap - 1)..<(wrap - 1))
    view.changeSelection(to: 1..<1)
    view.doCommand(by: #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)))
    #expect(session.selection == 1..<wrap)
    view.changeSelection(to: 1..<1)
    view.doCommand(by: #selector(NSResponder.moveDown(_:)))
    #expect(session.selection.lowerBound > wrap)
  }

  @Test(
    "the arrow keys go along the lines of vertical text, and over them to where they go",
    arguments: [
      ("vertical-rl", [123: 4, 124: 0, 125: 2, 126: 0]), ("vertical-lr", [123: 0, 124: 4, 125: 2, 126: 0]),
      ("sideways-rl", [123: 4, 124: 0, 125: 2, 126: 0]), ("sideways-lr", [123: 0, 124: 4, 125: 0, 126: 2]),
      ("horizontal-tb", [123: 0, 124: 2, 125: 4, 126: 0]),
    ])
  func arrowKeys(mode: String, offsets: [UInt16: Int]) async throws {
    let (view, session) = try await editing("ab\ncd", attributes: #"x="200" y="40" writing-mode="\#(mode)""#)
    let keys: [UInt16: Int] = [
      123: NSLeftArrowFunctionKey, 124: NSRightArrowFunctionKey, 125: NSDownArrowFunctionKey, 126: NSUpArrowFunctionKey,
    ]
    for (code, offset) in offsets {
      view.changeSelection(to: 1..<1)
      let key = String(try #require(keys[code].flatMap { UnicodeScalar($0) }.map(Character.init)))
      view.keyDown(
        with: try #require(
          NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)))
      #expect(session.selection == offset..<offset, "\(code)")
    }
  }

  @Test(
    "the commands to the ends of a line go to its top and its bottom in vertical text",
    arguments: [("vertical-rl", 0, 2), ("vertical-lr", 0, 2), ("sideways-rl", 0, 2), ("sideways-lr", 2, 0)])
  func endsOfVerticalLines(mode: String, top: Int, bottom: Int) async throws {
    let (view, session) = try await editing("ab\ncd", attributes: #"x="200" y="140" writing-mode="\#(mode)""#)
    view.changeSelection(to: 1..<1)
    view.doCommand(by: #selector(NSResponder.moveToLeftEndOfLine(_:)))
    #expect(session.selection == top..<top)
    view.changeSelection(to: 1..<1)
    view.doCommand(by: #selector(NSResponder.moveToRightEndOfLine(_:)))
    #expect(session.selection == bottom..<bottom)
  }

  // MARK: - Composed characters

  @Test("characters that the input method composes are marked, and change the text once when they're committed")
  func composing() async throws {
    let (view, session) = try await editing("a👨‍👩‍👧b", selecting: 2..<2)
    var changes = [String]()
    view.onTextChange = { changes.append($0.oldText.string) }
    let thick = NSMutableAttributedString(string: "日本ご")
    thick.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: 2))
    thick.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: NSRange(location: 2, length: 1))
    view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.none)
    #expect(view.hasMarkedText())
    #expect(view.markedRange() == NSRange(location: 9, length: 2))
    #expect(view.selectedRange() == NSRange(location: 11, length: 0))
    #expect(session.markLayer.path?.isEmpty == false)
    #expect(session.clauseLayer.path?.isEmpty == true)
    view.setMarkedText(thick, selectedRange: NSRange(location: 2, length: 1), replacementRange: Self.none)
    #expect(view.editedText == "a👨‍👩‍👧日本ごb")
    #expect(session.convertedClauses == [2..<3])
    #expect(session.clauseLayer.path?.isEmpty == false)
    #expect(changes.isEmpty)
    view.insertText("日本語", replacementRange: Self.none)
    #expect(!view.hasMarkedText())
    #expect(view.markedRange().location == NSNotFound)
    #expect(view.editedText == "a👨‍👩‍👧日本語b")
    #expect(changes == ["a👨‍👩‍👧b"])
    #expect(session.markLayer.path == nil)
    #expect(session.clauseLayer.path?.isEmpty == true)
    #expect(view.attributedSubstring(forProposedRange: NSRange(location: 3, length: 7), actualRange: nil)?.string == "👨‍👩‍👧日")
    // The press and hold of a key replaces the character before the caret.
    view.insertText("é", replacementRange: NSRange(location: 0, length: 1))
    #expect(view.editedText == "é👨‍👩‍👧日本語b")
  }

  @Test("losing the keys commits the characters that are composed and hides the caret, and a click takes the keys again")
  func losingTheKeys() async throws {
    let (view, session) = try await editing("abc")
    #expect(view.window?.firstResponder === view)
    try await waitUntil("The caret is hidden") { session.caretView.displayMode == .automatic }
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.none)
    view.window?.makeFirstResponder(nil)
    #expect(!view.hasMarkedText())
    #expect(view.editedText == "abcか")
    try await waitUntil("The caret is shown") { session.caretView.displayMode == .hidden }
    try click(try center(1, in: view), in: view)
    #expect(view.window?.firstResponder === view)
    #expect(session.selection == 1..<1)
    view.endTextEditing()
    #expect(view.window?.firstResponder !== view)
    #expect(!view.acceptsFirstResponder)
    #expect(session.caretView.superview == nil)
    #expect(session.selectionLayer.superlayer == nil)
  }

  @Test("the input method finds the characters on the screen, also in text that is turned")
  func places() async throws {
    let (view, session) = try await editing("abc\nde", attributes: #"x="150" y="100" transform="rotate(40 150 100)""#)
    let window = try #require(view.window)
    var actual = NSRange()
    let rect = view.firstRect(forCharacterRange: NSRange(location: 1, length: 4), actualRange: &actual)
    #expect(actual == NSRange(location: 1, length: 2))
    let frame = window.convertToScreen(view.convert(view.frame(of: 1..<3, in: session), to: nil))
    #expect(abs(rect.midX - frame.midX) < 0.01 && abs(rect.midY - frame.midY) < 0.01)
    let b = view.frame(of: 1..<2, in: session)
    let point = window.convertPoint(toScreen: view.convert(CGPoint(x: b.midX, y: b.midY), to: nil))
    #expect(view.characterIndex(for: point) == 1)
    #expect(view.characterIndex(for: CGPoint(x: point.x + 200, y: point.y)) == NSNotFound)
    // The caret is turned as the text is, and stands where it is.
    view.changeSelection(to: 1..<1)
    #expect(abs(session.caretView.frameCenterRotation - 40) < 0.01)
    let caret = session.caretView.convert(
      CGPoint(x: session.caretView.bounds.midX, y: session.caretView.bounds.midY), to: view)
    let expected = try center(1, in: view)
    #expect(abs(caret.x - expected.x) < 0.5 && abs(caret.y - expected.y) < 0.5)
  }

  // MARK: - The mouse

  @Test("clicks move the caret and select words and paragraphs, and Shift extends the selection")
  func clicks() async throws {
    let (view, session) = try await editing("one two\nthree")
    try click(try center(2, in: view), in: view)
    #expect(session.selection == 2..<2)
    try click(try center(6, in: view), in: view, modifiers: .shift)
    #expect(session.selection == 2..<6)
    try click(try center(0, in: view), in: view, modifiers: .shift)
    #expect(session.selection == 0..<2)
    let w = view.frame(of: 5..<6, in: session)
    try click(CGPoint(x: w.midX, y: w.midY), in: view, clicks: 2)
    #expect(session.selection == 4..<7)
    try click(CGPoint(x: w.midX, y: w.midY), in: view, clicks: 3)
    #expect(session.selection == 0..<8)
  }

  @Test("a drag selects characters, or words after a double click, and to the ends of the text past its lines")
  func drags() async throws {
    let (view, session) = try await editing("one two\nthree four")
    func drag(from start: CGPoint, to ends: [CGPoint], clicks: Int = 1) throws -> [Range<Int>] {
      view.mouseDown(with: try event(.leftMouseDown, at: start, in: view, clicks: clicks))
      let selections = try ends.map { end in
        view.mouseDragged(with: try event(.leftMouseDragged, at: end, in: view))
        return session.selection
      }
      view.mouseUp(with: try event(.leftMouseUp, at: start, in: view))
      return selections
    }
    let middle = try center(5, in: view)
    #expect(
      try drag(
        from: middle,
        to: [try center(2, in: view), try center(10, in: view), CGPoint(x: middle.x, y: 0), CGPoint(x: 0, y: 200)])
        == [2..<5, 5..<10, 0..<5, 5..<18])
    let word = view.frame(of: 5..<6, in: session)
    #expect(
      try drag(
        from: CGPoint(x: word.midX, y: word.midY), to: [try center(1, in: view), try center(9, in: view)], clicks: 2)
        == [0..<7, 4..<13])
    #expect(session.drag == nil)
  }

  @Test(
    "a drag past the lines of vertical text selects to the end of the text on that side",
    arguments: [("vertical-rl", true), ("vertical-lr", false), ("sideways-rl", true), ("sideways-lr", false)])
  func dragsPastVerticalLines(mode: String, linesGoLeft: Bool) async throws {
    let (view, session) = try await editing("abc\ndef", attributes: #"x="200" y="150" writing-mode="\#(mode)""#)
    let start = try center(5, in: view)
    view.mouseDown(with: try event(.leftMouseDown, at: start, in: view))
    #expect(session.selection == 5..<5)
    view.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: 20, y: start.y), in: view))
    #expect(session.selection == (linesGoLeft ? 5..<7 : 0..<5))
    view.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: 380, y: start.y), in: view))
    #expect(session.selection == (linesGoLeft ? 0..<5 : 5..<7))
    view.mouseUp(with: try event(.leftMouseUp, at: start, in: view))
  }

  @Test("a click outside the text ends the editing and taps nothing, unless the delegate keeps the editing")
  func clickOutside() async throws {
    final class Keeper: SVGUIViewTextEditingDelegate {
      func svgView(_: SVGUIView, shouldEndTextEditingAt _: CGPoint) -> Bool { false }
    }
    let keeper = Keeper()
    let (view, session) = try await editing("abc")
    view.textEditingDelegate = keeper
    try click(CGPoint(x: 300, y: 200), in: view)
    #expect(view.textEditing === session)
    #expect(session.selection == 3..<3)
    view.textEditingDelegate = nil
    try click(CGPoint(x: 300, y: 200), in: view)
    #expect(view.textEditing == nil)
  }

  // MARK: - The menus

  /// The titles of the actions that a menu offers for the text.
  private func offered(_ view: SVGUIView, _ actions: [String]) -> [String] {
    actions.filter { view.validateMenuItem(NSMenuItem(title: $0, action: NSSelectorFromString($0), keyEquivalent: "")) }
  }

  @Test("the Edit menu copies, cuts, pastes, deletes and selects all, once for a change")
  func editActions() async throws {
    let (view, session) = try await editing("ab😀cd", selecting: 1..<3)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    session.pasteboard = pasteboard
    var changes = [String]()
    view.onTextChange = { changes.append($0.oldText.string) }
    let actions = ["cut:", "copy:", "paste:", "pasteAsPlainText:", "delete:", "selectAll:"]
    #expect(offered(view, actions) == ["cut:", "copy:", "delete:", "selectAll:"])
    view.copy(nil)
    #expect(pasteboard.string(forType: .string) == "b😀")
    #expect(offered(view, actions) == actions)
    view.cut(nil)
    #expect(view.editedText == "acd" && session.selection == 1..<1)
    #expect(offered(view, actions) == ["paste:", "pasteAsPlainText:", "selectAll:"])
    view.paste(nil)
    #expect(view.editedText == "ab😀cd" && session.selection == 3..<3)
    view.selectAll(nil)
    #expect(session.selection == 0..<5)
    view.delete(nil)
    #expect(view.editedText == "" && session.selection == 0..<0)
    #expect(changes == ["ab😀cd", "acd", "ab😀cd"])
    // Without a selection, they change nothing.
    view.copy(nil)
    view.cut(nil)
    view.delete(nil)
    #expect(pasteboard.string(forType: .string) == "b😀" && changes.count == 3)
    // The characters that the input method composes are committed first.
    view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
    view.paste(nil)
    #expect(view.editedText == "かb😀" && session.marked == nil)
    #expect(changes.suffix(2) == ["", "か"])
    view.endTextEditing()
    #expect(offered(view, actions).isEmpty)
  }

  @Test("⌘B, ⌘I and ⌘U and the Format menu toggle the attributes only where the view allows it")
  func attributes() async throws {
    let (view, session) = try await editing("abc", selecting: 0..<2)
    func press(_ key: String) throws {
      view.keyDown(
        with: try #require(
          NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)))
    }
    let changeFont = #selector(TextEditingSession.changeFont(_:))
    try press("b")
    view.underline(nil)
    #expect(view.textAttributes().isEmpty && view.editedText == "abc")
    #expect(offered(view, ["underline:"]).isEmpty)
    #expect(view.supplementalTarget(forAction: changeFont, sender: nil) as? TextEditingSession == nil)

    view.allowsEditingTextAttributes = true
    for key in ["b", "i", "u"] { try press(key) }
    #expect(view.textAttributes() == ["font-weight": "bold", "font-style": "italic", "text-decoration": "underline"])
    let underline = NSMenuItem(title: "", action: NSSelectorFromString("underline:"), keyEquivalent: "")
    #expect(view.validateMenuItem(underline) && underline.state == .on)
    for key in ["b", "i", "u"] { try press(key) }
    #expect(view.textAttributes().isEmpty)
    #expect(view.validateMenuItem(underline) && underline.state == .off)

    // Bold and Italic of the menu ask the font manager, which asks the first responder to convert its font.
    #expect(view.supplementalTarget(forAction: changeFont, sender: nil) as? TextEditingSession === session)
    let manager = NSFontManager.shared
    let target = manager.target
    defer { manager.target = target }
    manager.target = session
    // At the caret, they change the characters that are typed next.
    for range in [0..<2, 3..<3] {
      view.changeSelection(to: range)
      for (mask, attributes) in [
        (NSFontTraitMask.boldFontMask, ["font-weight": "bold"]),
        (.italicFontMask, ["font-weight": "bold", "font-style": "italic"]), (.unboldFontMask, ["font-style": "italic"]),
        (.unitalicFontMask, [:]),
      ] {
        let item = NSMenuItem()
        item.tag = Int(mask.rawValue)
        manager.addFontTrait(item)
        #expect(view.textAttributes() == attributes)
        let traits = manager.selectedFont.map(manager.traits(of:)) ?? []
        #expect(traits.contains(.boldFontMask) == (attributes["font-weight"] != nil))
        #expect(traits.contains(.italicFontMask) == (attributes["font-style"] != nil))
      }
    }
  }

  @Test("a right click selects the word under it outside the selection, and shows the actions of the text")
  func rightClicks() async throws {
    let (view, session) = try await editing("foo bar baz", selecting: 0..<5)
    func actions(at offset: Int) throws -> [String] {
      let character = view.frame(of: offset..<(offset + 1), in: session)
      let point = CGPoint(x: character.midX, y: character.midY)
      let menu = try #require(view.menu(for: try event(.rightMouseDown, at: point, in: view)))
      #expect(menu.items.allSatisfy { $0.isSeparatorItem || !$0.title.isEmpty })
      return menu.items.compactMap { $0.action.map(NSStringFromSelector) }
    }
    #expect(try actions(at: 1) == ["cut:", "copy:", "paste:"])
    #expect(session.selection == 0..<5)
    #expect(try actions(at: 9) == ["cut:", "copy:", "paste:"])
    #expect(session.selection == 8..<11)
    view.allowsEditingTextAttributes = true
    #expect(
      try actions(at: 1) == ["cut:", "copy:", "paste:", "addFontTrait:", "addFontTrait:", "underline:"])
    #expect(session.selection == 0..<3)
    // Outside the text, the menu is the one of the app, and the editing goes on.
    #expect(view.menu(for: try event(.rightMouseDown, at: CGPoint(x: 300, y: 200), in: view)) == nil)
    #expect(view.textEditing === session && session.selection == 0..<3)
  }
}
#endif
