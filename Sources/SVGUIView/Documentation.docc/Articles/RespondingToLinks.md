# Responding to links and taps

Open the links of a document, and let taps play its animations.

## Overview

A link is an `<a>` element with an `href`. A person taps it where a shape, a
text or an image in it is the frontmost one, as
``SVGDocument/elements(at:tolerance:)`` finds them. What a tap does depends on
what the link refers to:

| Link | What a tap does |
| --- | --- |
| A SMIL animation of the document, such as `<a href="#fade">` for an `<animate id="fade">` | Plays the animation, with or without a handler |
| Anything else, such as a web page, a file or another element of the document | Calls ``SVGUIView/SVGUIView/onLinkTap``, or does nothing without it |

A tap can also begin and end animations that wait for a click, wherever they
are, as described in <doc:RespondingToLinks#Playing-an-animation-that-waits-for-a-click>.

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

### Playing an animation with a link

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

### Playing an animation that waits for a click

A tap is a click for the SMIL animations whose `begin` or `end` waits for one,
with or without an offset, such as `begin="click"` or `end="button.click+1s"`.
They work without a handler, and without a link:

```xml
<circle id="ball" cx="50" cy="50" r="20">
  <animate attributeName="r" values="20;30;20" begin="click" dur="0.4s"/>
</circle>
```

The click is on the frontmost shape under the finger, and on the elements that
the shape is in, up to the root element. A shape that a `<use>` element shows
is also in that element. A tap where there is no shape does nothing, even for an
animation that waits for a click on the root element, since SVG 2 never makes
that element the target of a tap. An animation that names no element, as with
`begin="click"`, waits for a click on the element that it changes.

One tap either begins an animation or ends it, as SMIL Animation defines:

- While the animation isn't active, a tap only begins it. With
  `begin="click" end="click+3s"`, the first tap doesn't make it end 3 seconds
  later, as it does in Chrome and Safari. Use `dur="3s"` for that.
- While it's active, a tap begins it again if its `begin` waits for the tap and
  its `restart` is `always`, the default. Otherwise, a tap ends it, if its
  `end` waits for the tap. So `begin="click" end="click"` with
  `restart="whenNotActive"` turns an animation on and off, which it doesn't in
  Chrome, Firefox and Safari.

Where a tap is on a link too, the animations begin and end first, and then the
link does what it does.

A tap on a copy that a `<use>` element shows plays the animation in the original
and in every copy, as in Safari. SVG 2 defines that a `begin="click"` without
the name of an element plays only in the tapped copy.

Other events, such as `mouseover` and `mousedown`, and access keys never come.
Begin those animations with ``SVGDocument/Element/beginElement()``.

### Still images

A tap doesn't begin or end animations while the view shows a still image: where
the configuration's animation mode is
``SVGUIViewConfiguration/AnimationMode/none``, or while Reduce Motion holds the
animations.

### Taps with other gestures

The view finds the shape under a finger in the background, after the tap. It
can't know in time to keep the tap from other gestures, so it leaves every
touch to them:

- Scrolling and dragging from a link work, and don't follow it.
- A tap gesture of your app on the view or around it gets the taps on links and
  animations too.
- For a double tap of your app, the first tap already follows the link or
  begins the animation.

The view takes no touches in a document where a tap does nothing, and none
while a person edits a text of the document.

### What taps don't do

- A link in another link isn't followed. The outer one is, as SVG 2 defines,
  while Chrome, Firefox and Safari follow the inner one.
- VoiceOver doesn't read the links and what begins an animation yet. Give people
  another way to open a link or play an animation that they need.
