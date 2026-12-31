# SVGUIView

[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fnnabeyang%2FSVGUIView%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/nnabeyang/SVGUIView)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fnnabeyang%2FSVGUIView%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/nnabeyang/SVGUIView)

A view that displays a single SVG image in your interface, for SwiftUI, UIKit and AppKit.

## Documentation

The documentation is hosted on the [Swift Package Index](https://swiftpackageindex.com/nnabeyang/SVGUIView/documentation/svguiview).

## Requirements

- iOS 18 or later
- macOS 15 or later, from 0.52.0. The tests run on macOS 27, and not on macOS 15 and 26. A person can't type into the text of a document there yet. [Showing documents on a Mac](https://swiftpackageindex.com/nnabeyang/SVGUIView/documentation/svguiview/showingdocumentsonmac) lists what else differs.
- Xcode 27 or later, to build the package

## Demo

SVGUIView plays the CSS and SMIL animations of an SVG document. The recording
shows [docs/demo.svg](docs/demo.svg) played by SVGView (top) and by WebKit
(bottom) at the same time in the simulator.

| SVG (in your browser) | SVGUIView and WebKit |
|---|---|
| <img src="docs/demo.svg" width="360"> | <img src="docs/demo.gif" width="360"> |

### Demo app

The demo app shows the document API of SVGUIView: editing text, dragging,
drawing, and hit testing. It builds without any assets that aren't in the
repository:

1. Open `Development/DemoApp/DemoApp.xcodeproj` in Xcode 27 or later.
2. Choose the `SVGUIViewDemo` scheme and a simulator with iOS 18 or later, or My Mac, and run it. On a Mac, the app
   has no demo of typing text.

To run it on a device, choose your team in Signing & Capabilities of the
`SVGUIViewDemo` target, and change the bundle identifier to one of yours.

| Type Text | Drag a Shape |
|---|---|
| <img src="docs/demo-text.gif" width="270"> | <img src="docs/demo-drag.gif" width="270"> |
| Tap the picture to add a text, and type into it with the keyboard. The controls change the size and the style of the selected text, and a finger moves it. | Drag the handle over a document of thousands of shapes, which changes its `transform` attribute at every movement of the finger. |

| Hit Testing | Draw and Share |
|---|---|
| <img src="docs/demo-hit-testing.gif" width="270"> | <img src="docs/demo-draw.gif" width="270"> |
| Touch the view to list the elements at the point from the front, which `elements(at:tolerance:)` finds. The tolerance lets a finger pick a thin line. | Drag to draw a line, and tap to put a circle, which add `path` and `circle` elements to the document. The share button saves the drawing as an SVG file. |

## Usage

### SwiftUI

Showing an SVG file with `SVGView`:
```swift
import SVGView
import SwiftUI

struct ContentView: View {
  var body: some View {
    SVGView(contentsOf: Bundle.main.url(forResource: "example", withExtension: "svg")!)
  }
}
```

From 0.51.0, an app can keep the document, read it and change it. The view shows the changes:
```swift
import SVGUIView
import SVGView
import SwiftUI

struct BadgeView: View {
  @State private var document: SVGDocument

  init(data: Data) {
    _document = State(initialValue: SVGDocument(data: data))
  }

  var body: some View {
    SVGView(document: document)
    Button("Highlight") {
      document.element(id: "star")?.setAttribute("fill", to: "gold")
    }
  }
}
```

[Editing documents in SwiftUI](https://swiftpackageindex.com/nnabeyang/SVGUIView/documentation/svgview/editinginswiftui) describes how to
find the elements that a person touches, move them, and edit text.

### UIKit

Creating an `SVGUIView`:
```swift
import SVGUIView

let url = Bundle.main.url(forResource: "example", withExtension: "svg")!
let svgView = SVGUIView(contentsOf: url)!
view.addSubview(svgView)
```

The view plays the animations of the document by default, except while Reduce Motion is on. Showing the document as a still image instead:
```swift
svgView.configuration = SVGUIViewConfiguration(animation: .none)
```

### AppKit

On a Mac, `SVGUIView` is an `NSView`:
```swift
import AppKit
import SVGUIView

let url = Bundle.main.url(forResource: "example", withExtension: "svg")!
let svgView = SVGUIView(contentsOf: url)!
svgView.contentMode = .scaleAspectFit
window.contentView?.addSubview(svgView)
```

## Installation

### SwiftPM

Add the package as a dependency, and the product `SVGView` for SwiftUI, `SVGUIView` for UIKit and AppKit, or both:

```swift
let package = Package(
    // name, platforms, products, etc.
    dependencies: [
        // other dependencies
        .package(url: "https://github.com/nnabeyang/SVGUIView", from: "0.52.0"),
    ],
    targets: [
        .executableTarget(name: "<executable-target-name>", dependencies: [
            // other dependencies
            .product(name: "SVGView", package: "SVGUIView"),
            .product(name: "SVGUIView", package: "SVGUIView"),
        ]),
        // other targets
    ]
)
```

### CocoaPods

Add the following to your Podfile:

```terminal
pod 'SVGUIView'
```

## License

SVGUIView is published under the MIT License, see LICENSE.

## Author
[Noriaki Watanabe@nnabeyang](https://bsky.app/profile/did:plc:bnh3bvyqr3vzxyvjdnrrusbr)
