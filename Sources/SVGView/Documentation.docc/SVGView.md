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

The view works on iOS 18 and later, and on macOS 15 and later. On a Mac, a person
can't type into the text of a document yet, and the modifiers for it aren't
declared. The article "Showing documents on a Mac" of the `SVGUIView` module
lists what else differs.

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
attribute does.

To let a person type into a `<text>` element of the document, keep an
`SVGTextEditing`, also a type of the `SVGUIView` module, and give it to the view
with ``SwiftUICore/View/svgTextEditing(_:)``. That works on iOS only.

<doc:EditingInSwiftUI> builds a small editor that selects, moves and types into
the elements of a document, undoes the changes, and saves the document.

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

### Editing Documents

- <doc:EditingInSwiftUI>
- ``SwiftUICore/View/svgTextEditing(_:)``
- ``SwiftUICore/View/onSVGTextChange(_:)``
- ``SwiftUICore/View/onSVGTextEditingEnd(_:)``

### Opening Links

- ``SwiftUICore/View/onSVGLinkTap(_:)``
