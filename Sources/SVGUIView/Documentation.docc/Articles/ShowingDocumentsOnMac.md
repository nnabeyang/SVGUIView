# Showing documents on a Mac

Display, play and change SVG documents in an AppKit app, and learn what differs from iOS.

## Overview

On macOS 15 and later, ``SVGUIView/SVGUIView`` is an `NSView`. It has the same
name and the same API as on iOS, other than what this article lists: it shows
documents, plays their animations, follows their links, takes snapshots and
shows the changes that an app makes to its ``SVGDocument``.

```swift
import AppKit
import SVGUIView

let url = Bundle.main.url(forResource: "example", withExtension: "svg")!
let svgView = SVGUIView(contentsOf: url)!
svgView.contentMode = .scaleAspectFit
window.contentView?.addSubview(svgView)
```

In SwiftUI, `SVGView` is written as on iOS.

The tests of the package run on macOS 27, and not on macOS 15 and 26, so test an
app that supports those versions on them.

> Note: This documentation is built for iOS, so it shows the declarations of
> iOS, such as the ones with `UIImage`.

### Editing text

A person types into the text of a document with the keys, the input method and
the mouse, as into a text view. The API is the same as on iOS:
``SVGTextEditing`` and the modifiers of `SVGView` in SwiftUI, and
``SVGUIView/SVGUIView/beginTextEditing(of:selecting:)`` and
``SVGUIViewTextEditingDelegate`` with the view itself. The methods of the view
that take a `UITextRange` on iOS take a `Range<Int>` of characters.

- The Edit menu of the app cuts, copies, pastes, deletes and selects all, and a
  right click on the text shows a menu with Cut, Copy and Paste. Copied text
  has no attributes.
- Where ``SVGTextEditing/allowsEditingTextAttributes`` is `true`, ⌘B, ⌘I and ⌘U
  and the menu of a right click change the text to bold, italic and underlined.
  The Format menu does too, which `TextFormattingCommands` of SwiftUI adds to
  an app. A menu item or a button of the app with the same keys gets them
  first.
- The app undoes the changes, as on iOS.

<doc:ChangingDocuments#Typing-text> describes the editing. It works as in an
`NSTextView`, with these differences from it:

- The view doesn't check or correct the spelling, and the selected text can't be
  dragged to another place.
- ⌘B, ⌘I and ⌘U work in an app without a Format menu too.
- ↓ and ↑ that go on over shorter lines return to the place in the line where
  the caret was before them.
- ⌘→ in a line that wraps within a word stops before its last character.
- The keys that insert a separator of lines or paragraphs, such as ⌃Return,
  insert a line feed.

### Types of AppKit

- The view has a `contentMode` like that of `UIView`, which `NSView` doesn't
  have. Its type is `SVGUIView.ContentMode`, with the same cases as
  `UIView.ContentMode`. The name works on iOS too, so code for both systems can
  use it.
- ``SVGUIView/SVGUIView/takeSnapshot(rect:at:scale:)`` returns an `NSImage`,
  whose size in points is its size in pixels.
  ``SVGUIView/SVGUIView/takeCGImageSnapshot(rect:at:scale:)`` returns a
  `CGImage` on both systems.
- The origin of the view is its top left corner, as that of a document, so the
  points of the document API need no conversion from the coordinates of the
  view.

### Fonts

Text looks different where the fonts of the systems differ:

- `Times`, and text whose font isn't installed or isn't given, is drawn with
  the Times of the Mac. iOS has no Times, and draws it with Times New Roman.
- The fonts that take over characters that a font doesn't have, such as those
  of Chinese and Japanese, can be other ones.
- Text styles, such as `UICTFontTextStyleBody`, have the smaller sizes of a Mac.

An app that needs the same text on both systems can give the document a font
with an `@font-face` rule.

### Clicks

A click on a link, or on what begins an animation, does what a tap does on iOS,
which <doc:RespondingToLinks> describes. It does so in a window that isn't
active too.

### Playback

The animations stop while the window is minimized, closed or covered by other
windows, and go on where they stopped when it can be seen again. An app that is
only behind another one keeps playing in the windows that can be seen.

### Views of SwiftUI in a window of AppKit

An `NSHostingView` or an `NSHostingController` makes its window as large as its
content by default. `SVGView` has no size of its own until its document is
loaded, so the window can become as small as its title. Give the view a frame, or
turn that off:

```swift
let hostingView = NSHostingView(rootView: SVGView(contentsOf: url))
hostingView.sizingOptions = []
window.contentView = hostingView
```

A window of a SwiftUI `WindowGroup` keeps its size.
