# Responding to links

Open the links of a document, and let its links play its animations.

## Overview

A link is an `<a>` element with an `href`. A person taps it where a shape, a
text or an image in it is the frontmost one, as
``SVGDocument/elements(at:tolerance:)`` finds them. What a tap does depends on
what the link refers to:

| Link | What a tap does |
| --- | --- |
| A SMIL animation of the document, such as `<a href="#fade">` for an `<animate id="fade">` | Plays the animation, with or without a handler |
| Anything else, such as a web page, a file or another element of the document | Calls ``SVGUIView/SVGUIView/onLinkTap``, or does nothing without it |

### Opening a link

The view never opens a link itself. A document can link to anything, and a
person might not expect a picture to open a page or another app. Set a handler
to be told about the links, and decide there:

```swift
view.onLinkTap = { link in
  guard let url = link.url, url.scheme == "https" else { return }
  UIApplication.shared.open(url)
}
```

Check the scheme of ``SVGUIView/SVGUIView/Link/url`` before you open it, most of
all for a document that your app didn't make. A link can have a scheme that
opens another app or places a call, or one that means nothing outside a
browser, such as `javascript:`.

A relative URL is relative to the ``SVGUIView/SVGUIView/baseURL`` of the view,
and ``SVGUIView/SVGUIView/Link/url`` is `nil` if the view has none. A link to
another element of the document, such as `#details`, comes with its
``SVGUIView/SVGUIView/Link/href``, so that an app can show that element.

In SwiftUI, `SVGView` has the `onSVGLinkTap(_:)` modifier.

### Playing an animation

A link to an animation is safe to follow, so it works without a handler. What it
does is what SMIL Animation defines for links, which depends on whether the
animation has a time that it begins at:

- An animation without one, as with `begin="indefinite"` before the first tap,
  begins at the time of the tap, as ``SVGDocument/Element/beginElement()``
  begins it.
- For any other, such as at the second tap, the timeline of the whole document
  moves to the time that the animation begins at. The other animations of the
  document, CSS animations too, move with it, so what followed the first tap
  plays again. Firefox does the same, except for CSS animations, while Chrome
  and Safari begin only the animation again, at the time of the tap.

To begin only one animation whenever a person taps something, find the element
with ``SVGDocument/element(at:tolerance:)`` in a gesture of your app, and call
``SVGDocument/Element/beginElement()``.

A link does nothing to the animations while the view shows a still image: where the configuration's animation mode is
``SVGUIViewConfiguration/AnimationMode/none``, or while Reduce Motion holds the
animations.

### Links with other gestures

The view finds the link under a finger in the background, after the tap. It
can't know in time to keep the tap from other gestures, so it leaves every
touch to them:

- Scrolling and dragging from a link work, and don't follow it.
- A tap gesture of your app on the view or around it gets the taps on links too.
- For a double tap of your app, the first tap already follows the link.

The view takes no touches for links in a document without any that a tap
follows, and none while a person edits a text of the document.

### What links don't do

- A link in another link isn't followed. The outer one is, as SVG 2 defines,
  while Chrome, Firefox and Safari follow the inner one.
- VoiceOver doesn't read the links yet. Give people another way to open a link
  that they need.
