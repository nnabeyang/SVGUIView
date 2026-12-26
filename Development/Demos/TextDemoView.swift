import SVGUIView
import SwiftUI
import UniformTypeIdentifiers

/// The demonstration of typing text onto a picture, as Markup of the Photos app adds text to photos.
struct TextDemo: Hashable {}

/// Shows a picture where a tap adds a text and types into it. As in Markup:
///
/// - A tap on a text selects it with a frame, and a tap on the selected text, or a double tap on a text, edits it with
///   the caret at its end.
/// - One finger moves the selected text, and two fingers turn it about its center.
/// - A tap outside the text ends the editing, and a text left empty is removed.
///
/// The text over the sun is on a circle around it, which the characters that a person types into it follow. A button takes
/// the selected text off the circle and puts it on, and a handle where the text starts moves it along the circle, and
/// to the inside of the circle where the finger leaves it.
///
/// The controls change the fill, the size, the alignment and the outline of the selected text. While a text is
/// edited, the picture keeps its size, and moves up only where the keyboard would cover the text.
///
/// The share menu writes the picture to an SVG file with `writeSVG(to:options:)`: as the document is, or with the circle
/// that a text follows as a path, since Chrome doesn't draw text on a circle.
struct TextDemoView: View {
  @State private var model = TextDemoModel()

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        ColorPicker("Fill", selection: control(\.fill) { model.applyFill() }, supportsOpacity: false)
          .labelsHidden()
        Stepper("\(model.fontSize)", value: control(\.fontSize) { model.applyFontSize() }, in: 8...120, step: 4)
          .fixedSize()
        Picker("Alignment", selection: control(\.anchor) { model.applyAnchor() }) {
          Image(systemName: "text.alignleft").tag("start")
          Image(systemName: "text.aligncenter").tag("middle")
          Image(systemName: "text.alignright").tag("end")
        }
        .pickerStyle(.segmented)
        Toggle("Outline", isOn: control(\.outlined) { model.applyOutline() })
          .toggleStyle(.button)
      }
      .padding(.horizontal)

      // While a text is edited, these change the selection, and otherwise the selected text.
      HStack {
        Button("Bold", systemImage: "bold") { model.toggle("font-weight", value: "bold") }
        Button("Italic", systemImage: "italic") { model.toggle("font-style", value: "italic") }
        Button("Underline", systemImage: "underline") { model.toggle("text-decoration", value: "underline") }
        Spacer()
        // The picture changes its size while a text is edited, as the views of an app do when the keyboard or the
        // device turns, and the caret and the selection follow the text.
        Button("Width", systemImage: "arrow.left.and.right") {
          withAnimation { model.isNarrow.toggle() }
        }
        Button("Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { model.togglePath?() }
          .disabled(model.element == nil)
        Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }
          .disabled(!model.canUndo)
      }
      .labelStyle(.iconOnly)
      .buttonStyle(.bordered)
      .padding(.horizontal)

      TextCanvasView(model: model)
        .frame(maxWidth: model.isNarrow ? 220 : .infinity)
        .modifier(Pane(title: "SVGUIView", size: 1, isVisible: true))
        .padding(.horizontal)

      Text(model.status)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(.vertical)
    // The picture keeps its size when the keyboard shows, and the canvas moves it up instead where it has to.
    .ignoresSafeArea(.keyboard)
    .navigationTitle("Type Text")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu("Share", systemImage: "square.and.arrow.up") {
          shareLink("SVG File", options: [])
          shareLink("SVG File with Paths", options: .textShapesAsPaths)
        }
      }
    }
  }

  /// A value of a control, which changes the text only when a person changes the control, not when the control shows the
  /// style of the text that was selected.
  private func control<Value>(
    _ value: ReferenceWritableKeyPath<TextDemoModel, Value>, apply: @escaping () -> Void
  ) -> Binding<Value> {
    Binding {
      model[keyPath: value]
    } set: {
      model[keyPath: value] = $0
      apply()
    }
  }

  private func shareLink(_ title: LocalizedStringKey, options: SVGDocument.WritingOptions) -> some View {
    ShareLink(
      item: PictureFile(model: model, options: options),
      preview: SharePreview("Picture.svg", image: Image(systemName: "photo"))
    ) {
      Text(title)
    }
  }
}

/// An SVG file of the picture with its texts, which is written when the share sheet asks for it, not at every change.
private struct PictureFile: Transferable {
  let model: TextDemoModel
  let options: SVGDocument.WritingOptions

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .svg) { file in
      SentTransferredFile(try await file.write())
    }
    .suggestedFileName("Picture.svg")
  }

  /// Writes the document as it is now, and returns the URL of the file. The next file with the same options replaces it.
  @MainActor
  private func write() async throws -> URL {
    guard let document = model.editor?.document else { throw CocoaError(.fileNoSuchFile) }
    let directory = URL.temporaryDirectory.appending(path: "Picture-\(options.rawValue)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appending(path: "Picture.svg")
    try await document.writeSVG(to: url, options: options)
    return url
  }
}

/// The text that the controls change, and what the demonstration tells.
@MainActor
@Observable
final class TextDemoModel {
  var fill = Color.white
  var fontSize = 36
  var anchor = "start"
  var outlined = true
  /// Whether the picture is narrower, which changes the size of the view.
  var isNarrow = false
  var status = "Tap to add text, or drag to add a box of text."
  /// The selected text, which the controls change.
  var element: SVGDocument.Element?
  /// Called after the style of the selected text changed, which moves its frame.
  @ObservationIgnored var styleDidChange: (() -> Void)?
  /// Puts the selected text on the circle around the sun, or takes it off its path.
  @ObservationIgnored var togglePath: (() -> Void)?
  /// Puts a text back where it was before its path changed.
  @ObservationIgnored var restore: ((SVGDocument.Element, TextPlace) -> Void)?
  /// The view that edits the text, while a text is edited.
  @ObservationIgnored weak var editor: SVGUIView?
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

  /// The changes of the texts, the latest last.
  @ObservationIgnored private var undoStack = [Change]()
  var canUndo = false
  /// Removes a text that undo takes away, ending its editing.
  @ObservationIgnored var removeText: ((SVGDocument.Element) -> Void)?

  /// Remembers that a text was added, which undo removes.
  func registerAdding(_ element: SVGDocument.Element) {
    undoStack.append(.added(element))
    canUndo = true
  }

  /// Remembers a change of a text, which undo puts back with the selection before it.
  func registerUndo(of element: SVGDocument.Element, from oldText: SVGStyledText, selection: Range<Int>) {
    undoStack.append(.text(element, oldText, selection: selection))
    canUndo = true
  }

  /// Remembers a change of the width that the lines of a text wrap in, which undo puts back.
  func registerUndo(of element: SVGDocument.Element, fromWidth oldWidth: CGFloat?) {
    undoStack.append(.width(element, oldWidth))
    canUndo = true
  }

  /// Remembers that a text was put on a path, moved along it or taken off it, which undo puts back.
  func registerUndo(of element: SVGDocument.Element, from oldPlace: TextPlace) {
    undoStack.append(.place(element, oldPlace))
    canUndo = true
  }

  /// Forgets the changes of a text that was removed, which undo can't put back.
  func forget(_ element: SVGDocument.Element) {
    undoStack.removeAll { $0.element == element }
    canUndo = !undoStack.isEmpty
  }

  /// Puts the latest change of a text back: its text before, or no text where it was added.
  func undo() {
    guard let change = undoStack.popLast() else { return }
    switch change {
    case .added(let element):
      removeText?(element)
    case .text(let element, let oldText, let selection):
      element.setStyledText(oldText, selecting: selection)
      styleDidChange?()
    case .width(let element, let oldWidth):
      element.inlineSize = oldWidth
      styleDidChange?()
    case .place(let element, let oldPlace):
      restore?(element, oldPlace)
      styleDidChange?()
    }
    canUndo = !undoStack.isEmpty
  }

  /// The fill of the controls as an SVG color.
  private var fillValue: String {
    let color = UIColor(fill).resolvedColor(with: .current)
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    color.getRed(&red, green: &green, blue: &blue, alpha: nil)
    let values = [red, green, blue].map { String(Int(($0 * 255).rounded())) }
    return "rgb(\(values.joined(separator: ", ")))"
  }

  /// Sets the fill of the selection while a text is edited, or of the selected text otherwise.
  func applyFill() {
    if let editor, editor.editedTextElement != nil {
      editor.setTextAttribute("fill", to: fillValue)
    } else {
      element?.setAttribute("fill", to: fillValue)
    }
  }

  /// Sets the size of the selected text.
  func applyFontSize() {
    element?.setAttribute("font-size", to: "\(fontSize)")
    styleDidChange?()
  }

  /// Sets the alignment of the selected text.
  func applyAnchor() {
    element?.setAttribute("text-anchor", to: anchor)
    styleDidChange?()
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

  /// Sets an attribute of the selection while a text is edited, or of the selected text otherwise, or removes it
  /// where all of it has the attribute.
  func toggle(_ name: String, value: String) {
    if let editor, editor.editedTextElement != nil {
      // The view toggles the selection as it looks, also where the text inherits the attribute.
      switch name {
      case "font-weight": editor.toggleBoldface(nil)
      case "font-style": editor.toggleItalics(nil)
      default: editor.toggleUnderline(nil)
      }
    } else if let element {
      if element.attribute(name) == value {
        element.removeAttribute(name)
      } else {
        element.setAttribute(name, to: value)
      }
      styleDidChange?()
    }
  }

  /// Gives a text that was added the style of the controls.
  func applyStyle(to text: SVGDocument.Element) {
    element = text
    text.setAttribute("fill", to: fillValue)
    applyFontSize()
    applyAnchor()
    applyOutline()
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
}

/// The view of the picture, which adds, selects, moves, turns and edits texts where fingers touch it.
private struct TextCanvasView: UIViewRepresentable {
  let model: TextDemoModel

  func makeUIView(context _: Context) -> TextCanvas {
    TextCanvas(model: model)
  }

  func updateUIView(_: TextCanvas, context _: Context) {}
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

private final class TextCanvas: UIView, SVGUIViewTextEditingDelegate, UIGestureRecognizerDelegate {
  private let model: TextDemoModel
  private let svgView: SVGUIView
  /// The frame of the selected text.
  private let frameLayer = CAShapeLayer()
  /// The handle on the side of the frame of the selected text that changes the width that its lines wrap in, or on the
  /// path of the text where the text starts, which moves the text along the path.
  private let handleLayer = CAShapeLayer()
  /// The box that a finger draws across the picture to add a text whose lines wrap in its width.
  private let boxLayer = CAShapeLayer()
  /// The box of the text whose lines wrap in a width while it's edited, as wide as the width and as tall as its
  /// lines, in the layer of the view, so that it moves with the view when the keyboard moves it.
  private let editFrameLayer = CAShapeLayer()
  /// The number of the latest update of the box, so that an update that began before a change of the text, and ends
  /// after a later one, doesn't put the old box back.
  private var editFrameRequest = 0
  /// Where the handle is, in the coordinates of the canvas.
  private var handlePoint: CGPoint?
  /// The width that the lines of the selected text wrap in, or the width of its glyphs if they don't wrap, in its
  /// user space.
  private var currentWidth: CGFloat = 0
  /// The transform of the selected text to the view, which finds the place on its path for the finger.
  private var selectedTransform = CGAffineTransform.identity
  /// What the finger that drags does.
  private enum Drag {
    /// It moves the selected text.
    case move
    /// It draws a box to add a text in.
    case box
    /// It changes the width that the lines of the selected text wrap in, from the width when it began.
    case width(start: CGFloat, old: CGFloat?)
    /// It moves the selected text along its path, from the place when it began.
    case path(old: TextPlace)
  }

  private var drag = Drag.move
  /// Whether the double tap that is recognized began on the handle of the width.
  private var onHandle = false
  /// The placement of each text, which the gestures change.
  private var placements = [SVGDocument.Element: Placement]()
  /// The frame of the selected text in the coordinates of the canvas, which the gestures hit-test.
  private var selectedFrame: CGPath?
  /// The placement when a gesture began.
  private var startPlacement = Placement()
  /// Where the finger that moves the text touched the view, from which the text follows it, so that it doesn't lag
  /// by the distance that the gesture waits for before it begins.
  private var touchDown = CGPoint.zero
  /// The top of the keyboard in the window, or `nil` while it's hidden.
  private var keyboardTop: CGFloat?
  /// The gesture that moves the selected text, which the gesture of the navigation that goes back waits for.
  private var pan: UIPanGestureRecognizer?
  /// The size of the view when the frames were placed last.
  private var laidOutSize = CGSize.zero
  /// The frames while a text is edited in which the view shows its document in layers, and those of them in which the
  /// layers of the document cover the layers above them, such as the caret and the box of the text, which the UI tests
  /// read. The view shows a document in layers while it changes continuously.
  private var layerFrames = (inLayers: 0, covering: 0)
  private var layerOrderLink: CADisplayLink?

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

  init(model: TextDemoModel) {
    self.model = model
    svgView = SVGUIView(data: Data(Self.picture.utf8))
    super.init(frame: .zero)
    clipsToBounds = true
    svgView.contentMode = .scaleAspectFit
    svgView.textEditingDelegate = self
    // A person also toggles bold, italic and underline with the edit menu and the keyboard.
    svgView.allowsEditingTextAttributes = true
    model.editor = svgView
    model.removeText = { [weak self] element in self?.remove(element) }
    model.togglePath = { [weak self] in self?.togglePath() }
    model.restore = { [weak self] element, place in
      guard let self else { return }
      place.apply(to: element)
      setPlacement(place.placement, of: element)
    }
    svgView.translatesAutoresizingMaskIntoConstraints = false
    addSubview(svgView)
    NSLayoutConstraint.activate([
      svgView.leadingAnchor.constraint(equalTo: leadingAnchor),
      svgView.trailingAnchor.constraint(equalTo: trailingAnchor),
      svgView.topAnchor.constraint(equalTo: topAnchor),
      svgView.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    frameLayer.fillColor = nil
    frameLayer.lineWidth = 1.5
    layer.addSublayer(frameLayer)
    handleLayer.fillColor = UIColor.white.cgColor
    handleLayer.lineWidth = 1.5
    layer.addSublayer(handleLayer)
    boxLayer.fillColor = nil
    boxLayer.lineWidth = 1.5
    boxLayer.lineDashPattern = [6, 4]
    layer.addSublayer(boxLayer)
    editFrameLayer.fillColor = nil
    editFrameLayer.lineWidth = 1.5
    editFrameLayer.lineDashPattern = [6, 4]
    setColors()
    // The layers take colors that don't follow the appearance, so they're set again when it changes.
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in view.setColors() }
    // A layer that an app adds to the view is above the document, also while the view shows it in layers.
    svgView.layer.addSublayer(editFrameLayer)
    // The UI tests compare the box with the characters: the box comes from the geometry that the demonstration reads,
    // and the characters from the selection rectangles that the view gives the keyboard.
    svgView.addSubview(
      AccessibilityProbe(name: "Edit Frame") { [weak self] in self?.editFrameLayer.path?.boundingBoxOfPath })
    svgView.addSubview(
      AccessibilityProbe(name: "Edited Text") { [weak self] in
        self?.editedTextRect
      } value: { [weak self] in
        // Whether the keyboard marks characters that it composes.
        self?.svgView.markedTextRange == nil ? "" : "marked"
      })
    // The UI tests drag the handle at the end of the selection.
    svgView.addSubview(
      AccessibilityProbe(name: "Selection End") { [weak self] in
        guard let self, let end = svgView.selectedTextRange?.end else { return nil }
        return svgView.caretRect(for: end)
      })
    // The UI tests drag the handle of the selected text, and read where on its path the text is.
    svgView.addSubview(
      AccessibilityProbe(name: "Handle") { [weak self] in
        guard let self, let handlePoint else { return nil }
        let center = svgView.convert(handlePoint, from: self)
        return CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12)
      } value: { [weak self] in
        guard let path = self?.model.element?.textPath else { return "no path" }
        return "\(Int((path.startOffset * 100).rounded()))% \(path.side)"
      })
    // The UI tests find the text on the path where the picture is, and read the document as SVG.
    svgView.addSubview(
      AccessibilityProbe(name: "Picture") { [weak self] in
        self?.svgView.bounds
      } value: { [weak self] in
        (self?.svgView.document.svgData()).map { String(decoding: $0, as: UTF8.self) }
      })
    // The UI tests read the edited characters and the selection, such as `Red cat receive` and `0..<3`, which a change
    // that the keyboard makes, such as an autocorrection, can change.
    svgView.addSubview(
      AccessibilityProbe(name: "Layer Frames") { [weak self] in
        self?.editedTextRect
      } value: { [weak self] in
        guard let self else { return nil }
        return "\(layerFrames.inLayers) in layers, \(layerFrames.covering) covering"
      })
    svgView.addSubview(
      AccessibilityProbe(name: "Edited Content") { [weak self] in
        self?.editedTextRect
      } value: { [weak self] in
        guard let self, let text = svgView.editedText, let range = svgView.selectedTextRange else { return nil }
        let start = svgView.offset(from: svgView.beginningOfDocument, to: range.start)
        let end = svgView.offset(from: svgView.beginningOfDocument, to: range.end)
        return "\(text)|\(start)..<\(end)"
      })

    let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
    doubleTap.numberOfTapsRequired = 2
    let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
    tap.require(toFail: doubleTap)
    let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
    pan.maximumNumberOfTouches = 1
    self.pan = pan
    let rotation = UIRotationGestureRecognizer(target: self, action: #selector(rotate(_:)))
    for gesture in [doubleTap, tap, pan, rotation] {
      gesture.delegate = self
      svgView.addGestureRecognizer(gesture)
    }
    model.styleDidChange = { [weak self] in
      self?.updateFrame()
      self?.updateEditFrame()
      // Undo changes the text that is edited too.
      self?.showCount()
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(keyboardWillChange(_:)), name: UIResponder.keyboardWillChangeFrameNotification,
      object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(keyboardWillChange(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
  }

  /// The frames follow the text when the view changes its size, as the caret does, since the view places the picture
  /// again.
  override func layoutSubviews() {
    super.layoutSubviews()
    guard svgView.bounds.size != laidOutSize else { return }
    laidOutSize = svgView.bounds.size
    updateFrame()
    updateEditFrame()
  }

  /// A swipe anywhere goes back in the navigation, so it waits until the finger isn't moving the selected text.
  override func didMoveToWindow() {
    super.didMoveToWindow()
    guard let pan else { return }
    var responder: UIResponder? = self
    while let next = responder?.next {
      if let navigation = next as? UINavigationController {
        if #available(iOS 26.0, *) {
          navigation.interactiveContentPopGestureRecognizer?.require(toFail: pan)
        }
        navigation.interactivePopGestureRecognizer?.require(toFail: pan)
        break
      }
      responder = next
    }
  }

  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// Sets the colors of the frames and the handle for the appearance of the view.
  private func setColors() {
    traitCollection.performAsCurrent {
      for layer in [frameLayer, handleLayer, boxLayer, editFrameLayer] {
        layer.strokeColor = UIColor.systemBlue.cgColor
      }
    }
  }

  // MARK: - Gestures

  /// The view handles the touches of the text that is edited, and the gestures move and turn only the selected text.
  func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    guard svgView.editedTextElement == nil else { return false }
    switch gesture {
    case is UIPanGestureRecognizer:
      let location = touch.location(in: self)
      touchDown = touch.location(in: svgView)
      if let handlePoint, let element = model.element, hypot(location.x - handlePoint.x, location.y - handlePoint.y) < 22 {
        drag =
          element.textPath == nil
          ? .width(start: element.inlineSize ?? currentWidth, old: element.inlineSize)
          : .path(old: TextPlace(of: element, placement: placements[element]))
        return true
      }
      if let selectedFrame, selectedFrame.contains(location) {
        drag = .move
        return true
      }
      // With nothing selected, a drag across the picture draws a box to add a text in.
      guard model.element == nil else { return false }
      drag = .box
      return true
    case is UIRotationGestureRecognizer:
      return model.element != nil
    case let tap as UITapGestureRecognizer where tap.numberOfTapsRequired == 2:
      // A double tap on the handle of the width makes the lines of the text not wrap.
      if let handlePoint {
        let location = touch.location(in: self)
        onHandle = hypot(location.x - handlePoint.x, location.y - handlePoint.y) < 22
      }
      return true
    default:
      return true
    }
  }

  /// Lets two fingers turn the text while one of them moves it.
  func gestureRecognizer(
    _: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
  ) -> Bool {
    other is UIRotationGestureRecognizer || other is UIPanGestureRecognizer
  }

  /// The text at a point of the view: a `text` element, or the one of a line that a `tspan` element is.
  private func text(at point: CGPoint) async -> SVGDocument.Element? {
    // The hit is the text, or a tspan in it: a line, a run, or a line in a paragraph of a text that wraps. A text on a
    // path has its characters in a textPath.
    var element = await svgView.document.element(at: point, tolerance: 8)
    while let current = element, ["tspan", "textPath"].contains(current.localName) { element = current.parent }
    return element?.localName == "text" ? element : nil
  }

  @objc private func tap(_ gesture: UITapGestureRecognizer) {
    let point = gesture.location(in: svgView)
    Task {
      if let text = await text(at: point) {
        // A tap on the selected text edits it, and one on another text selects that.
        if text == model.element {
          await svgView.beginTextEditing(of: text)
        } else {
          select(text)
        }
        return
      }
      if model.element != nil {
        // A tap outside the selected text deselects it.
        select(nil)
        return
      }
      await addText(at: point)
    }
  }

  @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
    let point = gesture.location(in: svgView)
    if onHandle, let element = model.element {
      onHandle = false
      guard let old = element.inlineSize else { return }
      element.inlineSize = nil
      model.registerUndo(of: element, fromWidth: old)
      updateFrame()
      return
    }
    Task {
      guard let text = await text(at: point) else { return }
      select(text)
      // As in Markup, the caret is at the end of the text.
      await svgView.beginTextEditing(of: text)
    }
  }

  @objc private func pan(_ gesture: UIPanGestureRecognizer) {
    switch drag {
    case .box:
      drawBox(gesture)
      return
    case .width(let start, let old):
      changeWidth(gesture, from: start, old: old)
      return
    case .path(let old):
      moveAlongPath(gesture, from: old)
      return
    case .move:
      break
    }
    guard let element = model.element else { return }
    switch gesture.state {
    case .began:
      startPlacement = placements[element] ?? Placement()
    case .changed:
      // The finger moves in the view, which shows the document at another scale.
      let location = gesture.location(in: svgView)
      let translation = CGPoint(x: location.x - touchDown.x, y: location.y - touchDown.y)
      let scale = documentScale()
      var placement = placements[element] ?? startPlacement
      placement.offset = CGPoint(
        x: startPlacement.offset.x + translation.x / scale, y: startPlacement.offset.y + translation.y / scale)
      place(element, placement)
    default:
      break
    }
  }

  /// Draws the box that the finger drags across, and adds a text whose lines wrap in its width where it ends.
  private func drawBox(_ gesture: UIPanGestureRecognizer) {
    let location = gesture.location(in: svgView)
    let box = CGRect(
      x: min(touchDown.x, location.x), y: min(touchDown.y, location.y), width: abs(location.x - touchDown.x),
      height: abs(location.y - touchDown.y))
    switch gesture.state {
    case .changed:
      boxLayer.path = CGPath(rect: svgView.convert(box, to: self), transform: nil)
    case .ended:
      boxLayer.path = nil
      // A short drag adds no box.
      guard box.width >= 30 else { return }
      let anchor = model.anchor
      let x = anchor == "middle" ? box.midX : anchor == "end" ? box.maxX : box.minX
      Task {
        // The first line is below the top of the box by about the ascent of the font.
        let scale = documentScale()
        let baseline = CGPoint(x: x, y: box.minY + 0.8 * CGFloat(model.fontSize) * scale)
        await addText(at: baseline, width: box.width / scale)
      }
    default:
      boxLayer.path = nil
    }
  }

  /// Changes the width that the lines of the selected text wrap in, as the finger moves the handle along the text.
  private func changeWidth(_ gesture: UIPanGestureRecognizer, from start: CGFloat, old: CGFloat?) {
    guard let element = model.element else { return }
    switch gesture.state {
    case .changed:
      let location = gesture.location(in: svgView)
      let angle = (placements[element]?.angle ?? 0) * .pi / 180
      // How far the finger moved along the text, in its user space.
      let along = ((location.x - touchDown.x) * cos(angle) + (location.y - touchDown.y) * sin(angle)) / documentScale()
      // The handle is on the side that moves: the right one, or the left one for text that ends at its x. Text
      // centered on its x grows on both sides.
      let anchor = element.attribute("text-anchor") ?? "start"
      let change = anchor == "end" ? -along : anchor == "middle" ? 2 * along : along
      element.inlineSize = max(20, start + change)
      updateFrame()
    case .ended:
      if element.inlineSize != old { model.registerUndo(of: element, fromWidth: old) }
    default:
      break
    }
  }

  /// Moves the selected text along its path to the place that's closest to the finger, and to the other side of the path
  /// where the finger is away from the path there.
  private func moveAlongPath(_ gesture: UIPanGestureRecognizer, from old: TextPlace) {
    guard let element = model.element, var path = element.textPath else { return }
    switch gesture.state {
    case .changed:
      let finger = gesture.location(in: svgView).applying(selectedTransform.inverted())
      guard let position = element.textPathPosition(closestTo: finger, sideTolerance: 24 / documentScale()) else {
        return
      }
      path.startOffset = position.startOffset
      path.side = position.side
      element.textPath = path
      updateFrame()
    case .ended:
      if path != old.path { model.registerUndo(of: element, from: old) }
    default:
      break
    }
  }

  @objc private func rotate(_ gesture: UIRotationGestureRecognizer) {
    guard let element = model.element else { return }
    switch gesture.state {
    case .changed:
      var placement = placements[element] ?? Placement()
      placement.angle += gesture.rotation * 180 / .pi
      gesture.rotation = 0
      place(element, placement)
    default:
      break
    }
  }

  // MARK: - Texts

  /// The scale from the user space of the document to the view, for the moves of the fingers.
  private func documentScale() -> CGFloat {
    // The picture is 360 by 480, which `scaleAspectFit` fits in the view.
    min(svgView.bounds.width / 360, svgView.bounds.height / 480)
  }

  /// Sets the placement of a text with its `transform` attribute. The document is small, so the text is moved as the
  /// fingers move; a large document moves a stand-in instead, as the drag demonstration does.
  private func place(_ element: SVGDocument.Element, _ placement: Placement) {
    placements[element] = placement
    element.setAttribute("transform", to: placement.attribute)
    updateFrame()
  }

  /// Sets the placement of a text, or removes its transform where it has none.
  private func setPlacement(_ placement: Placement?, of element: SVGDocument.Element) {
    placements[element] = placement
    if let placement {
      element.setAttribute("transform", to: placement.attribute)
    } else {
      element.removeAttribute("transform")
    }
  }

  /// Puts the selected text on the circle around the sun, or takes it off its path, which leaves it where it started.
  private func togglePath() {
    guard let element = model.element else { return }
    let old = TextPlace(of: element, placement: placements[element])
    if element.textPath != nil {
      element.textPath = nil
    } else {
      guard let ring = svgView.document.element(id: "ring") else { return }
      // The text starts, is centered or ends where its anchor is, and leaves the place that it was moved to. A circle
      // begins at its right and goes clockwise, so its upper half is the second half of its length.
      let anchor = element.attribute("text-anchor") ?? "start"
      element.textPath = SVGTextPath(shape: ring, startOffset: anchor == "end" ? 1 : anchor == "middle" ? 0.75 : 0.5)
      setPlacement(nil, of: element)
    }
    model.registerUndo(of: element, from: old)
    if svgView.editedTextElement == nil {
      select(element)
    } else {
      updateEditFrame()
    }
  }

  private func addText(at point: CGPoint, width: CGFloat? = nil) async {
    let document = svgView.document
    guard let root = document.rootElement, let transform = await root.transformToView() else { return }
    let location = point.applying(transform.inverted())
    let text = document.createElement("text")
    text.setAttribute("x", to: "\(Int(location.x))")
    text.setAttribute("y", to: "\(Int(location.y))")
    try? root.append(text)
    model.registerAdding(text)
    model.applyStyle(to: text)
    select(text)
    text.inlineSize = width
    await svgView.beginTextEditing(of: text)
  }

  private func select(_ element: SVGDocument.Element?) {
    model.element = element
    if let element {
      model.read(element)
      model.status =
        element.textPath != nil
        ? "Drag the handle along the path, or tap the text to type."
        : "Drag or turn the text, drag the handle to wrap it, or tap it to type."
    } else {
      model.status = "Tap to add text, drag to add a box of text, or tap a text to select it."
    }
    updateFrame()
  }

  /// Draws the frame of the selected text: the box around the outlines of its glyphs with its transform, in the
  /// coordinates of the canvas.
  private func updateFrame() {
    guard let element = model.element, svgView.editedTextElement == nil else {
      frameLayer.path = nil
      handleLayer.path = nil
      handlePoint = nil
      selectedFrame = nil
      return
    }
    Task {
      guard let box = await element.boundingBox(), let transform = await element.transformToView(),
        model.element == element, svgView.editedTextElement == nil
      else { return }
      // The bounding box spans the ascent and the descent of the font, which leaves more room below the letters
      // than above them. The outlines of the glyphs give the same room on each side, and a text of spaces, which
      // has no outlines, keeps its bounding box.
      let outlines = await element.path()?.boundingBoxOfPath ?? .null
      let glyphs = outlines.isNull || outlines.isEmpty ? box : outlines
      guard model.element == element, svgView.editedTextElement == nil else { return }
      // A text without characters, which undo can leave, has no frame.
      guard !element.textContent.isEmpty else {
        frameLayer.path = nil
        handleLayer.path = nil
        handlePoint = nil
        selectedFrame = nil
        return
      }
      // A text turns about its center, which is found once, before it's moved or turned.
      if placements[element] == nil {
        placements[element] = Placement(center: CGPoint(x: box.midX, y: box.midY))
      }
      let margin: CGFloat = 6
      // The frame of a text whose lines wrap is as wide as the width that they wrap in, from where its anchor puts it.
      var area = glyphs
      let anchor = element.attribute("text-anchor") ?? "start"
      if let width = element.inlineSize, let x = Double(element.attribute("x") ?? "") {
        let left = anchor == "middle" ? x - width / 2 : anchor == "end" ? x - width : x
        area = CGRect(x: left, y: glyphs.minY, width: width, height: glyphs.height)
      }
      currentWidth = element.inlineSize ?? glyphs.width
      let frame = area.insetBy(dx: -margin, dy: -margin)
      // The handle is beside the first line, so that it stays on the screen when the text is long.
      // The one of a text on a path is on the path, where the text starts.
      let handle =
        element.textPath.flatMap { element.textPathPoint(at: $0.startOffset)?.location }
        ?? CGPoint(x: anchor == "end" ? frame.minX : frame.maxX, y: min(frame.midY, frame.minY + 24))
      let center = svgView.convert(handle.applying(transform), to: self)
      handlePoint = center
      selectedTransform = transform
      handleLayer.path = CGPath(
        ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12), transform: nil)
      let corners = [
        CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
        CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY),
      ].map { svgView.convert($0.applying(transform), to: self) }
      let path = CGMutablePath()
      path.addLines(between: corners)
      path.closeSubpath()
      frameLayer.path = path
      // A finger also hits the frame a little outside it.
      selectedFrame = path.copy(strokingWithWidth: 24, lineCap: .round, lineJoin: .round, miterLimit: 1).union(path)
    }
  }

  // MARK: - Accessibility

  /// The rectangle of the edited text in the coordinates of the view, from the selection rectangles that the view gives
  /// the keyboard, or `nil` while no text is edited.
  private var editedTextRect: CGRect? {
    guard svgView.editedTextElement != nil,
      let range = svgView.textRange(from: svgView.beginningOfDocument, to: svgView.endOfDocument)
    else { return nil }
    let end = svgView.endOfDocument
    var text = svgView.caretRect(for: end).applying(svgView.caretTransform(for: end))
    for rect in svgView.selectionRects(for: range) { text = text.union(rect.rect.applying(rect.transform)) }
    return text
  }

  // MARK: - Keyboard

  @objc private func keyboardWillChange(_ notification: Notification) {
    let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .null
    keyboardTop = notification.name == UIResponder.keyboardWillHideNotification || frame.isNull ? nil : frame.minY
    avoidKeyboard()
  }

  /// Moves the picture up as far as the keyboard would cover the edited text, with a margin, and back when it
  /// wouldn't.
  private func avoidKeyboard() {
    var shift: CGFloat = 0
    if let keyboardTop, svgView.editedTextElement != nil,
      let range = svgView.textRange(from: svgView.beginningOfDocument, to: svgView.endOfDocument)
    {
      // The bottom of the edited text in the window, without the move. The caret and the lines of a turned text are
      // rectangles in a frame that their transforms turn into the coordinates of the view.
      let end = svgView.endOfDocument
      let caret = svgView.selectedTextRange?.end ?? end
      var text = svgView.caretRect(for: end).applying(svgView.caretTransform(for: end))
      for rect in svgView.selectionRects(for: range) { text = text.union(rect.rect.applying(rect.transform)) }
      let window = svgView.convert(text, to: nil).offsetBy(dx: 0, dy: -svgView.transform.ty)
      shift = min(0, keyboardTop - 16 - window.maxY)
      // A tall text, such as a box whose lines wrap, moves only as far as its top stays in the view, unless the caret
      // would be under the keyboard.
      let top = svgView.superview.map { $0.convert($0.bounds, to: nil).minY } ?? 0
      let caretBottom =
        svgView.convert(svgView.caretRect(for: caret).applying(svgView.caretTransform(for: caret)), to: nil).maxY
        - svgView.transform.ty
      shift = min(max(shift, min(top - window.minY, 0)), min(0, keyboardTop - 16 - caretBottom))
    }
    guard svgView.transform.ty != shift else { return }
    UIView.animate(withDuration: 0.25) {
      self.svgView.transform = CGAffineTransform(translationX: 0, y: shift)
    }
  }

  // MARK: - Editing

  func svgViewDidBeginTextEditing(_: SVGUIView, element: SVGDocument.Element) {
    layerFrames = (0, 0)
    layerOrderLink?.invalidate()
    let link = CADisplayLink(target: self, selector: #selector(countLayerFrame))
    link.add(to: .main, forMode: .common)
    layerOrderLink = link
    model.element = element
    model.read(element)
    frameLayer.path = nil
    handleLayer.path = nil
    handlePoint = nil
    selectedFrame = nil
    model.status = "Type. Tap outside the text to finish."
    avoidKeyboard()
    updateEditFrame()
  }

  func svgView(
    _ view: SVGUIView, didChangeTextOf element: SVGDocument.Element, fromStyledText oldText: SVGStyledText,
    selection: Range<Int>
  ) {
    model.registerUndo(of: element, from: oldText, selection: selection)
    followEditedText()
  }

  func svgView(_: SVGUIView, didChangeMarkedTextOf _: SVGDocument.Element) {
    followEditedText()
  }

  /// Counts a frame of the editing in `layerFrames`. The layer of the document's layers is the one that neither the
  /// view's subviews, the editing's underline of marked characters nor the demonstration adds.
  @objc private func countLayerFrame() {
    guard svgView.layer.contents == nil, let sublayers = svgView.layer.sublayers,
      let document = sublayers.firstIndex(where: {
        $0.delegate == nil && $0 !== editFrameLayer && !($0 is CAShapeLayer)
      })
    else { return }
    layerFrames.inLayers += 1
    // The layers below the document's layers are covered by them.
    if document > 0 { layerFrames.covering += 1 }
  }

  /// Updates what the demonstration shows with the edited text, after it or its marked characters changed.
  private func followEditedText() {
    showCount()
    updateEditFrame()
  }

  /// Draws the box of the edited text whose lines wrap in a width: as wide as the width, from where its anchor puts
  /// it, and as tall as its lines, with its transform. A text whose lines don't wrap has no box.
  private func updateEditFrame() {
    editFrameRequest += 1
    let request = editFrameRequest
    guard let element = svgView.editedTextElement, element.inlineSize != nil else {
      editFrameLayer.path = nil
      return
    }
    Task {
      guard let box = await element.boundingBox(), let transform = await element.transformToView(),
        request == editFrameRequest, svgView.editedTextElement == element, let width = element.inlineSize,
        let x = Double(element.attribute("x") ?? ""), let y = Double(element.attribute("y") ?? "")
      else { return }
      // The lines are as tall as the outlines of their glyphs, which leave the same room above and below them as the
      // frame of the selected text does. A text of spaces has its bounding box, and an empty text is as tall as a
      // line of capitals of its font.
      let outlines = await element.path()?.boundingBoxOfPath ?? .null
      guard request == editFrameRequest, svgView.editedTextElement == element else { return }
      let glyphs = outlines.isNull || outlines.isEmpty ? box : outlines
      let fontSize = CGFloat(Double(element.attribute("font-size") ?? "") ?? 16)
      let lines =
        glyphs.height > 0 ? (glyphs.minY, glyphs.maxY) : (CGFloat(y) - 0.72 * fontSize, CGFloat(y))
      let anchor = element.attribute("text-anchor") ?? "start"
      let left = anchor == "middle" ? x - width / 2 : anchor == "end" ? x - width : x
      let frame = CGRect(x: left, y: lines.0, width: width, height: lines.1 - lines.0).insetBy(dx: -6, dy: -6)
      let corners = [
        CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
        CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY),
      ].map { $0.applying(transform) }
      let path = CGMutablePath()
      path.addLines(between: corners)
      path.closeSubpath()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      editFrameLayer.path = path
      CATransaction.commit()
    }
  }

  /// Shows how many characters and lines the edited text has, after it changed.
  private func showCount() {
    guard let text = svgView.editedText, let element = svgView.editedTextElement else { return }
    // The paragraphs of a text that wraps have the lines that they wrap into.
    let lines =
      element.inlineSize == nil
      ? text.split(separator: "\n", omittingEmptySubsequences: false).count
      : element.children.reduce(0) { $0 + $1.children.count }
    model.status =
      "\(text.count) \(text.count == 1 ? "character" : "characters"), \(lines) \(lines == 1 ? "line" : "lines")"
    // A new line can go under the keyboard.
    avoidKeyboard()
  }

  /// Removes a text, after its editing ends, and deselects it.
  private func remove(_ element: SVGDocument.Element) {
    if svgView.editedTextElement == element {
      svgView.endTextEditing()
    }
    element.remove()
    placements[element] = nil
    model.forget(element)
    select(nil)
    avoidKeyboard()
  }

  func svgViewDidEndTextEditing(_: SVGUIView, element: SVGDocument.Element) {
    layerOrderLink?.invalidate()
    layerOrderLink = nil
    // The text isn't edited anymore, so it has no box.
    updateEditFrame()
    // A text left empty is removed, and one with text stays selected.
    if element.textContent.isEmpty {
      element.remove()
      placements[element] = nil
      model.forget(element)
      select(nil)
    } else {
      select(element)
    }
    avoidKeyboard()
  }
}

/// An element for the UI tests of a rectangle in the coordinates of its superview, which it finds each time that
/// accessibility reads it, and which isn't drawn.
private final class AccessibilityProbe: UIView {
  private let rect: () -> CGRect?
  private let currentValue: () -> String?

  init(name: String, rect: @escaping () -> CGRect?, value: @escaping () -> String? = { nil }) {
    self.rect = rect
    currentValue = value
    super.init(frame: .zero)
    // It covers its superview, so that accessibility finds it, and lets the touches through.
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    isUserInteractionEnabled = false
    isAccessibilityElement = true
    accessibilityIdentifier = name
    accessibilityLabel = name
  }

  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func didMoveToSuperview() {
    super.didMoveToSuperview()
    frame = superview?.bounds ?? .zero
  }

  override var accessibilityFrame: CGRect {
    get {
      guard let superview, let rect = rect() else { return .zero }
      return UIAccessibility.convertToScreenCoordinates(rect, in: superview)
    }
    set {}
  }

  override var accessibilityValue: String? {
    get { currentValue() }
    set {}
  }
}
