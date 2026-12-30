# Editing documents in SwiftUI

Build a view that selects, moves and types into the elements of a document, undoes the changes, and saves the document.

## Overview

``SVGView/SVGView`` shows a document that your app keeps, and SwiftUI does the
rest: the gestures, the frame around the selected element and the controls.
This article builds a small editor from them, one part at a time. The document
and the editing of text are types of the `SVGUIView` module, so import it too.
Its documentation describes them, and the article "Changing a Document" there
has more of what an app does with a document.

### Keeping the document

An `SVGDocument` is the SVG document with the changes that your app makes to
it. Keep it in the state of a view or in a model, so that it lives as long as
the editing does. The model of the editor also keeps what is selected, the
editing of text, and the changes to undo:

```swift
import SVGUIView
import SVGView
import SwiftUI

@MainActor
@Observable
final class EditorModel {
  let document: SVGDocument
  let editing = SVGTextEditing()
  var selected: SVGDocument.Element?

  @ObservationIgnored let undoManager = UndoManager()
  @ObservationIgnored var move: Move?

  init(document: SVGDocument) {
    self.document = document
  }
}
```

`SVGDocument(data:)` parses the data where it's called, and `load(_:)` and
`load(contentsOf:)` parse it off the main actor, which suits larger documents:

```swift
struct EditorScreen: View {
  let url: URL
  @State private var model: EditorModel?

  var body: some View {
    ZStack {
      if let model {
        EditorView(model: model)
      }
    }
    .task {
      guard model == nil, let document = try? await SVGDocument.load(contentsOf: url) else { return }
      model = EditorModel(document: document)
    }
  }
}
```

The view of the editor shows the document with
``SVGView/SVGView/init(document:contentMode:)``. The next sections add the
types and the methods that it uses:

```swift
struct EditorView: View {
  let model: EditorModel

  private var isEditingText: Bool { model.editing.element != nil }

  var body: some View {
    VStack {
      SVGView(document: model.document)
        .svgTextEditing(model.editing)
        .onSVGTextChange { model.textDidChange($0) }
        .onSVGTextEditingEnd { model.textEditingDidEnd($0) }
        .overlay {
          if !isEditingText {
            SelectionFrame(model: model)
          }
        }
        .gesture(taps, isEnabled: !isEditingText)
      EditorControls(model: model)
    }
  }

  private var taps: some Gesture {
    SpatialTapGesture().onEnded { tap in
      Task { await model.tap(at: tap.location) }
    }
  }
}
```

One view shows a document at a time. When a document is in more than one view,
such as in a sheet over the editor, the view that appeared last shows it, and
the one under it keeps its last image and goes on when the sheet is dismissed.
What depends on the view, such as the element at a point, is `nil` or empty
while no view shows the document.

### Reading the document

The document is `Observable`, so a view that reads it is updated when it
changes:

```swift
struct FillLabel: View {
  let model: EditorModel

  var body: some View {
    Text(model.selected?.attribute("fill") ?? "No fill")
  }
}
```

The document is observed as a whole: a view that reads one attribute is updated
with every change of the document, at every frame while a finger drags a shape.
So read the document in small views such as this one, and not in the view of
the whole editor. ``SVGView/SVGView`` itself shows the changes without an update
of the view that it's in.

### Selecting an element

A tap selects the frontmost element at its location. The tolerance lets a
finger pick a thin line. The element of a text can be a `tspan` in it, such as
a word that's bold, so the editor looks for the `text` element around it:

```swift
extension EditorModel {
  func tap(at point: CGPoint) async {
    let hit = await document.element(at: point, tolerance: 8)
    let text = hit.flatMap { hit in
      sequence(first: hit, next: \.parent).first { $0.localName == "text" }
    }
    if let text, text == selected {
      await editing.begin(text)
    } else {
      selected = text ?? hit
    }
  }
}
```

The frame around the selected element is a view over the document. An element
has its bounding box in its own user space, and the transform from there to the
view, which places the frame also for an element that is turned or in a group
with a transform:

```swift
struct SelectionFrame: View {
  let model: EditorModel
  @State private var frame: Frame?
  @State private var size = CGSize.zero
  @GestureState private var isDragging = false

  private struct Frame {
    let path: Path
    let transformToView: CGAffineTransform
  }

  /// What the frame depends on.
  private struct Source: Equatable {
    let size: CGSize
    let element: SVGDocument.Element?
    let transform: String?
    let text: String?
  }

  private var source: Source {
    let element = model.selected
    return Source(
      size: size, element: element, transform: element?.attribute("transform"), text: element?.textContent)
  }

  var body: some View {
    ZStack {
      Color.clear
      if let frame {
        frame.path
          .stroke(.blue, lineWidth: 2)
          .contentShape(frame.path.union(frame.path.strokedPath(StrokeStyle(lineWidth: 24))))
          .gesture(drag(with: frame.transformToView))
      }
    }
    .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
    .task(id: source) { await findFrame() }
    .onChange(of: isDragging) {
      if !isDragging { model.endMove() }
    }
  }

  private func findFrame() async {
    let element = model.selected
    let box = await element?.boundingBox()
    let transform = await element?.transformToView()
    guard !Task.isCancelled else { return }
    if let box, let transform {
      frame = Frame(path: Path(box).applying(transform), transformToView: transform)
    } else {
      frame = nil
    }
  }

  private func drag(with transformToView: CGAffineTransform) -> some Gesture {
    DragGesture()
      .updating($isDragging) { _, isDragging, _ in isDragging = true }
      .onChanged { model.move(by: $0.translation, transformToView: transformToView) }
  }
}
```

The geometry is found in the background, for the document and the size of the
view at that time. `task(id:)` finds it again when one of the values of
`Source` changes, and cancels the task before it, whose result no longer
counts. Add what else your editor changes to `Source`, such as the attributes
of the shapes.

### Moving an element

The movement of a finger is in the coordinates of the view, and the `transform`
attribute of an element is in the ones of its parent. The inverse of the
transform to the view takes the movement to the user space of the element, and
a `translate()` after the transforms that the element had moves it there:

```swift
extension EditorModel {
  /// A move of an element, with what it had when the move began.
  struct Move {
    let element: SVGDocument.Element
    let transform: String?
    let viewToElement: CGAffineTransform
  }

  func move(by translation: CGSize, transformToView: CGAffineTransform) {
    if move == nil, let selected {
      move = Move(
        element: selected, transform: selected.attribute("transform"),
        viewToElement: transformToView.inverted())
    }
    guard let move else { return }
    let offset = translation.applying(move.viewToElement)
    move.element.setAttribute(
      "transform", to: "\(move.transform ?? "") translate(\(offset.width) \(offset.height))")
  }

  func endMove() {
    guard let move else { return }
    self.move = nil
    undoManager.registerUndo(withTarget: self) {
      $0.setAttribute("transform", to: move.transform, of: move.element)
    }
  }
}
```

Each step of the drag starts from the transform that the element had when the
drag began, so that the steps don't add up their rounding.

Some notes on the gestures:

- The drag is a gesture of the frame, so that a drag anywhere else is left to
  the views around the editor, such as a swipe back in a navigation stack. If a
  view has a drag and a tap itself, put the drag first, as in
  `drag.exclusively(before: tap)`. With the tap first, a fast drag can become a
  swipe back.
- The system can cancel a drag, and then `onEnded` isn't called. A
  `@GestureState` value is reset in both cases, so the editor ends the move when
  it changes.
- The view shows a change of the document a frame or more after the app makes
  it, so the element trails behind a fast finger. An app can move an image of
  the element instead, which `takeSnapshot(scale:)` of the element renders, and
  show the element again after `waitUntilDisplayed()` of the document. The
  article "Changing a Document" of the `SVGUIView` module shows how.

### Editing text

Typing works on iOS only. The other parts of the editor work on a Mac too.

An `SVGTextEditing` that ``SwiftUICore/View/svgTextEditing(_:)`` gives to the
view lets a person type into a `text` element. `begin(_:selecting:)` shows the
keyboard, and the person types and selects text as in a text field, until a tap
outside the text or `end()`. In the editor, a tap on the selected text begins
it, and a button adds a new text:

```swift
extension EditorModel {
  func addText() async {
    guard let root = document.rootElement else { return }
    let text = document.createElement("text")
    text.setAttribute("x", to: "20")
    text.setAttribute("y", to: "40")
    text.setAttribute("font-size", to: "24")
    insert(text, into: root, before: nil)
    selected = text
    await editing.begin(text)
  }

  func textEditingDidEnd(_ element: SVGDocument.Element) {
    if element.textContent.isEmpty { remove(element) }
  }
}
```

The gestures of the app are off while a text is edited, with
`gesture(_:isEnabled:)`, so that the taps in the text move the caret and select
words. ``SwiftUICore/View/onSVGTextEditingEnd(_:)`` hears of the end also when
the view disappears, where `onChange(of:)` with `editing.element` doesn't. A
text without characters can't be seen or tapped, so the editor removes it then.

The state has the text, the selection, the characters that the keyboard
composes, and the frame of the caret, each as an `Observable` value, and changes
the attributes of the selected characters:

```swift
struct EditorControls: View {
  let model: EditorModel

  var body: some View {
    HStack {
      Button("Red") {
        guard let selected = model.selected else { return }
        model.setAttribute("fill", to: "red", of: selected)
      }
      .disabled(model.selected == nil)
      Button("Bold") { model.editing.toggleBold() }
        .disabled(model.editing.element == nil)
      Button("Add Text") { Task { await model.addText() } }
      Button("Undo") { model.undoManager.undo() }
      Button("Redo") { model.undoManager.redo() }
      ShareLink(item: SVGFile(document: model.document), preview: SharePreview("Picture.svg"))
    }
  }
}
```

The editing goes on without the keyboard when another view takes the keyboard,
such as a `TextField`, and a tap on the text shows the keyboard again. Call
`end()` to end it then.

### Undoing changes

The document doesn't keep the changes that were made to it, so that one undo
manager of the app has them all, of the shapes and of the text, in the order
that a person made them. Each method of the model that changes the document
registers the change back, which is a call of a method that registers too, so
that redo works. Removing a text ends its editing, a moment after the change. The
model ends it before, so that the characters that the keyboard composes are
registered before the removal:

```swift
extension EditorModel {
  func setAttribute(_ name: String, to value: String?, of element: SVGDocument.Element) {
    let oldValue = element.attribute(name)
    undoManager.registerUndo(withTarget: self) {
      $0.setAttribute(name, to: oldValue, of: element)
    }
    if let value {
      element.setAttribute(name, to: value)
    } else {
      element.removeAttribute(name)
    }
  }

  func insert(
    _ element: SVGDocument.Element, into parent: SVGDocument.Element, before next: SVGDocument.Element?
  ) {
    guard (try? parent.insert(element, before: next)) != nil else { return }
    undoManager.registerUndo(withTarget: self) { $0.remove(element) }
  }

  func remove(_ element: SVGDocument.Element) {
    if editing.element == element { editing.end() }
    // The end of the editing removes a text that is empty.
    guard let parent = element.parent else { return }
    let next = parent.children.drop { $0 != element }.dropFirst().first
    element.remove()
    undoManager.registerUndo(withTarget: self) { $0.insert(element, into: parent, before: next) }
  }
}
```

An element that was removed stays the same element, so the changes that were
registered before its removal still apply when it's inserted again.

``SwiftUICore/View/onSVGTextChange(_:)`` hears of each change of the edited
text, with the text and the selection before it. While the keyboard composes
characters, such as Japanese before it's converted, it isn't called, and it
hears of them once, when they're committed. Read `editing.text` to follow the
text while it's composed. The action isn't called for the changes that your app
makes, such as `setStyledText(_:selecting:)`, which undoes the change:

```swift
extension EditorModel {
  func textDidChange(_ change: SVGTextChange) {
    registerText(change.oldText, selection: change.oldSelection, of: change.element)
  }

  private func registerText(
    _ text: SVGStyledText, selection: Range<Int>?, of element: SVGDocument.Element
  ) {
    undoManager.registerUndo(withTarget: self) {
      $0.setText(text, selection: selection, of: element)
    }
  }

  private func setText(
    _ text: SVGStyledText, selection: Range<Int>?, of element: SVGDocument.Element
  ) {
    if let oldText = element.styledText {
      registerText(oldText, selection: editing.element == element ? editing.selection : nil, of: element)
    }
    element.setStyledText(text, selecting: selection)
  }
}
```

### Saving and sharing

`writeSVG(to:)` writes the document with its changes to a file off the main
actor, and `svgData()` returns it as data. A `Transferable` type writes the file
when the share sheet asks for it, and not with every change:

```swift
import UniformTypeIdentifiers

struct SVGFile: Transferable {
  let document: SVGDocument

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .svg) { file in
      let url = URL.temporaryDirectory.appending(path: "Picture.svg")
      try await file.document.writeSVG(to: url)
      return SentTransferredFile(url)
    }
  }
}
```

`takeSnapshot(size:at:scale:)` of the document renders an image of it, as the
view shows it or in another size, such as for a thumbnail:

```swift
extension EditorModel {
  func thumbnail() async throws -> Image {
    let image = try await document.takeSnapshot(size: CGSize(width: 120, height: 120), scale: 2)
    return Image(decorative: image, scale: 2)
  }
}
```
