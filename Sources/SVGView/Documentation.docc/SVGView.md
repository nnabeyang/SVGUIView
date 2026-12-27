# ``SVGView``

Display an SVG image in SwiftUI.

## Overview

``SVGView/SVGView`` wraps `SVGUIView` so that you can place an SVG image in a
SwiftUI view hierarchy. The view reads its file and parses its data off the main
actor, so that a larger document doesn't block the main actor, and shows the
image when it's parsed. It reads the file again only when the URL changes. The
document shows the image files that it refers to relative to the URL, such as
the images beside it, as the configuration's `externalResources` allows.

```swift
struct ContentView: View {
  let url = Bundle.main.url(forResource: "example", withExtension: "svg")!

  var body: some View {
    SVGView(contentsOf: url, contentMode: .fit)
  }
}
```

Rendering settings come from the environment. Set
``SwiftUICore/EnvironmentValues/svgViewConfiguration`` to change them for every
``SVGView/SVGView`` in a subtree.

```swift
ContentView()
  .environment(
    \.svgViewConfiguration,
    SVGUIViewConfiguration(taskPriority: .high, timeoutDuration: .seconds(2))
  )
```

The views play the animations of their documents by default. The configuration
shows the documents as still images instead:

```swift
ContentView()
  .environment(\.svgViewConfiguration, SVGUIViewConfiguration(animation: .none))
```

### Changing the document

To read and change a document, create an `SVGDocument`, a type of the
`SVGUIView` module, and keep it in the state of a view or in a model.
``SVGView/SVGView/init(document:contentMode:)`` displays it, shows its changes
at the next rendering, and doesn't parse it again when the view is shown again.

```swift
import SVGUIView
import SVGView
import SwiftUI

struct ShapesView: View {
  @State private var document: SVGDocument
  @State private var selected: SVGDocument.Element?

  init(data: Data) {
    _document = State(initialValue: SVGDocument(data: data))
  }

  var body: some View {
    SVGView(document: document)
      .onTapGesture { location in
        Task { selected = await document.element(at: location, tolerance: 8) }
      }
    Text(selected?.attribute("fill") ?? "No selection")
    Button("Red") { selected?.setAttribute("fill", to: "red") }
  }
}
```

The document is `Observable`: the text of the example changes when the
attribute does. A view that reads the document is updated with every change of
it, so read it in a small view if the document changes at every frame, such as
while a finger drags a shape.

One view shows a document at a time. When a document is in more than one view,
such as in a sheet over another view, the view that appeared last shows it, and
the one under it keeps its last image and goes on when the sheet is dismissed.

`document.takeSnapshot()` renders an image of what the view shows, and
`document.waitUntilDisplayed()` waits until the view shows the changes made so
far.

### Editing text

To let a person type into a `<text>` element of the document, keep an
`SVGTextEditing`, a type of the `SVGUIView` module, and give it to the view with
``SwiftUICore/View/svgTextEditing(_:)``. `begin(_:selecting:)` shows the
keyboard, and the person types and selects text as in a text field, until a tap
outside the text or `end()`.

```swift
struct TitleView: View {
  @State private var editing = SVGTextEditing()
  @State private var changes: [SVGTextChange] = []
  let document: SVGDocument

  var body: some View {
    SVGView(document: document)
      .svgTextEditing(editing)
      .onSVGTextChange { changes.append($0) }
      .onSVGTextEditingEnd { element in
        if element.textContent.isEmpty { element.remove() }
      }
    Button("Edit the title") {
      guard let title = document.element(id: "title") else { return }
      Task { await editing.begin(title) }
    }
    Button("Bold") { editing.toggleBold() }
      .disabled(editing.element == nil)
    Button("Undo") {
      guard let change = changes.popLast() else { return }
      change.element.setStyledText(change.oldText, selecting: change.oldSelection)
    }
  }
}
```

The text, the selection, the characters that the keyboard composes and the
frame of the caret are `Observable` values of the state, so an app can show the
controls for the selection, or move the view above the keyboard.

To begin the editing with a tap on a text, turn the gesture off while a text is
edited, with `gesture(_:isEnabled:)`, so that the taps in the text move the caret
and select words instead of beginning the editing again:

```swift
SVGView(document: document)
  .svgTextEditing(editing)
  .gesture(
    SpatialTapGesture().onEnded { tap in
      Task {
        guard let text = await document.element(at: tap.location), text.localName == "text" else { return }
        await editing.begin(text)
      }
    }, isEnabled: editing.element == nil)
```

The editing goes on without the keyboard when another view takes the keyboard,
such as a `TextField`, and a tap on the text shows the keyboard again. Call
`end()` to end it then.

### Opening links

Tapping a link of a document, an `<a>` element, does nothing by default. Add an
action with ``SwiftUICore/View/onSVGLinkTap(_:)``, and open the link in it if
your app should. The link is a type of the `SVGUIView` module, so import it too.

```swift
import SVGUIView
import SVGView
import SwiftUI

struct DiagramView: View {
  @Environment(\.openURL) private var openURL
  let url: URL

  var body: some View {
    SVGView(contentsOf: url)
      .onSVGLinkTap { link in
        guard let url = link.url, url.scheme == "https" else { return }
        openURL(url)
      }
  }
}
```

Taps on links to the SMIL animations of a document, and on what begins them with
`begin="click"`, play the animations without an action.

## Topics

### Displaying SVG

- ``SVGView/SVGView``

### Configuring Rendering

- ``SwiftUICore/EnvironmentValues/svgViewConfiguration``

### Editing Text

- ``SwiftUICore/View/svgTextEditing(_:)``
- ``SwiftUICore/View/onSVGTextChange(_:)``
- ``SwiftUICore/View/onSVGTextEditingEnd(_:)``

### Opening Links

- ``SwiftUICore/View/onSVGLinkTap(_:)``
