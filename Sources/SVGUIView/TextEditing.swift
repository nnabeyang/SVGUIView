#if canImport(UIKit)
import SVGCore
import UIKit

/// The methods that a view calls while a person types into a `text` element of its document, which an app adopts to
/// know when the editing begins and ends, and to undo the changes of the text.
///
/// Each method does nothing by default, and the view ends the editing at a tap outside the text.
@MainActor
public protocol SVGUIViewTextEditingDelegate: AnyObject {
  /// The editing of a `text` element began, and the view shows the keyboard.
  func svgViewDidBeginTextEditing(_ view: SVGUIView, element: SVGDocument.Element)
  /// The text of the element changed, from the text before it, which an app can register to undo.
  ///
  /// The text is the one that ``SVGUIView/editedText`` gives, with a line feed between the lines, and none where a
  /// paragraph of a text with an ``SVGDocument/Element/inlineSize`` wraps into another line. Characters that the
  /// keyboard marks while they're composed, such as Japanese before it's converted, change the text once when
  /// they're committed. Until then, the view calls ``svgView(_:didChangeMarkedTextOf:)``.
  func svgView(_ view: SVGUIView, didChangeTextOf element: SVGDocument.Element, from oldText: String)
  /// The text of the element or the attributes of its runs changed, from the styled text before it, which an app can
  /// register to undo with ``SVGDocument/Element/setStyledText(_:selecting:)``.
  ///
  /// By default, ``svgView(_:didChangeTextOf:fromStyledText:selection:)`` calls this method, which calls
  /// ``svgView(_:didChangeTextOf:from:)`` with the characters of the text, so that an app that adopts only that
  /// method hears about the changes.
  func svgView(_ view: SVGUIView, didChangeTextOf element: SVGDocument.Element, fromStyledText oldText: SVGStyledText)
  /// The text of the element or the attributes of its runs changed, from the styled text and the selection before
  /// it, which an app can register to undo with ``SVGDocument/Element/setStyledText(_:selecting:)``, so that undo
  /// selects the characters that a person replaced, as a text view does.
  ///
  /// The view calls this method for every change, also of the attributes alone, such as
  /// ``SVGUIView/setTextAttribute(_:to:in:)`` makes. The selection is the characters that were selected, or the
  /// caret where it's empty, as offsets of the characters of the old text, as
  /// ``SVGUIView/beginTextEditing(of:selecting:)`` takes them. For the marked characters that are committed, it's the
  /// selection before the keyboard began to mark them. By default, it calls
  /// ``svgView(_:didChangeTextOf:fromStyledText:)``, so that an app that adopts only that method hears about the
  /// changes.
  func svgView(
    _ view: SVGUIView, didChangeTextOf element: SVGDocument.Element, fromStyledText oldText: SVGStyledText,
    selection oldSelection: Range<Int>
  )
  /// The keyboard began or changed the characters that it marks while they're composed, such as Japanese before it's
  /// converted, or they ended and left the text as it was before them, such as when the person deletes them.
  ///
  /// The marked characters are in the element, so an app uses this method to update what it shows with the text, such
  /// as a frame around it. It isn't for undo: the marked characters that are committed change the text once, and the
  /// view calls ``svgView(_:didChangeTextOf:fromStyledText:)`` for that change instead of this method. An app that
  /// follows the text calls the same method of its own from both. The view calls only one of them for each change
  /// that a person makes, and neither for the changes that the app makes to the element.
  ///
  /// The `markedTextRange` of the view is `nil` when the marked characters ended. The keyboard can also set the same
  /// characters again, such as to move the caret in them.
  func svgView(_ view: SVGUIView, didChangeMarkedTextOf element: SVGDocument.Element)
  /// The editing of the element ended, and the view hid the keyboard. An app can remove an element that has no text
  /// left.
  func svgViewDidEndTextEditing(_ view: SVGUIView, element: SVGDocument.Element)
  /// Whether a tap at a point of the view, outside the text that is edited, ends the editing.
  func svgView(_ view: SVGUIView, shouldEndTextEditingAt point: CGPoint) -> Bool
}

extension SVGUIViewTextEditingDelegate {
  public func svgViewDidBeginTextEditing(_: SVGUIView, element _: SVGDocument.Element) {}
  public func svgView(_: SVGUIView, didChangeTextOf _: SVGDocument.Element, from _: String) {}
  public func svgView(
    _ view: SVGUIView, didChangeTextOf element: SVGDocument.Element, fromStyledText oldText: SVGStyledText
  ) {
    svgView(view, didChangeTextOf: element, from: oldText.string)
  }
  public func svgView(
    _ view: SVGUIView, didChangeTextOf element: SVGDocument.Element, fromStyledText oldText: SVGStyledText,
    selection _: Range<Int>
  ) {
    svgView(view, didChangeTextOf: element, fromStyledText: oldText)
  }
  public func svgView(_: SVGUIView, didChangeMarkedTextOf _: SVGDocument.Element) {}
  public func svgViewDidEndTextEditing(_: SVGUIView, element _: SVGDocument.Element) {}
  public func svgView(_: SVGUIView, shouldEndTextEditingAt _: CGPoint) -> Bool { true }
}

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

/// A rectangle that a transform turns in the coordinates of the view, as `UITextInput` tells the caret and the
/// selection of a turned text. UIKit draws the caret with its transform about the origin of the view, while the
/// loupe is placed by the rectangle alone, so the rectangle is where the turned one is, and the transform turns it
/// about its center, with the translation that this takes.
struct TurnedRect {
  /// The rectangle before it's turned, at the center of the turned one.
  var rect: CGRect
  /// The transform that turns the rectangle into the coordinates of the view.
  var transform: CGAffineTransform

  /// The rectangle around points of the view along an angle: the upright rectangle at the center of the points, of
  /// the size of the rectangle along the angle, and the rotation by the angle about its center.
  ///
  /// The rectangle is where the turned one is, so that what reads it without its transform finds the right place, as
  /// the loupe of the text interaction does with the caret. With its transform, it's the turned one, whether the
  /// transform is applied about the origin of the view or about the center of the rectangle.
  init(around points: [CGPoint], angle: CGFloat) {
    let path = CGMutablePath()
    guard angle != 0 else {
      path.addLines(between: points)
      rect = path.boundingBoxOfPath
      transform = .identity
      return
    }
    let rotation = CGAffineTransform(rotationAngle: angle)
    path.addLines(between: points.map { $0.applying(rotation.inverted()) })
    let turned = path.boundingBoxOfPath
    let center = CGPoint(x: turned.midX, y: turned.midY).applying(rotation)
    rect = CGRect(
      x: center.x - turned.width / 2, y: center.y - turned.height / 2, width: turned.width, height: turned.height)
    transform = CGAffineTransform(translationX: -center.x, y: -center.y)
      .concatenating(rotation)
      .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
  }

  init(rect: CGRect, transform: CGAffineTransform) {
    self.rect = rect
    self.transform = transform
  }

  /// The corners of the turned rectangle in the coordinates of the view.
  var corners: [CGPoint] {
    [
      CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
      CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
    ].map { $0.applying(transform) }
  }

  /// Whether a point of the view is in the turned rectangle.
  func contains(_ point: CGPoint) -> Bool {
    rect.contains(point.applying(transform.inverted()))
  }

  /// The square of the distance from a point of the view to the rectangle.
  func squaredDistance(to point: CGPoint) -> CGFloat {
    let local = point.applying(transform.inverted())
    let dx = max(rect.minX - local.x, 0, local.x - rect.maxX)
    let dy = max(rect.minY - local.y, 0, local.y - rect.maxY)
    return dx * dx + dy * dy
  }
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

/// Where a caret stands: the point on the baseline, and the vectors from it to the top and the bottom of the line, in
/// the user space of the text.
typealias CaretGeometry = (point: CGPoint, ascent: CGPoint, descent: CGPoint)

/// The `text` element that a person types into, its text, and the selection.
@MainActor
final class TextEditingSession: NSObject, UITextInteractionDelegate, UITextSelectionDisplayInteractionDelegate {
  let element: SVGDocument.Element
  weak var view: SVGUIView?
  /// The state of the editing that a SwiftUI app observes, or `nil`.
  let state: SVGTextEditing?
  /// Whether the editing began, which it does when the transform of the text is found.
  var hasBegun = false
  /// The characters of the text, with a line feed between the lines.
  var text: [Character]
  /// The attributes of the run of each character, which are none for a line feed.
  var attributes: [[String: String]]
  /// The attributes of the characters that are typed next, which an attribute that is set without a selection gives,
  /// or `nil` for the attributes of the characters around the caret. Moving the selection removes them.
  var typingAttributes: [String: String]? {
    didSet {
      if typingAttributes != oldValue { tellState(.typingAttributes) }
    }
  }
  var selection: Range<Int> {
    // The edit menu that the view shows is for the selection that a dragged handle made.
    didSet {
      guard selection != oldValue else { return }
      dismissEditMenu()
      turnCursorViews()
      tellState(.selection)
    }
  }
  /// The characters that the keyboard marks while they're composed, or `nil`.
  var marked: Range<Int>? {
    didSet {
      if marked != oldValue { tellState(.markedRange) }
    }
  }
  /// The text and the selection before the marked characters began, which the change that commits them changes from.
  var beforeMarking: (text: SVGStyledText, selection: Range<Int>)?
  var markedTextStyle: [NSAttributedString.Key: Any]?
  weak var inputDelegate: (any UITextInputDelegate)?
  /// The characters that were replaced, and the counts of the characters that replaced them, while the view tells the
  /// keyboard that the selection changes, or `nil` while it doesn't.
  var replacementsDuringSelectionChange: [(range: Range<Int>, count: Int)]?
  /// The number of the latest finding of the transform.
  var transformRequest = 0
  /// The number of the finding whose transform the session has, so that a finding that began before the view changed
  /// its size, and ends after a later one, doesn't put the old transform back.
  var takenTransformRequest = 0
  /// The transform from the user space of the text to the coordinates of the view.
  var transform: CGAffineTransform = .identity {
    didSet {
      // The caret turns its bar by the angle of the text.
      turnCursorViews()
      if transform != oldValue { tellState(.frames) }
    }
  }

  /// The angle that the text is turned by in the view, which turns its caret and its selection. The baseline of a
  /// horizontal line, or the x-axis of the text, goes along it. UIKit has the start of a vertical line at its top, so
  /// a line that goes up is one that goes down, turned by a half turn more.
  var angle: CGFloat {
    let angle = transform.b == 0 && transform.a >= 0 ? 0 : atan2(transform.b, transform.a)
    return goesUp && !isOnPath ? angle + .pi : angle
  }

  /// The angle of the caret, which is the one of the path at the caret for a text on a path.
  var caretAngle: CGFloat {
    guard isOnPath, let view else { return angle }
    return view.angle(at: selection.lowerBound, in: self)
  }

  /// The views that draw the caret: the one of the display interaction, and its copy while a person drags the caret.
  let cursorViews = NSHashTable<TextCursorView>.weakObjects()

  /// Turns the carets again, where the text, its place or the selection changed. A view that only moves doesn't lay
  /// itself out.
  private func turnCursorViews() {
    for view in cursorViews.allObjects { view.setNeedsLayout() }
  }

  /// Whether the text is on a path, in a `textPath` element, so that each character has an angle of its own.
  var isOnPath: Bool {
    if let cachedIsOnPath { return cachedIsOnPath }
    let isOnPath = StyledTextContent.textPath(of: element) != nil
    cachedIsOnPath = isOnPath
    return isOnPath
  }

  private var cachedIsOnPath: Bool?
  /// Where the caret of a text on a path stands while the text has no rendered character, or `nil` if it wasn't
  /// found yet.
  var cachedEmptyCaret: CaretGeometry?
  /// Whether the lines are vertical, which `writing-mode` decides.
  let isVertical: Bool
  /// Whether the vertical lines go from the bottom to the top.
  private let goesUp: Bool
  /// The interaction that shows the caret, the selection, the loupe and the edit menu.
  let interaction = UITextInteraction(for: .editable)
  /// The interaction that draws the caret and the selection, which the text interaction has, or one of the session.
  var display: UITextSelectionDisplayInteraction?
  /// Whether the session added the display interaction, which it removes at the end.
  var addsDisplay = false
  /// The view that drew the caret of the display interaction before the session, which it draws with again at the end.
  var replacedCursorView: (any UIView & UITextCursorView)?
  /// The line under the marked characters.
  let markLayer = CAShapeLayer()
  /// The gesture that drags a handle of the selection where the text interaction doesn't: on a turned text, and from
  /// the knob of a handle that sticks out of the lines.
  let handlePan = UIPanGestureRecognizer()
  /// The end of the selection whose handle is dragged, or `nil`.
  var draggedEnd: SelectionEnd?
  /// The end of the selection whose handle the latest touch is on, where the view drags it, or `nil`.
  var touchedHandle: SelectionEnd?
  /// The position of the end of the selection that isn't dragged.
  var handleAnchor = 0
  /// Where the finger that may drag a handle touched the view.
  var handleTouchDown = CGPoint.zero
  /// The distance from the finger to the caret of the dragged end, which the caret keeps.
  var handleOffset = CGVector.zero
  /// The loupe that shows the dragged end.
  var handleLoupe: UITextLoupeSession?
  /// The edit menu that the view shows when a person lets go of a handle that it drags, as the text interaction shows
  /// its menu when a person lets go of a handle that the interaction drags, and when a person lets go of the caret
  /// without moving it.
  lazy var editMenu = UIEditMenuInteraction(delegate: self)
  /// The selection when the loupe of the text interaction began, while a person presses the caret, or `nil`.
  var pressedSelection: Range<Int>?
  /// The selection that the view shows the edit menu for, until it hides the menu, or `nil`.
  var editMenuSelection: Range<Int>?
  /// The identifier of the configuration of the edit menu that the view shows, which tells it from a menu that hides
  /// after the view shows another one.
  var editMenuIdentifier: NSUUID?
  /// Where the characters are, which the changes of the text find again.
  private var cachedLayout: (text: [Character], characters: [CharacterGeometry?])??

  init(element: SVGDocument.Element, view: SVGUIView, text: SVGStyledText, isVertical: Bool) {
    self.element = element
    self.view = view
    state = view.textEditingState
    self.text = Array(text.string)
    attributes = Self.lineFeedsWithoutAttributes(Array(text.string), text.characterAttributes)
    self.isVertical = isVertical
    goesUp = StyledTextContent.goesUp(element)
    selection = self.text.count..<self.text.count
    super.init()
    markLayer.fillColor = nil
    markLayer.lineWidth = 2
  }

  /// Tells the observers of the state that a value changed.
  func tellState(_ change: SVGTextEditing.Change) {
    state?.sessionDidChange(change, of: self)
  }

  /// Begins a finding of the transform, and gives its number.
  func beginTransformRequest() -> Int {
    transformRequest += 1
    return transformRequest
  }

  /// Takes the transform that a finding found, unless the session has the transform of a later finding, and returns
  /// whether it took it.
  @discardableResult
  func takeTransform(_ transform: CGAffineTransform, of request: Int) -> Bool {
    guard request > takenTransformRequest else { return false }
    takenTransformRequest = request
    self.transform = transform
    return true
  }

  /// The text with the attributes of its runs.
  var styledText: SVGStyledText {
    SVGStyledText(characters: text, attributes: attributes)
  }

  /// The attributes of characters, with none for the line feeds, which aren't in a run.
  static func lineFeedsWithoutAttributes(_ text: [Character], _ attributes: [[String: String]]) -> [[String: String]] {
    zip(text, attributes).map { $0 == "\n" ? [:] : $1 }
  }

  /// The attributes that a character typed in place of a range takes: the typing attributes, or the ones of the
  /// character before it in its line, or else of the character after it in its line.
  func inheritedAttributes(at range: Range<Int>) -> [String: String] {
    if let typingAttributes { return typingAttributes }
    // A selection that is replaced gives the attributes of its first character.
    if !range.isEmpty, text[range.lowerBound] != "\n" {
      return attributes[range.lowerBound]
    }
    if range.lowerBound > 0, text[range.lowerBound - 1] != "\n" {
      return attributes[range.lowerBound - 1]
    }
    if range.upperBound < text.count, text[range.upperBound] != "\n" {
      return attributes[range.upperBound]
    }
    return [:]
  }

  /// Whether the element has the text that the session edits, with the attributes of its runs, such as after only the
  /// width that its lines wrap in changed.
  var hasTextOfElement: Bool {
    guard let styled = element.styledText else { return false }
    let characters = Array(styled.string)
    return characters == text
      && Self.lineFeedsWithoutAttributes(characters, styled.characterAttributes) == attributes
  }

  /// Reads the text of the element again, after an app changed it, and keeps the selection in it.
  func reload() -> Bool {
    guard let styled = element.styledText else { return false }
    text = Array(styled.string)
    attributes = Self.lineFeedsWithoutAttributes(text, styled.characterAttributes)
    selection = selection.clamped(to: 0..<text.count)
    marked = nil
    beforeMarking = nil
    typingAttributes = nil
    invalidateLayout()
    tellState(.text)
    return true
  }

  /// The rendered characters and where they are, in the user space of the text.
  var layout: (text: [Character], characters: [CharacterGeometry?])? {
    if let cachedLayout { return cachedLayout }
    let found = view?.editedCharacterGeometry(of: element.id)
    cachedLayout = .some(found)
    return found
  }

  /// Whether the document changed after the caret and the selection were placed. Whoever invalidates the layout places
  /// them, except for the changes that an app makes.
  var needsPlacing = false

  /// Forgets where the characters are, before the caret and the selection are placed again.
  func invalidateLayout() {
    needsPlacing = false
    cachedLayout = nil
    cachedIsOnPath = nil
    cachedEmptyCaret = nil
    turnCursorViews()
    tellState(.frames)
  }

  /// The offsets where the lines start: after each line feed, and where a paragraph of a text that wraps in a width
  /// wraps into another line.
  var lineStarts: [Int] {
    var starts = [0]
    for (index, character) in text.enumerated() where character == "\n" { starts.append(index + 1) }
    let wraps = StyledTextContent.wrapOffsets(of: element)
    return wraps.isEmpty ? starts : Array(Set(starts + wraps)).sorted()
  }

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
}

// MARK: - Beginning and ending

extension SVGUIView {
  /// The text element that a person types into, or `nil` if the view doesn't edit text.
  public var editedTextElement: SVGDocument.Element? {
    textEditing?.element
  }

  /// The text that a person types into, with a line feed between the lines, or `nil` if the view doesn't edit text.
  ///
  /// A text with an ``SVGDocument/Element/inlineSize`` has a line feed between its paragraphs, and none where a
  /// paragraph wraps into another line.
  public var editedText: String? {
    textEditing.map { String($0.text) }
  }

  /// Begins the editing of a `text` element, where a person types and selects text as in a text field, and returns
  /// whether it began.
  ///
  /// The view becomes the first responder, shows the keyboard, and shows the caret, the selection, the loupe and the
  /// edit menu over the text. Japanese and other text that the keyboard composes is shown in the text, underlined,
  /// until it's committed. A tap outside the text, ``endTextEditing()``, new data and removing the element from the
  /// document end the editing, and the ``textEditingDelegate`` hears about the changes.
  ///
  /// The element is a `text` element of the document that the view shows, in a window, whose content is a line of
  /// character data and `tspan` elements of runs, or `tspan` elements that are lines of them: each line with an `x`
  /// attribute, or a `y` attribute in vertical text. The `tspan` of a run has no position attributes and no child
  /// elements, and ``SVGDocument/Element/styledText`` reads its attributes. The editing sets
  /// `xml:space="preserve"`, so that spaces are kept, and writes a text of more than one line as lines of that form,
  /// the next one `1.2em` after the one before it.
  ///
  /// The content can also be a `textPath` element with a line of character data and `tspan` elements of runs. The caret
  /// and the selection follow its path. Text on a path is one line, so Return types nothing, and a line break that is
  /// pasted becomes a space. The characters that go past the end of the path stay in the text, and aren't drawn.
  ///
  /// - Parameters:
  ///   - element: The `text` element to edit.
  ///   - range: The characters to select, counted in `Character`s of the text with a line feed between the lines, or
  ///     `nil` to put the caret at the end.
  /// - Returns: `false` if the element isn't such a `text` element, its `textPath` has no path, or the view isn't in a
  ///   window.
  @discardableResult
  public func beginTextEditing(of element: SVGDocument.Element, selecting range: Range<Int>? = nil) async -> Bool {
    guard element.document === document, holdsDocument, element.isConnected, element.localName == "text", window != nil
    else {
      return false
    }
    guard let styled = element.styledText else { return false }
    // A `textPath` without a path renders nothing, so a caret has no place.
    if StyledTextContent.textPath(of: element) != nil, emptyCaret(of: element) == nil { return false }
    endTextEditing()
    let session = TextEditingSession(
      element: element, view: self, text: styled, isVertical: StyledTextContent.isVertical(element))
    element.setAttribute("xml:space", to: "preserve")
    // Character data between the lines would be rendered with the spaces kept, so the text is written again in the
    // form that the editing writes, which keeps what's already in that form.
    StyledTextContent.write(styled, into: element)
    if let range {
      session.selection = range.clamped(to: 0..<session.text.count)
    }
    textEditing = session
    let request = session.beginTransformRequest()
    await session.state?.willFindTransform?()
    let transform = await element.transformToView() ?? .identity
    // The editing can have ended while the transform was found.
    guard textEditing === session else { return false }
    session.takeTransform(transform, of: request)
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
    session.hasBegun = true
    session.state?.sessionDidBegin(session)
    textEditingDelegate?.svgViewDidBeginTextEditing(self, element: element)
    return true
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

  /// Places the caret, the selection and the line under the marked characters again after an app changes the document
  /// while a text is edited, such as its font size, its `transform`, or the shape that it's on.
  ///
  /// The changes made in one turn of the run loop place them once. The selection stays where it is in the text, so the
  /// keyboard isn't told, as in `refreshTextEditingTransform()`. A change that the editing itself makes places them
  /// before the turn ends, and then nothing is left to do.
  ///
  /// The editing ends here too if the text is no longer in the document. An app that moves the text can remove it before
  /// it inserts it elsewhere, so the end waits for the changes of the turn.
  func documentDidChangeWhileEditing() {
    guard let session = textEditing else { return }
    let isWaiting = session.needsPlacing
    session.invalidateLayout()
    session.needsPlacing = true
    guard !isWaiting else { return }
    Task { @MainActor [weak self, weak session] in
      guard let self, let session, textEditing === session else { return }
      guard session.element.isConnected else {
        endTextEditing()
        return
      }
      guard session.needsPlacing else { return }
      session.needsPlacing = false
      updateMarkLayer(of: session)
      session.display?.setNeedsSelectionUpdate()
      if session.marked != nil {
        reactivateDisplay(of: session)
      }
      refreshTextEditingTransform()
    }
  }

  /// Finds the transform of the text that is edited again, after the view or how it places the document changed, and
  /// shows the caret and the selection there.
  func refreshTextEditingTransform() {
    guard let session = textEditing else { return }
    let request = session.beginTransformRequest()
    Task {
      guard let transform = await session.element.transformToView(), textEditing === session,
        request > session.takenTransformRequest
      else { return }
      // The selection stays where it is in the text, and only its place in the view changes, so the keyboard isn't
      // told that it changes: the keyboard accepts the autocorrection that it offers, and collapses the selection, when
      // it hears that the selection changed.
      session.takeTransform(transform, of: request)
      updateMarkLayer(of: session)
      session.display?.setNeedsSelectionUpdate()
    }
  }

  /// Ends the editing of text, commits the characters that the keyboard composes, and hides the keyboard. It does
  /// nothing if the view doesn't edit text.
  public func endTextEditing() {
    guard let session = textEditing else { return }
    if session.marked != nil {
      unmarkText()
      // The app can end the editing when it hears of the change.
      guard textEditing === session else { return }
    }
    textEditing = nil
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
    session.markLayer.removeFromSuperlayer()
    // The state changes before the keyboard hides. Hiding it lays out the SwiftUI views around, and on iOS 18 a view that
    // reads the state then can miss a change that comes right after, and keep showing the editing.
    session.state?.sessionDidEnd(session)
    resignFirstResponder()
    textEditingDelegate?.svgViewDidEndTextEditing(self, element: session.element)
    if session.hasBegun { onTextEditingEnd?(session.element) }
  }

  /// Whether a point of the view is outside the text that is edited, where a tap ends the editing.
  ///
  /// The text is the rectangle along its angle around its caret and lines, so that a tap away from a turned text ends
  /// the editing too, and a tap just outside the lines ends it at any scale of the view. The handles of the selection
  /// stick out of the lines, and a finger that taps the caret, such as at the end of the text, can touch just outside
  /// the lines, so a tap as near to the caret or a handle as a finger holds a handle isn't outside the text. A text on a
  /// path is the cells of its characters, so that a tap in the middle of a circle that the text goes around ends the
  /// editing.
  func isOutsideEditedText(_ point: CGPoint, of session: TextEditingSession) -> Bool {
    let isInText =
      session.isOnPath
      ? path(of: characterCells(in: 0..<session.text.count, of: session)).contains(point)
      : editedTextArea(of: session).contains(point)
    guard !isInText, selectionHandle(at: point) == nil else { return false }
    guard session.selection.isEmpty else { return true }
    let reach = Self.selectionHandleReach
    return caret(at: session.selection.lowerBound, in: session).squaredDistance(to: point) > reach * reach
  }

  /// The rectangle along the angle of the text that is edited around its caret and its lines, in the coordinates of
  /// the view. It's the bounds of the caret and the lines for a text that isn't turned.
  func editedTextArea(of session: TextEditingSession) -> TurnedRect {
    var corners = caret(at: session.selection.lowerBound, in: session).corners
    for rect in selectionRects(for: TextEditingRange(0..<session.text.count)) {
      corners += TurnedRect(rect: rect.rect, transform: rect.transform).corners
    }
    return TurnedRect(around: corners, angle: session.angle)
  }

  /// The rectangle around characters of the text that is edited in the coordinates of the view, or around the caret
  /// where there are none, or where nothing is drawn for them.
  func frame(of range: Range<Int>, in session: TextEditingSession) -> CGRect {
    let frame =
      range.isEmpty
      ? .null
      : selectionRects(for: TextEditingRange(range)).reduce(CGRect.null) {
        $0.union($1.rect.applying($1.transform))
      }
    guard frame.isNull else { return frame }
    let caret = caret(at: range.lowerBound, in: session)
    return caret.rect.applying(caret.transform)
  }

  // MARK: - Changing the text

  /// Replaces characters of the text, and puts the selection and the marked characters where they're given.
  private func replace(
    _ range: Range<Int>, with characters: [Character], selection: Range<Int>, marked: Range<Int>?,
    notifies: Bool = false
  ) {
    guard let session = textEditing else { return }
    let range = range.clamped(to: 0..<session.text.count)
    session.replacementsDuringSelectionChange?.append((range, characters.count))
    if notifies { session.inputDelegate?.textWillChange(self) }
    // The interaction moves the caret with the selection. The selection doesn't change while the keyboard composes
    // characters, which it marks.
    let movesSelection = session.marked == nil && marked == nil
    if movesSelection { session.inputDelegate?.selectionWillChange(self) }
    let wasMarked = session.marked != nil
    // The text and the selection before the change that the delegate hears of, which are the ones before the marked
    // characters began.
    let old = session.beforeMarking ?? (session.styledText, session.selection)
    // The characters take the attributes of the typing or of the characters around them.
    let inherited = session.inheritedAttributes(at: range)
    session.text.replaceSubrange(range, with: characters)
    session.attributes.replaceSubrange(range, with: characters.map { $0 == "\n" ? [:] : inherited })
    session.selection = selection.clamped(to: 0..<session.text.count)
    session.marked = marked?.clamped(to: 0..<session.text.count)
    let isMarked = session.marked != nil
    session.beforeMarking = isMarked ? old : nil
    StyledTextContent.write(session.styledText, into: session.element)
    session.invalidateLayout()
    session.tellState(.text)
    updateMarkLayer(of: session)
    if movesSelection { session.inputDelegate?.selectionDidChange(self) }
    session.display?.setNeedsSelectionUpdate()
    if wasMarked || isMarked {
      reactivateDisplay(of: session)
    }
    if notifies { session.inputDelegate?.textDidChange(self) }
    // The delegate can change the document or end the editing, so it's called once, after everything else. The marked
    // characters change the text once, when they're committed.
    if !isMarked, session.styledText != old.text {
      tellTextChange(of: session.element, from: old.text, selection: old.selection)
    } else if wasMarked || isMarked {
      textEditingDelegate?.svgView(self, didChangeMarkedTextOf: session.element)
    }
  }

  /// Tells the delegate and the handler that the text of the element or the attributes of its runs changed.
  private func tellTextChange(of element: SVGDocument.Element, from old: SVGStyledText, selection: Range<Int>) {
    textEditingDelegate?.svgView(self, didChangeTextOf: element, fromStyledText: old, selection: selection)
    onTextChange?(SVGTextChange(element: element, oldText: old, oldSelection: selection))
  }

  /// Activates the display of the selection again, after the marked characters or where they are change.
  ///
  /// When the keyboard begins or ends marking characters, UIKit deactivates the selection display of a view whose text
  /// interaction the view adds itself, right after it sets or commits them, which hides the caret until the editing
  /// ends. The display also keeps the selection that it had when the keyboard began marking, since the keyboard isn't
  /// told that the selection changes while it marks. Activating the display again reads the selection again.
  private func reactivateDisplay(of session: TextEditingSession) {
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

  /// Whether a person types into a text of the document.
  var isEditingText: Bool { textEditing != nil }

  /// The view takes the input of the keyboard while it edits text.
  override public var canBecomeFirstResponder: Bool {
    textEditing != nil
  }

  override public func tintColorDidChange() {
    super.tintColorDidChange()
    textEditing.map(updateMarkColor(of:))
  }

  func updateMarkLayer(of session: TextEditingSession) {
    guard let marked = session.marked, !marked.isEmpty else {
      session.markLayer.path = nil
      return
    }
    let path = CGMutablePath()
    for rect in selectionRects(for: TextEditingRange(marked)) {
      let line = rect.rect
      if session.isVertical {
        path.move(to: CGPoint(x: line.minX, y: line.minY), transform: rect.transform)
        path.addLine(to: CGPoint(x: line.minX, y: line.maxY), transform: rect.transform)
      } else {
        path.move(to: CGPoint(x: line.minX, y: line.maxY), transform: rect.transform)
        path.addLine(to: CGPoint(x: line.maxX, y: line.maxY), transform: rect.transform)
      }
    }
    session.markLayer.path = path
  }

  // MARK: - Geometry

  /// The point on the baseline where a caret at an offset of the text stands, and the vectors from it to the top and
  /// the bottom of the line, in the user space of the text.
  private func caretGeometry(at offset: Int, in session: TextEditingSession) -> CaretGeometry {
    let text = session.text
    let offset = min(max(offset, 0), text.count)
    let characters = session.layout?.characters ?? []
    if session.isOnPath {
      return caretGeometry(at: offset, onPathWith: characters, in: session)
    }
    // The index of each character among the rendered characters, which leave out the line feeds.
    func rendered(_ offset: Int) -> Int { offset - text[..<offset].count(where: { $0 == "\n" }) }
    let fontSize = Self.pixels(element: session.element, property: "font-size") ?? 16
    let defaultAscent = session.isVertical ? CGPoint(x: fontSize / 2, y: 0) : CGPoint(x: 0, y: -0.8 * fontSize)
    let defaultDescent = session.isVertical ? CGPoint(x: -fontSize / 2, y: 0) : CGPoint(x: 0, y: 0.2 * fontSize)
    if offset < text.count, text[offset] != "\n", characters.indices.contains(rendered(offset)),
      let character = characters[rendered(offset)]
    {
      return (character.start, character.ascent, character.descent)
    }
    if offset > 0, text[offset - 1] != "\n", characters.indices.contains(rendered(offset) - 1),
      let character = characters[rendered(offset) - 1]
    {
      return (character.end, character.ascent, character.descent)
    }
    // An empty line is a line after the nearest line with a character, or the position of the text.
    let lineStarts = session.lineStarts
    let line = lineStarts.lastIndex(where: { $0 <= offset }) ?? 0
    let lineHeight = 1.2 * fontSize
    for (other, lineStart) in lineStarts.enumerated() where lineStart < text.count && text[lineStart] != "\n" {
      guard characters.indices.contains(rendered(lineStart)), let character = characters[rendered(lineStart)] else {
        continue
      }
      let lines = CGFloat(line - other)
      let isLeft = StyledTextContent.linesGoLeft(session.element)
      let shift =
        session.isVertical ? CGPoint(x: (isLeft ? -1 : 1) * lines * lineHeight, y: 0) : CGPoint(x: 0, y: lines * lineHeight)
      return (
        CGPoint(x: character.start.x + shift.x, y: character.start.y + shift.y), character.ascent, character.descent
      )
    }
    let x = Self.number(session.element.attribute("x")) ?? 0
    let y = Self.number(session.element.attribute("y")) ?? 0
    let direction: CGFloat = StyledTextContent.linesGoLeft(session.element) ? -1 : 1
    let shift =
      session.isVertical
      ? CGPoint(x: direction * CGFloat(line) * lineHeight, y: 0) : CGPoint(x: 0, y: CGFloat(line) * lineHeight)
    return (CGPoint(x: x + shift.x, y: y + shift.y), defaultAscent, defaultDescent)
  }

  /// Where a caret of a text on a path stands: at the start of the character after it, or where that isn't on the path,
  /// at the end of the closest character before it that is, or else at the start of the closest one after it.
  private func caretGeometry(
    at offset: Int, onPathWith characters: [CharacterGeometry?], in session: TextEditingSession
  ) -> CaretGeometry {
    if characters.indices.contains(offset), let character = characters[offset] {
      return (character.start, character.ascent, character.descent)
    }
    if let character = characters.prefix(offset).last(where: { $0 != nil }) ?? nil {
      return (character.end, character.ascent, character.descent)
    }
    if let character = characters.dropFirst(offset).first(where: { $0 != nil }) ?? nil {
      return (character.start, character.ascent, character.descent)
    }
    if let caret = session.cachedEmptyCaret { return caret }
    let caret = emptyCaret(of: session.element) ?? (.zero, CGPoint(x: 0, y: -1), .zero)
    session.cachedEmptyCaret = caret
    return caret
  }

  /// Where the caret of a text on a path stands while the text is empty, or `nil` if its `textPath` has no path: where
  /// a character typed into it goes, which is measured in a scratch copy of the document. If that isn't on the path,
  /// the caret stands at the start of the path, or as close to it as a character is on the path.
  private func emptyCaret(of element: SVGDocument.Element) -> CaretGeometry? {
    guard let textPath = StyledTextContent.textPath(of: element) else { return nil }
    let style = textPath.computedStyle
    let isRightToLeft = style.property("direction") == "rtl"
    for startOffset in [nil, "0", "50%", "100%"] {
      let scratch = SVGDocument.Element(document: element.document.scratchCopy(), id: textPath.id)
      scratch.textContent = "l"
      if let startOffset { scratch.setAttribute("startOffset", to: startOffset) }
      guard let measured = characterGeometry(of: element.id, writtenIn: scratch.document), !measured.text.isEmpty else {
        return nil
      }
      guard let character = measured.characters.lazy.compactMap(\.self).first else { continue }
      let point =
        switch style.property("text-anchor") {
        case "middle":
          CGPoint(x: (character.start.x + character.end.x) / 2, y: (character.start.y + character.end.y) / 2)
        case "end": isRightToLeft ? character.start : character.end
        default: isRightToLeft ? character.end : character.start
        }
      return (point, character.ascent, character.descent)
    }
    return (.zero, CGPoint(x: 0, y: -1), .zero)
  }

  /// The angle of the caret at an offset of a text on a path, in the coordinates of the view, which is the one of the
  /// path there.
  func angle(at offset: Int, in session: TextEditingSession) -> CGFloat {
    let (_, ascent, descent) = caretGeometry(at: offset, in: session)
    return Self.angle(ascent: ascent, descent: descent, in: session)
  }

  /// The angle that the line of a character is turned by in the view, from the vectors across it.
  private static func angle(ascent: CGPoint, descent: CGPoint, in session: TextEditingSession) -> CGFloat {
    let across = CGPoint(x: ascent.x - descent.x, y: ascent.y - descent.y)
    let transform = session.transform
    let x = across.x * transform.a + across.y * transform.c
    let y = across.x * transform.b + across.y * transform.d
    // The ascent goes up from a horizontal line, and to the right from a vertical one.
    return session.isVertical ? atan2(y, x) : atan2(x, -y)
  }

  /// The cells of the characters of a range of a text on a path that are on the path, in the coordinates of the view.
  /// The characters of a ligature have one cell.
  private func characterCells(
    in range: Range<Int>, of session: TextEditingSession
  ) -> [(corners: [CGPoint], angle: CGFloat, start: CGPoint, end: CGPoint)] {
    let characters = session.layout?.characters ?? []
    var last: CharacterGeometry?
    var cells = [(corners: [CGPoint], angle: CGFloat, start: CGPoint, end: CGPoint)]()
    for index in range.clamped(to: characters.indices) {
      guard let character = characters[index], character != last else { continue }
      last = character
      cells.append(
        (
          character.textCorners.map { $0.applying(session.transform) },
          Self.angle(ascent: character.ascent, descent: character.descent, in: session),
          character.start.applying(session.transform), character.end.applying(session.transform)
        ))
    }
    return cells
  }

  /// Whether a character goes on where another one ends.
  private static func isClose(_ end: CGPoint, _ start: CGPoint) -> Bool {
    abs(end.x - start.x) < 0.5 && abs(end.y - start.y) < 0.5
  }

  /// The area that cells of characters cover, with the gaps between the cells next to each other, such as where the path
  /// turns them apart.
  private func path(of cells: [(corners: [CGPoint], angle: CGFloat, start: CGPoint, end: CGPoint)]) -> CGPath {
    let path = CGMutablePath()
    func add(_ corners: [CGPoint]) {
      // The polygons go around the same way, so that they don't cut holes in each other.
      let area = zip(corners, corners.dropFirst() + corners.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
      path.addLines(between: area < 0 ? corners.reversed() : corners)
      path.closeSubpath()
    }
    for (index, cell) in cells.enumerated() {
      add(cell.corners)
      guard index > 0 else { continue }
      let previous = cells[index - 1].corners
      add([previous[1], previous[2], cell.corners[3]])
      add([previous[1], cell.corners[3], cell.corners[0]])
    }
    return path
  }

  /// The first number of a list of numbers or lengths in pixels, such as an `x` attribute.
  private static func number(_ text: String?) -> CGFloat? {
    guard let first = text?.split(whereSeparator: { $0 == " " || $0 == "," }).first else { return nil }
    return Double(first.hasSuffix("px") ? first.dropLast(2) : first).map { CGFloat($0) }
  }

  /// A computed value of an element in pixels.
  private static func pixels(element: SVGDocument.Element, property: String) -> CGFloat? {
    number(element.computedStyle.property(property))
  }
}

// MARK: - UITextInput

extension SVGUIView: UITextInput {
  public var hasText: Bool {
    !(textEditing?.text.isEmpty ?? true)
  }

  public func insertText(_ text: String) {
    guard let session = textEditing else { return }
    // Text on a path is one line, so Return only commits the characters that the keyboard composes.
    if session.isOnPath, !text.isEmpty, text.allSatisfy(\.isNewline) {
      unmarkText()
      return
    }
    let range = session.marked ?? session.selection
    let characters = characters(of: text, in: session)
    let caret = range.lowerBound + characters.count
    replace(range, with: characters, selection: caret..<caret, marked: nil)
  }

  /// The characters of text that is put into the text that is edited, with a space in place of each line break in a text
  /// on a path.
  private func characters(of text: String, in session: TextEditingSession) -> [Character] {
    session.isOnPath ? StyledTextContent.onOneLine(text) : Array(text)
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
    set {
      guard let session = textEditing, let range = newValue as? TextEditingRange else { return }
      var selection = range.range
      // While the keyboard marks characters, it sets the selection in them itself, and isn't told.
      guard selection.clamped(to: 0..<session.text.count) != session.selection, session.marked == nil else {
        session.selection = selection.clamped(to: 0..<session.text.count)
        session.typingAttributes = nil
        session.display?.setNeedsSelectionUpdate()
        return
      }
      // The keyboard is told that the selection changes, as a text view tells it when a person selects text, so that
      // it settles what it offers for the selection before, such as an autocorrection of the word at the caret.
      // Otherwise it applies a pending autocorrection later, such as when the person touches a button, to the new
      // selection. The keyboard replaces the characters while it's told, before the new selection, so the selection
      // moves with the characters that it replaces.
      let records = session.replacementsDuringSelectionChange == nil
      if records { session.replacementsDuringSelectionChange = [] }
      session.inputDelegate?.selectionWillChange(self)
      for replacement in session.replacementsDuringSelectionChange ?? [] {
        func moved(_ offset: Int) -> Int {
          Self.offset(offset, after: replacement.range, replacedWith: replacement.count)
        }
        selection = moved(selection.lowerBound)..<moved(selection.upperBound)
      }
      if records { session.replacementsDuringSelectionChange = nil }
      // The keyboard can end the editing while it's told.
      guard textEditing === session else { return }
      session.selection = selection.clamped(to: 0..<session.text.count)
      session.typingAttributes = nil
      session.inputDelegate?.selectionDidChange(self)
      session.display?.setNeedsSelectionUpdate()
    }
  }

  /// Where a position of the text is after a range of characters was replaced with a number of characters: a position
  /// before them stays, one after them moves with the change of the count, and one in them goes to the end of the new
  /// characters.
  static func offset(_ offset: Int, after range: Range<Int>, replacedWith count: Int) -> Int {
    if offset <= range.lowerBound { return offset }
    if offset >= range.upperBound { return offset + count - range.count }
    return range.lowerBound + count
  }

  public var markedTextRange: UITextRange? {
    textEditing?.marked.map { TextEditingRange($0) }
  }

  public var markedTextStyle: [NSAttributedString.Key: Any]? {
    get { textEditing?.markedTextStyle }
    set { textEditing?.markedTextStyle = newValue }
  }

  public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
    guard let session = textEditing else { return }
    let range = session.marked ?? session.selection
    let marked = markedText ?? ""
    let characters = characters(of: marked, in: session)
    // The selected range is in UTF-16 code units of the marked text.
    func characterOffset(_ utf16Offset: Int) -> Int {
      let index = String.Index(utf16Offset: min(max(utf16Offset, 0), marked.utf16.count), in: marked)
      return marked.distance(from: marked.startIndex, to: index)
    }
    let start = range.lowerBound
    let selectionStart = start + characterOffset(selectedRange.location)
    let selectionEnd = start + characterOffset(selectedRange.location + selectedRange.length)
    let newMarked: Range<Int>? = characters.isEmpty ? nil : start..<(start + characters.count)
    replace(range, with: characters, selection: selectionStart..<selectionEnd, marked: newMarked)
  }

  public func unmarkText() {
    guard let session = textEditing, let marked = session.marked else { return }
    let characters = Array(session.text[marked])
    replace(marked, with: characters, selection: session.selection, marked: nil)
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
      // The position in the line before or after, at the same column, or at the end of a shorter line.
      let text = session.text
      let lineStarts = session.lineStarts
      guard let line = lineStarts.lastIndex(where: { $0 <= position.offset }) else { return nil }
      let column = position.offset - lineStarts[line]
      let target = line + (direction == .down ? offset : -offset)
      guard lineStarts.indices.contains(target) else { return nil }
      let end = target + 1 < lineStarts.count ? lineStarts[target + 1] - 1 : text.count
      return TextEditingPosition(min(lineStarts[target] + column, end))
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

  /// The caret at an offset of the text: a thin bar across the line, which the angle of the text turns, or the one of
  /// the path at the offset.
  func caret(at offset: Int, in session: TextEditingSession) -> TurnedRect {
    let (point, ascent, descent) = caretGeometry(at: offset, in: session)
    let top = CGPoint(x: point.x + ascent.x, y: point.y + ascent.y).applying(session.transform)
    let bottom = CGPoint(x: point.x + descent.x, y: point.y + descent.y).applying(session.transform)
    let angle = session.isOnPath ? Self.angle(ascent: ascent, descent: descent, in: session) : session.angle
    let line = TurnedRect(around: [top, bottom], angle: angle)
    let rect = line.rect
    return TurnedRect(
      rect: session.isVertical
        ? CGRect(x: rect.minX, y: rect.midY - 1, width: rect.width, height: 2)
        : CGRect(x: rect.midX - 1, y: rect.minY, width: 2, height: rect.height),
      transform: line.transform)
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

  public func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
    guard let session = textEditing, let range = range as? TextEditingRange,
      let characters = session.layout?.characters
    else { return [] }
    if session.isOnPath {
      return selectionRects(of: selectionRects(onPath: range.range, of: session), in: session)
    }
    let text = session.text
    let angle = session.angle
    var rects = [TurnedRect]()
    var rendered = 0
    var line: [CGPoint]?
    let wraps = Set(StyledTextContent.wrapOffsets(of: session.element))
    for (offset, character) in text.enumerated() {
      if character == "\n" || wraps.contains(offset) {
        if let current = line { rects.append(TurnedRect(around: current, angle: angle)) }
        line = nil
        if character == "\n" { continue }
      }
      defer { rendered += 1 }
      guard range.range.contains(offset), characters.indices.contains(rendered),
        let geometry = characters[rendered]
      else { continue }
      line = (line ?? []) + geometry.textCorners.map { $0.applying(session.transform) }
    }
    if let current = line { rects.append(TurnedRect(around: current, angle: angle)) }
    return selectionRects(of: rects, in: session)
  }

  /// The rectangles of a range of a text on a path, one for each character, or for characters next to each other where
  /// the path is straight.
  private func selectionRects(onPath range: Range<Int>, of session: TextEditingSession) -> [TurnedRect] {
    var pieces = [(corners: [CGPoint], angle: CGFloat, end: CGPoint)]()
    for cell in characterCells(in: range, of: session) {
      if let last = pieces.last, abs(last.angle - cell.angle) < 1e-4, Self.isClose(last.end, cell.start) {
        pieces[pieces.count - 1].corners += cell.corners
        pieces[pieces.count - 1].end = cell.end
      } else {
        pieces.append((cell.corners, cell.angle, cell.end))
      }
    }
    return pieces.map { TurnedRect(around: $0.corners, angle: $0.angle) }
  }

  /// The rectangles as UIKit takes them, where the first one has the start of the range, and the last one its end.
  private func selectionRects(of rects: [TurnedRect], in session: TextEditingSession) -> [UITextSelectionRect] {
    rects.enumerated().map { index, rect in
      TextEditingSelectionRect(
        rect: rect.rect, containsStart: index == 0, containsEnd: index == rects.count - 1,
        isVertical: session.isVertical, transform: rect.transform)
    }
  }

  public func closestPosition(to point: CGPoint) -> UITextPosition? {
    guard let session = textEditing else { return nil }
    return closestPosition(to: point, in: 0..<(session.text.count + 1))
  }

  public func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
    guard let range = range as? TextEditingRange else { return nil }
    return closestPosition(to: point, in: range.range.lowerBound..<(range.range.upperBound + 1))
  }

  /// The offset whose caret is the closest to a point, among the offsets.
  private func closestPosition(to point: CGPoint, in offsets: Range<Int>) -> UITextPosition? {
    guard let session = textEditing else { return nil }
    var closest: (offset: Int, distance: CGFloat)?
    for offset in offsets {
      let distance = caret(at: offset, in: session).squaredDistance(to: point)
      if closest.map({ distance < $0.distance }) ?? true {
        closest = (offset, distance)
      }
    }
    return closest.map { TextEditingPosition($0.offset) }
  }

  public func characterRange(at point: CGPoint) -> UITextRange? {
    guard let session = textEditing, let position = closestPosition(to: point) as? TextEditingPosition else {
      return nil
    }
    let start = min(position.offset, max(session.text.count - 1, 0))
    return TextEditingRange(start..<min(start + 1, session.text.count))
  }

  // MARK: - Attributes of runs

  /// The text that a person types into, with the attributes of its runs, or `nil` if the view doesn't edit text.
  public var editedStyledText: SVGStyledText? {
    textEditing?.styledText
  }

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
    guard let session = textEditing, !StyledTextContent.positionAttributes.contains(name), session.marked == nil
    else { return }
    let range =
      ((range as? TextEditingRange)?.range ?? session.selection).clamped(to: 0..<session.text.count)
    guard !range.isEmpty else {
      var typing = session.inheritedAttributes(at: range)
      typing[name] = value
      session.typingAttributes = typing
      return
    }
    let old = session.styledText
    for index in range where session.text[index] != "\n" {
      session.attributes[index][name] = value
    }
    guard session.styledText != old else { return }
    session.inputDelegate?.selectionWillChange(self)
    StyledTextContent.write(session.styledText, into: session.element)
    session.invalidateLayout()
    session.tellState(.text)
    updateMarkLayer(of: session)
    session.inputDelegate?.selectionDidChange(self)
    session.display?.setNeedsSelectionUpdate()
    refreshTextEditingTransform()
    tellTextChange(of: session.element, from: old, selection: session.selection)
  }

  /// The attributes that every character of a range of the text that is edited has with the same value, or the
  /// attributes of the characters that are typed next at the caret without characters in the range, which an app
  /// shows in its controls, such as whether bold is on.
  ///
  /// - Parameter range: The characters, or `nil` for the selection.
  public func textAttributes(in range: UITextRange? = nil) -> [String: String] {
    guard let session = textEditing else { return [:] }
    let range =
      ((range as? TextEditingRange)?.range ?? session.selection).clamped(to: 0..<session.text.count)
    let characters = range.filter { session.text[$0] != "\n" }
    guard let first = characters.first else { return session.inheritedAttributes(at: range) }
    return session.attributes[first].filter { name, value in
      characters.allSatisfy { session.attributes[$0][name] == value }
    }
  }

  /// Reads the text that the view edits again, after an app wrote its content, or ends the editing if the content
  /// isn't text that the view edits.
  ///
  /// - Parameter selection: The characters to select in the new text, such as the ones that undo puts back, or `nil`
  ///   to keep the selection where it is.
  func textDidChange(of element: SVGDocument.Element, selecting selection: Range<Int>? = nil) {
    guard let session = textEditing, session.element == element else { return }
    // The app can have changed the transform before, which the layout that is placed here doesn't wait for.
    defer { refreshTextEditingTransform() }
    // Where the app changes only the width that the lines wrap in, the text and the selection stay the same, and only
    // their places change. So the characters that the keyboard composes stay marked, and the keyboard isn't told of a
    // change, as in `refreshTextEditingTransform()`.
    if session.hasTextOfElement {
      session.invalidateLayout()
      updateMarkLayer(of: session)
      session.display?.setNeedsSelectionUpdate()
      if session.marked != nil {
        reactivateDisplay(of: session)
      }
      // A selection that the app gives moves as a person moves it, and the keyboard is told.
      if let selection { selectedTextRange = TextEditingRange(selection) }
      return
    }
    session.inputDelegate?.textWillChange(self)
    session.inputDelegate?.selectionWillChange(self)
    let reloaded = session.reload()
    if let selection { session.selection = selection.clamped(to: 0..<session.text.count) }
    updateMarkLayer(of: session)
    session.inputDelegate?.selectionDidChange(self)
    session.inputDelegate?.textDidChange(self)
    session.display?.setNeedsSelectionUpdate()
    if !reloaded {
      endTextEditing()
    }
  }

  /// Sets an attribute of the selection to a value, or removes it if every character of the selection has it, as
  /// the edit menu and the keyboard toggle bold and italic.
  ///
  /// The characters are on where their runs or the text that they inherit from have a value that is on, such as a
  /// `font-weight` of 700 for bold, as the text looks. Where the text is on, the characters are turned off with the
  /// value that is off, such as `normal`, and on by removing the attribute of their runs, and elsewhere the other way
  /// around.
  private func toggleTextAttribute(_ name: String, on: String, off: String, isOn valueIsOn: (String) -> Bool) {
    guard let session = textEditing else { return }
    let inherited = session.element.computedStyle.property(name).map(valueIsOn) ?? false
    func isOn(_ attributes: [String: String]) -> Bool {
      attributes[name].map(valueIsOn) ?? inherited
    }
    let range = session.selection
    let characters = range.filter { session.text[$0] != "\n" }
    let allOn =
      characters.isEmpty
      ? isOn(session.inheritedAttributes(at: range)) : characters.allSatisfy { isOn(session.attributes[$0]) }
    // The characters take the value that they inherit where it's the one that they get.
    setTextAttribute(name, to: allOn ? (inherited ? off : nil) : (inherited ? nil : on))
  }

  /// Whether a person can change the attributes of the text with the edit menu and the keyboard, which the view or the
  /// state of the editing allows.
  private var offersTextAttributes: Bool {
    allowsEditingTextAttributes || textEditing?.state?.allowsEditingTextAttributes == true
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

  /// Makes the selection bold, or not bold if all of it is.
  func toggleBold() {
    toggleTextAttribute("font-weight", on: "bold", off: "normal") {
      $0 == "bold" || $0 == "bolder" || (Double($0) ?? 0) >= 600
    }
  }

  override public func toggleItalics(_: Any?) {
    guard offersTextAttributes else { return }
    toggleItalic()
  }

  /// Makes the selection italic, or not italic if all of it is.
  func toggleItalic() {
    toggleTextAttribute("font-style", on: "italic", off: "normal") {
      $0.hasPrefix("italic") || $0.hasPrefix("oblique")
    }
  }

  override public func toggleUnderline(_: Any?) {
    guard offersTextAttributes else { return }
    toggleUnderline()
  }

  /// Underlines the selection, or removes the underline of its runs if every character of it has one.
  ///
  /// A run can't remove the underline that the text or an element around it declares, which decorates every
  /// character of the text, as CSS propagates the lines of `text-decoration` rather than inheriting them, so the
  /// toggle does nothing in such text.
  func toggleUnderline() {
    guard let session = textEditing, !session.element.hasUnderlineInEffect else { return }
    func isOn(_ attributes: [String: String]) -> Bool {
      attributes["text-decoration"]?.split(separator: " ").contains("underline") ?? false
    }
    let range = session.selection
    let characters = range.filter { session.text[$0] != "\n" }
    let allOn =
      characters.isEmpty
      ? isOn(session.inheritedAttributes(at: range)) : characters.allSatisfy { isOn(session.attributes[$0]) }
    setTextAttribute("text-decoration", to: allOn ? nil : "underline")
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
