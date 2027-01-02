import SVGUIView
import SVGView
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
///
/// The demonstration has no view of UIKit or AppKit, so it's the same on a Mac, where a person clicks and turns a text on
/// the trackpad, and ⌘Z undoes the changes. The gestures are the ones of SwiftUI, which are off while a text is
/// edited, so that the taps and the drags in the text move the caret and select characters.
struct TextDemoView: View {
  @State private var model = TextDemoModel()

  var body: some View {
    ZStack {
      KeyboardReader(model: model)
      content
        // The picture keeps its size when the keyboard shows, and the demonstration moves it up instead where it has
        // to.
        .ignoresSafeArea(.keyboard)
    }
    .navigationTitle("Type Text")
    .inlineNavigationTitle()
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Menu("Share", systemImage: "square.and.arrow.up") {
          shareLink("SVG File", options: [])
          shareLink("SVG File with Paths", options: .textShapesAsPaths)
        }
      }
    }
  }

  private var content: some View {
    VStack(spacing: 12) {
      controls
        // The picture is under the controls where it moves up for the keyboard.
        .zIndex(1)

      TextPictureView(model: model)
        .frame(maxWidth: model.isNarrow ? 220 : .infinity)
        .modifier(Pane(title: "SVGView", size: 1, isVisible: true))
        .padding(.horizontal)

      TextStatus(model: model)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(.vertical)
  }

  private var controls: some View {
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
        .labelsHidden()
        Toggle("Outline", isOn: control(\.outlined) { model.applyOutline() })
          .toggleStyle(.button)
      }
      .padding(.horizontal)

      // While a text is edited, these change the selection, and otherwise the selected text.
      HStack {
        Button("Bold", systemImage: "bold") { model.toggle(.bold) }
        Button("Italic", systemImage: "italic") { model.toggle(.italic) }
        Button("Underline", systemImage: "underline") { model.toggle(.underline) }
        Spacer()
        // The picture changes its size while a text is edited, as the views of an app do when the keyboard or the
        // device turns, and the caret and the selection follow the text.
        Button("Width", systemImage: "arrow.left.and.right") {
          withAnimation { model.isNarrow.toggle() }
        }
        Button("Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { model.togglePath() }
          .disabled(model.element == nil)
        Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }
          .disabled(!model.canUndo)
          .keyboardShortcut("z")
      }
      .labelStyle(.iconOnly)
      .buttonStyle(.bordered)
      .padding(.horizontal)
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
    let directory = URL.temporaryDirectory.appending(path: "Picture-\(options.rawValue)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appending(path: "Picture.svg")
    try await model.document.writeSVG(to: url, options: options)
    return url
  }
}

/// The picture, where gestures add, select, move, turn and edit texts, with the frames of the texts over it.
private struct TextPictureView: View {
  let model: TextDemoModel
  /// Whether a finger drags on the picture, and whether two turn a text, which also end when the system cancels them.
  @GestureState private var isDragging = false
  @GestureState private var isTurning = false
  /// The latest taps, which tell a double tap from two taps at different places.
  @State private var latestTaps = [(location: CGPoint, time: ContinuousClock.Instant)]()

  private var isEditing: Bool { model.editing.element != nil }

  var body: some View {
    SVGView(document: model.document)
      .svgTextEditing(model.editing)
      .onSVGTextChange { model.textDidChange($0) }
      .onSVGTextEditingEnd { model.editingDidEnd($0) }
      .overlay {
        TextFrames(model: model)
          .allowsHitTesting(false)
      }
      .overlay {
        // A finger drags the selected text, or draws a box across the picture with nothing selected. Other drags are
        // left to the views around, such as the swipe that goes back in the navigation.
        Color.clear
          .contentShape(GrabArea(frame: model.selectionFrame, isWhole: model.element == nil))
          .gesture(drags)
          .allowsHitTesting(!isEditing)
      }
      .gesture(taps, isEnabled: !isEditing)
      .simultaneousGesture(tapPlaces, isEnabled: !isEditing)
      .simultaneousGesture(turns, isEnabled: !isEditing && model.element != nil)
      .overlay {
        TextProbes(model: model)
          .allowsHitTesting(false)
      }
      .offset(y: model.shift)
      .clipped()
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: { frame in
        model.viewFrame = frame
        model.avoidKeyboard()
      }
      .onChange(of: isDragging) {
        // A drag that the system cancels ends without `onEnded`.
        if !isDragging { model.endDrag(isCanceled: true) }
      }
      .onChange(of: isTurning) {
        if !isTurning { model.endTurn() }
      }
      .onChange(of: model.editing.element) { _, element in
        if let element { model.editingDidBegin(element) }
      }
      .background { EditedTextReader(model: model) }
  }

  private var drags: some Gesture {
    DragGesture()
      .updating($isDragging) { _, isDragging, _ in isDragging = true }
      .onChanged { model.drag(from: $0.startLocation, to: $0.location) }
      .onEnded { _ in model.endDrag() }
  }

  private var turns: some Gesture {
    RotateGesture()
      .updating($isTurning) { _, isTurning, _ in isTurning = true }
      .onChanged { model.turn(by: $0.rotation.degrees) }
      .onEnded { _ in model.endTurn() }
  }

  private var taps: some Gesture {
    SpatialTapGesture(count: 2).onEnded { tap in
      // SwiftUI also takes two quick taps at different places as a double tap.
      let first = latestTaps.first { $0.time.duration(to: .now) < .seconds(1) && distance($0.location, tap.location) > 40 }
      Task {
        if let first {
          await model.tap(at: first.location)
          await model.tap(at: tap.location)
        } else {
          await model.doubleTap(at: tap.location)
        }
      }
    }
    .exclusively(
      before: SpatialTapGesture().onEnded { tap in
        Task { await model.tap(at: tap.location) }
      })
  }

  /// Remembers where the fingers tapped, before the gestures know whether a tap is a part of a double tap.
  private var tapPlaces: some Gesture {
    SpatialTapGesture().onEnded { latestTaps = latestTaps.suffix(1) + [($0.location, .now)] }
  }

  private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(a.x - b.x, a.y - b.y)
  }
}

/// A closed line through points of the document, where the picture of the view is.
nonisolated private struct PicturePolygon: Shape {
  let corners: [CGPoint]

  func path(in rect: CGRect) -> Path {
    Path { path in
      path.addLines(corners.map { $0.applying(TextDemoModel.pictureTransform(in: rect.size)) })
      path.closeSubpath()
    }
  }
}

/// A circle at a point of the document, where the picture of the view is.
nonisolated private struct PictureDot: Shape {
  let center: CGPoint
  let radius: CGFloat

  func path(in rect: CGRect) -> Path {
    let center = center.applying(TextDemoModel.pictureTransform(in: rect.size))
    return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
  }
}

/// Where a finger drags on the picture: anywhere, or on the frame of the selected text, a little outside it and around
/// its handle.
nonisolated private struct GrabArea: Shape {
  let frame: TextDemoModel.SelectionFrame?
  let isWhole: Bool

  func path(in rect: CGRect) -> Path {
    if isWhole { return Path(rect) }
    guard let frame else { return Path() }
    let outline = PicturePolygon(corners: frame.corners).path(in: rect)
    let edge = outline.strokedPath(StrokeStyle(lineWidth: 24, lineCap: .round, lineJoin: .round))
    return outline.union(edge).union(PictureDot(center: frame.handle, radius: 22).path(in: rect))
  }
}

/// The frame and the handle of the selected text, the box of the edited one and the box that a finger draws.
private struct TextFrames: View {
  let model: TextDemoModel

  var body: some View {
    let dashes = StrokeStyle(lineWidth: 1.5, dash: [6, 4])
    ZStack {
      if model.editing.element == nil, let frame = model.selectionFrame {
        PicturePolygon(corners: frame.corners).stroke(.blue, lineWidth: 1.5)
        PictureDot(center: frame.handle, radius: 6)
          .fill(.white)
          .stroke(.blue, lineWidth: 1.5)
      }
      if model.editing.element != nil, let corners = model.editFrame {
        PicturePolygon(corners: corners).stroke(.blue, style: dashes)
      }
      if let box = model.drawnBox {
        Path(box).stroke(.blue, style: dashes)
      }
    }
  }
}

/// How many characters and lines the edited text has, or what a person can do. It reads the text in a view of its own,
/// so that typing updates only this.
private struct TextStatus: View {
  let model: TextDemoModel

  var body: some View {
    if model.showsCount, let text = model.editing.text, let element = model.editing.element {
      // The paragraphs of a text that wraps have the lines that they wrap into.
      let lines =
        element.inlineSize == nil
        ? text.split(separator: "\n", omittingEmptySubsequences: false).count
        : element.children.reduce(0) { $0 + $1.children.count }
      Text(
        "\(text.count) \(text.count == 1 ? "character" : "characters"), \(lines) \(lines == 1 ? "line" : "lines")")
    } else {
      Text(model.hint)
    }
  }
}

/// Follows the edited text with its box and the place of the picture, also while the keyboard composes characters,
/// which the action of `onSVGTextChange(_:)` hears of only when they're committed.
private struct EditedTextReader: View {
  let model: TextDemoModel

  var body: some View {
    Color.clear
      .onChange(of: model.editing.styledText) { old, new in
        if old != nil, new != nil { model.editedTextDidChange() }
      }
  }
}

/// Finds the top of the keyboard, which the safe area ends at. The view over it ignores the safe area, and this doesn't.
private struct KeyboardReader: View {
  let model: TextDemoModel
  /// The bottom of the safe area without the keyboard.
  @State private var bottom: CGFloat = 0

  var body: some View {
    Color.clear
      .background {
        Color.clear
          .onGeometryChange(for: CGFloat.self) {
            $0.frame(in: .global).maxY
          } action: {
            bottom = $0
          }
          .ignoresSafeArea(.keyboard)
      }
      .onGeometryChange(for: CGFloat.self) {
        $0.frame(in: .global).maxY
      } action: { top in
        model.keyboardTop = top < bottom - 1 ? top : nil
        model.avoidKeyboard()
      }
  }
}

/// The elements that the UI tests read: where the texts are, and their values.
private struct TextProbes: View {
  let model: TextDemoModel

  var body: some View {
    GeometryReader { proxy in
      let picture = TextDemoModel.pictureTransform(in: proxy.size)
      PictureProbe(document: model.document)
      if let element = model.element {
        // Where on its path the text is. While a text is edited, it has no handle.
        let handle = (model.selectionFrame?.handle ?? .zero).applying(picture)
        AccessibilityProbe(
          name: "Handle", rect: CGRect(x: handle.x - 6, y: handle.y - 6, width: 12, height: 12),
          value: element.textPath.map { "\(Int(($0.startOffset * 100).rounded()))% \($0.side)" } ?? "no path")
      }
      let editing = model.editing
      if let text = editing.textFrame, let selection = editing.selection {
        // The tests compare the box, which comes from the geometry of the element, with the characters.
        if let corners = model.editFrame {
          AccessibilityProbe(
            name: "Edit Frame",
            rect: PicturePolygon(corners: corners).path(in: CGRect(origin: .zero, size: proxy.size)).boundingRect)
        }
        AccessibilityProbe(name: "Edited Text", rect: text, value: editing.markedRange == nil ? "" : "marked")
        // The edited characters and the selection, such as `Red cat receive|0..<3`, which a change that the keyboard
        // makes, such as an autocorrection, can change.
        AccessibilityProbe(
          name: "Edited Content", rect: text,
          value: "\(editing.text ?? "")|\(selection.lowerBound)..<\(selection.upperBound)")
        // The handle at the end of the selection.
        AccessibilityProbe(name: "Selection End", rect: editing.caretFrame ?? .zero)
      }
    }
  }
}

/// The picture, whose value is the document as SVG. It reads the document in a view of its own.
private struct PictureProbe: View {
  let document: SVGDocument

  var body: some View {
    Color.clear
      .accessibilityElement()
      .accessibilityIdentifier("Picture")
      .accessibilityLabel("Picture")
      .accessibilityValue(String(decoding: document.svgData(), as: UTF8.self))
  }
}

/// An element for the UI tests at a rectangle, which isn't drawn.
private struct AccessibilityProbe: View {
  let name: String
  let rect: CGRect
  var value = ""

  var body: some View {
    Color.clear
      .frame(width: max(rect.width, 1), height: max(rect.height, 1))
      .accessibilityElement()
      .accessibilityIdentifier(name)
      .accessibilityLabel(name)
      .accessibilityValue(value)
      .position(x: rect.midX, y: rect.midY)
  }
}
