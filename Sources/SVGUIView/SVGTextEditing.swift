#if canImport(UIKit)
public import CoreGraphics
import Observation
import UIKit

/// The editing of text in a document that a SwiftUI view shows: the `text` element that a person types into, its
/// text, the selection, and what an app does with them.
///
/// Keep one in the state of a view or in a model, and give it to the `SVGView` that shows the document with the
/// `svgTextEditing(_:)` modifier of the `SVGView` module. ``begin(_:selecting:)`` then begins the editing of an
/// element, where a person types and selects text as in a text field:
///
/// ```swift
/// @State private var document = SVGDocument(data: badge)
/// @State private var editing = SVGTextEditing()
///
/// var body: some View {
///   SVGView(document: document)
///     .svgTextEditing(editing)
///     .gesture(
///       SpatialTapGesture().onEnded { tap in
///         Task {
///           // A tap can hit a `tspan` in the text, such as a bold word.
///           var element = await document.element(at: tap.location)
///           while let tapped = element, tapped.localName != "text" { element = tapped.parent }
///           if let element { await editing.begin(element) }
///         }
///       }, isEnabled: editing.element == nil)
///   Button("Bold") { editing.toggleBold() }
///     .disabled(editing.element == nil)
///   Text("\(editing.text?.count ?? 0) characters")
/// }
/// ```
///
/// The gestures of the app are off while a text is edited, whose taps move the caret and select words. Otherwise a tap
/// in the text would begin its editing again.
///
/// The values are `Observable`, each on its own: a view that reads only ``text`` isn't updated when the caret moves.
/// They're `nil` while no text is edited. Offsets and ranges count the `Character`s of the text, with a line feed
/// between the lines, and frames are in the coordinates of the view.
///
/// The `onSVGTextChange(_:)` modifier hears of each change that a person makes, which an app registers to undo, and
/// `onSVGTextEditingEnd(_:)` of the end of the editing.
///
/// A tap outside the text, ``end()``, another document in the view, and a view that disappears end the editing. The
/// editing goes on without the keyboard when another view, such as a text field, takes the keyboard.
///
/// One editing edits one text at a time. It can be given to several views, such as with the modifier around them: the
/// editing that begins in one of them ends the one in another. A view that shows the same document over another one,
/// such as in a sheet, has a state of its own, so that ``begin(_:selecting:)`` finds it and not the view under it.
@MainActor
@Observable
public final class SVGTextEditing {
  /// Whether a person can change the attributes of the text with the edit menu and the keyboard, such as bold with ⌘B.
  /// It's `false` by default, and an app can always change them, such as with ``setAttribute(_:to:in:)``.
  public var allowsEditingTextAttributes = false

  /// The session of the editing in progress, since it began.
  @ObservationIgnored private weak var session: TextEditingSession?
  /// The view whose editing is beginning, until it began.
  @ObservationIgnored private weak var startingView: SVGUIView?

  /// Creates the state of an editing, which edits no text until it begins.
  public init() {}

  // MARK: - The text

  /// The `text` element that a person types into, or `nil` if no text is edited.
  public var element: SVGDocument.Element? {
    current?.element
  }

  /// The text with a line feed between the lines, or `nil` if no text is edited.
  ///
  /// It includes the characters that the keyboard marks while they're composed. A text with an
  /// ``SVGDocument/Element/inlineSize`` has a line feed between its paragraphs, and none where a paragraph wraps into
  /// another line.
  public var text: String? {
    access(keyPath: \.styledText)
    return current.map { String($0.text) }
  }

  /// The text with the attributes of its runs, or `nil` if no text is edited.
  public var styledText: SVGStyledText? {
    access(keyPath: \.styledText)
    return current?.styledText
  }

  /// The selected characters, or an empty range where the caret is, or `nil` if no text is edited.
  public var selection: Range<Int>? {
    access(keyPath: \.selection)
    return current?.selection
  }

  /// The characters that the keyboard marks while they're composed, such as Japanese before it's converted, or `nil`
  /// if there are none.
  public var markedRange: Range<Int>? {
    access(keyPath: \.markedRange)
    return current?.marked
  }

  // MARK: - Frames

  /// The frame of the caret at the end of the selection in the coordinates of the view, or `nil` if no text is edited,
  /// such as to keep it above the keyboard.
  ///
  /// The frame of a turned text is the rectangle around its caret.
  public var caretFrame: CGRect? {
    access(keyPath: \.caretFrame)
    guard let selection else { return nil }
    return frame(of: selection.upperBound..<selection.upperBound)
  }

  /// The rectangle around characters of the text in the coordinates of the view, or around the caret at the position of
  /// an empty range, or `nil` if no text is edited.
  ///
  /// ```swift
  /// // The frame of the whole text, also where it's empty.
  /// let frame = editing.frame(of: 0..<(editing.text?.count ?? 0))
  /// ```
  ///
  /// - Parameter range: The characters. The range is cut to the text.
  public func frame(of range: Range<Int>) -> CGRect? {
    access(keyPath: \.caretFrame)
    guard let session = current, let view = session.view else { return nil }
    return view.frame(of: range.clamped(to: 0..<session.text.count), in: session)
  }

  // MARK: - Beginning and ending

  /// Begins the editing of a `text` element, shows the keyboard, and returns whether it began.
  ///
  /// ``SVGUIView/beginTextEditing(of:selecting:)`` describes the elements whose text is edited, and what the editing
  /// writes into them. A view that's just appearing, such as in the action of `task(_:)`, begins the editing once it's in
  /// a window, for which this method waits a moment.
  ///
  /// - Parameters:
  ///   - element: A `text` element of a document that a view with this editing shows.
  ///   - range: The characters to select, or `nil` to put the caret at the end.
  /// - Returns: `false` if the text of the element isn't edited, no view in a window that has this editing shows its
  ///   document, or another beginning or an end came first.
  @discardableResult
  public func begin(_ element: SVGDocument.Element, selecting range: Range<Int>? = nil) async -> Bool {
    requests += 1
    let request = requests
    let deadline = ContinuousClock.now + appearanceLimit
    // The view that was starting isn't the one of the latest beginning.
    startingView?.endTextEditing()
    startingView = nil
    func appearedView() -> SVGUIView? {
      guard let view = element.document.host as? SVGUIView, view.window != nil, view.textEditingState === self
      else { return nil }
      return view
    }
    while appearedView() == nil, ContinuousClock.now < deadline {
      do { try await Task.sleep(for: .milliseconds(5)) } catch { return false }
      // A later beginning or an end came while this one waited.
      guard request == requests else { return false }
    }
    guard let view = appearedView() else { return false }
    startingView = view
    let began = await view.beginTextEditing(of: element, selecting: range)
    if request == requests { startingView = nil }
    return began
  }

  /// How long the beginning waits for the view to enter a window. SwiftUI performs the action of `task(_:)` just before
  /// the view does. Tests make it longer.
  @ObservationIgnored var appearanceLimit: Duration = .milliseconds(500)
  /// What a beginning waits for before it finds where the text is, with which tests hold it.
  @ObservationIgnored var willFindTransform: (@MainActor () async -> Void)?
  /// The number of the beginnings and the ends that an app asked for.
  @ObservationIgnored private(set) var requests = 0

  /// Ends the editing, commits the characters that the keyboard composes, and hides the keyboard. It does nothing if no
  /// text is edited.
  public func end() {
    requests += 1
    startingView?.endTextEditing()
    startingView = nil
    session?.view?.endTextEditing()
  }

  /// Selects characters, or puts the caret at the position of an empty range. It does nothing while the keyboard marks
  /// characters, or if no text is edited.
  ///
  /// - Parameter range: The characters. The range is cut to the text.
  public func select(_ range: Range<Int>) {
    guard let session, session.marked == nil else { return }
    session.view?.selectedTextRange = TextEditingRange(range.clamped(to: 0..<session.text.count))
  }

  // MARK: - Attributes

  /// The attributes that all the characters of a range have with the same value, or the ones of the characters that are
  /// typed next at the caret for an empty range, which an app shows in its controls. They're empty if no text is
  /// edited.
  ///
  /// The attributes are the ones of the runs, without what they inherit from the element, which its
  /// ``SVGDocument/Element/computedStyle`` has.
  ///
  /// - Parameter range: The characters, or `nil` for the selection.
  public func attributes(in range: Range<Int>? = nil) -> [String: String] {
    access(keyPath: \.styledText)
    access(keyPath: \.typingAttributes)
    if range == nil { access(keyPath: \.selection) }
    return current?.view?.textAttributes(in: range.map { TextEditingRange($0) }) ?? [:]
  }

  /// Sets an attribute of characters, or removes it if the value is `nil`, such as `fill` to `red`.
  ///
  /// Without characters in the range, the attribute is set for the characters that are typed next at the caret, until
  /// the selection moves. It does nothing for the attributes that place characters, such as `x`, while the keyboard
  /// marks characters, or if no text is edited.
  ///
  /// - Parameters:
  ///   - name: The name of a presentation attribute of `tspan` elements.
  ///   - value: The value of the attribute, or `nil` to remove it.
  ///   - range: The characters, or `nil` for the selection.
  public func setAttribute(_ name: String, to value: String?, in range: Range<Int>? = nil) {
    session?.view?.setTextAttribute(name, to: value, in: range.map { TextEditingRange($0) })
  }

  /// Makes the selection bold, or not bold if all of it is, as ⌘B does in a text view.
  public func toggleBold() {
    session?.view?.toggleBold()
  }

  /// Makes the selection italic, or not italic if all of it is, as ⌘I does in a text view.
  public func toggleItalic() {
    session?.view?.toggleItalic()
  }

  /// Underlines the selection, or removes its underline if all of it has one, as ⌘U does in a text view. It does
  /// nothing in a text that it or an element around it underlines, whose underline a run can't remove.
  public func toggleUnderline() {
    session?.view?.toggleUnderline()
  }

  // MARK: - Observation

  /// The session for a value that an observer reads. The beginning and the end of the editing change every value, so
  /// they're noted as changes of the element, which every reading notes.
  private var current: TextEditingSession? {
    access(keyPath: \.element)
    return session
  }

  /// What the observation notes for the attributes of the characters that are typed next.
  private var typingAttributes: [String: String]? {
    session?.typingAttributes
  }

  /// A value of a session that changed.
  enum Change {
    case text
    case selection
    case markedRange
    case frames
    case typingAttributes
  }

  /// Tells the observers that a value of a session changed, if it's the one of the editing in progress.
  func sessionDidChange(_ change: Change, of session: TextEditingSession) {
    guard session === self.session else { return }
    switch change {
    case .text: withMutation(keyPath: \.styledText) {}
    case .selection: withMutation(keyPath: \.selection) {}
    case .markedRange: withMutation(keyPath: \.markedRange) {}
    case .frames: withMutation(keyPath: \.caretFrame) {}
    case .typingAttributes: withMutation(keyPath: \.typingAttributes) {}
    }
  }

  /// Takes a session whose editing began, and ends the one of another view.
  func sessionDidBegin(_ session: TextEditingSession) {
    if let other = self.session, other !== session { other.view?.endTextEditing() }
    withMutation(keyPath: \.element) { self.session = session }
  }

  /// Forgets a session whose editing ended.
  func sessionDidEnd(_ session: TextEditingSession) {
    guard session === self.session else { return }
    withMutation(keyPath: \.element) { self.session = nil }
  }
}

/// A change that a person made to a text, or an app to the attributes of its characters, with what undoes it.
///
/// ```swift
/// SVGView(document: document)
///   .svgTextEditing(editing)
///   .onSVGTextChange { change in
///     undoManager?.registerUndo(withTarget: change.element.document) { _ in
///       change.element.setStyledText(change.oldText, selecting: change.oldSelection)
///     }
///   }
/// ```
public struct SVGTextChange {
  /// The `text` element whose text changed.
  public let element: SVGDocument.Element
  /// The text with the attributes of its runs before the change. ``SVGDocument/Element/styledText`` of the element is
  /// the one after it.
  public let oldText: SVGStyledText
  /// The characters that were selected before the change, or an empty range where the caret was, as offsets of the
  /// characters of the old text.
  public let oldSelection: Range<Int>
}
#endif
