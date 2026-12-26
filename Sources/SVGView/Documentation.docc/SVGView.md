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

### Opening Links

- ``SwiftUICore/View/onSVGLinkTap(_:)``
