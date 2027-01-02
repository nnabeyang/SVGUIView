# Changing a Document

Find the elements of the document that a view displays, change their attributes, classes and styles, insert and remove elements, read their shapes, and find the elements at a point from Swift.

## Overview

SVGUIView doesn't run the scripts of a document. Instead, an app reads and
changes the document of a view through ``SVGUIView/SVGUIView/document``, an
``SVGDocument``. The API follows the DOM where it fits Swift.

```swift
let document = svgView.document
if let button = document.element(id: "play") {
  button.classList.add("active")
  button.setAttribute("fill", to: "red")
  button.style.setProperty("opacity", to: "0.5")
}
```

An app can also create a document that it keeps, and give it to a view. The
document keeps its changes and the time of its animations when the view goes
away, and the next view goes on from there without parsing it again.
``SVGDocument/load(_:baseURL:)`` parses it off the main actor:

```swift
let document = await SVGDocument.load(data)
document.element(id: "play")?.setAttribute("fill", to: "red")
svgView.document = document
```

One view shows a document at a time, and what depends on the view, such as the
bounding boxes and the elements at a point, is `nil` or empty while none does.
In SwiftUI, `SVGView(document:)` shows a document, and a view that reads the
document is updated when it changes. The article "Editing documents in SwiftUI"
of the `SVGView` module builds a small editor with it.

### Finding elements

``SVGDocument/element(id:)`` finds the first element with an ID, and
``SVGDocument/querySelector(_:)`` and ``SVGDocument/querySelectorAll(_:)``
find the elements that CSS selectors match, in document order. An element has
``SVGDocument/Element/querySelector(_:)`` and
``SVGDocument/Element/querySelectorAll(_:)`` too, which find its descendants.
The searches include elements that SVGUIView doesn't render, such as `<style>`
elements and animation elements.

```swift
let squares = try document.querySelectorAll("g.squares > rect")
```

Selectors match type, class and ID selectors, attribute selectors, combinators,
the pseudo-classes of the structure of the tree, such as `:first-child` and
`:nth-child()`, and `:not()`, `:is()` and `:where()`. A selector with a
pseudo-class that depends on user actions or on the language, such as `:hover`
or `:lang()`, matches no element. Selectors that can't be parsed throw an
``SVGDocument/SelectorError``.

### Changing elements

An ``SVGDocument/Element`` reads and changes its attributes as they're written:

- ``SVGDocument/Element/attribute(_:)``,
  ``SVGDocument/Element/setAttribute(_:to:)`` and
  ``SVGDocument/Element/removeAttribute(_:)`` read, set and remove an
  attribute. Attributes are named without a namespace, except the `href` of
  the XLink namespace, which is named `xlink:href`. It's a separate attribute
  from `href`, as in SVG 2: an element that has both uses `href`, and uses
  `xlink:href` once `href` is removed. An attribute that the document can't
  write as XML isn't set, as a parsed document doesn't have one: a name with
  another prefix, such as `foo:bar`, `xmlns` and the names with its prefix,
  and a name that isn't a name of XML.
- ``SVGDocument/Element/classList`` adds, removes and toggles the classes of
  the `class` attribute.
- ``SVGDocument/Element/style`` declares and removes the properties of the
  `style` attribute.

A change is visible at once to the methods that read the document. Values
aren't checked: a value that SVGUIView can't parse is ignored when the
document is rendered, as it is when the document is written with it.

### Changing the tree

``SVGDocument/createElement(_:)`` creates an element of the SVG namespace, and
``SVGDocument/Element/append(_:)`` and
``SVGDocument/Element/insert(_:before:)`` insert it among the children of
another element. ``SVGDocument/Element/remove()`` removes an element from its
parent, with its descendants. An element with a name that isn't a name of XML,
such as `foo:bar` or `has space`, is created, but it isn't rendered, and the
document isn't written with it or its descendants, so that the written SVG can
be read again. A `use` element that references one of its descendants shows
nothing in the document that is read from it.

```swift
let circle = document.createElement("circle")
circle.setAttribute("cx", to: "50")
circle.setAttribute("cy", to: "50")
circle.setAttribute("r", to: "10")
try document.rootElement?.append(circle)

// Later, take the circle out of the document.
circle.remove()
```

``SVGDocument/Element/parent`` and ``SVGDocument/Element/children`` walk the
tree. Inserting an element that has a parent moves it, and since an element is
painted over the siblings before it, moving an element among its siblings
changes what covers what:

```swift
// Bring the shape to the front, or send it to the back.
try shape.parent?.append(shape)
try shape.parent?.insert(shape, before: shape.parent?.children.first)
```

An element that isn't in the tree, because it was created and not inserted
yet or because it was removed, is read and changed as any other element, with
its descendants, so a group can be made with its children before it's
inserted. ``SVGDocument/Element/isConnected`` tells whether an element is in
the tree. The view shows only the elements of the tree, and the searches of
the document find only them.

The document keeps the elements that are removed, so that an element can be
inserted again as the same element, such as to undo its removal. They take
memory until the document is released.

Inserting an element where it can't be throws an
``SVGDocument/HierarchyError``: in itself or in one of its descendants, in an
element of another document, or before an element that isn't a child of the
parent. The root element stays where it is.

An inserted element starts the CSS animations that its styles give it at the
time that it's inserted, and starts no transitions, also when it was removed
and is inserted again. SMIL animation elements can be inserted and removed as
other elements, and play on the timeline of the document.

### Changing text and style sheets

``SVGDocument/Element/textContent`` reads the character data of an element and
its descendants, such as the text of a `<text>` element. Setting it replaces
the children of the element with the text, as the DOM does, and the document
keeps the removed children as it keeps other removed elements.

```swift
score.textContent = "Score: \(points)"
```

The style sheets of the document come from its `<style>` elements in the tree.
Inserting or removing a `<style>` element, or changing its text or its `type`,
makes the style sheets again, as a browser does. A change of the style sheets
cascades every element of the document again, which takes as long as giving
the view new data, so change attributes or classes to change a few elements.
The change starts the transitions of the values that it changes, and the
animations that it starts start at the time of the change. A style sheet that
reads files with `@import` reads them again at the next rendering.

### Reading computed values

An inspector of an editing app shows the values that a selected element is
drawn with, such as its fill and the width of its stroke, wherever they come
from. ``SVGDocument/Element/computedStyle`` reads them, as the DOM's
`getComputedStyle()` does: the values after the style sheets, the
presentation attributes, the `style` attribute and inheritance are applied.

```swift
let fill = rect.computedStyle.property("fill")  // "rgb(255, 0, 0)"
let width = rect.computedStyle.property("stroke-width")  // "2px"
```

The values are written as browsers write them, so an app can show them as it
shows the values of a browser:

- Colors of hex digits, names, `rgb()`, `hsl()` and `hwb()` are `rgb()` or
  `rgba()`, with `currentcolor` resolved to the color that it is. Colors of
  other functions are in the forms of their functions, such as
  `oklch(0.6 0.2 30)` and `color(display-p3 1 0 0)`, as CSS Color 4 says. A
  `color-mix()` is in the form of its space, a relative color in the form of
  its function, and a color that an animation interpolates in Oklab is
  `oklab()`. Missing components are `none`, and the hue of a gray is the hue
  that it's written with, such as `oklch(0.5 0 30)`, in `color` and in the
  colors that take `currentcolor` from it too.
- Absolute lengths and lengths in `em` are in pixels. A percentage stays a
  percentage, since it's resolved where it's used, such as against the
  viewport of a `width`.
- Numbers have at most six significant digits, such as `0.707107`.
- A `transform` is the `matrix()` of its functions.

The values are the ones at the time that the view displays, with its
animations then, and a change of the document is visible at once. Style
sheets in other files apply once the view has read them, which it does when
it renders the document. An element that isn't in the document's tree, and a
property that SVGUIView doesn't support, such as `line-height`, have no value.

### Reading the shapes of elements

An app that edits a document draws over the view, such as the frame and the
handles of the shape that a finger selected. Three methods read what it needs,
as the DOM's `getBBox()` and `getScreenCTM()` do:

- ``SVGDocument/Element/boundingBox(includingStroke:)`` reads the bounding box
  of an element in its user space, with or without its stroke.
- ``SVGDocument/Element/path()`` reads its shape, such as the path of a
  `<path>` element or the rounded rectangle of a `<rect>`, in the same
  coordinates.
- ``SVGDocument/Element/transformToView()`` reads the transform from those
  coordinates to the coordinates of the view, with the transforms of the
  element and its ancestors, the view boxes, and how the view places the
  document with its `contentMode`.

A `<tspan>` element has the box of the cells of its glyphs and the outlines of
its glyphs, as a `<text>` element does, in the coordinates of its `<text>`
element.

```swift
guard let box = await shape.boundingBox(includingStroke: true),
  let transform = await shape.transformToView()
else { return }
// A layer over the view outlines the shape.
selectionLayer.path = CGPath(rect: box, transform: [transform])
```

The methods read the document with every change made so far, at the time that
the view displays, without waiting for a rendering, so they read a shape
that was moved just before. They find the geometry off the main actor, as a
rendering does, and return `nil` for an element that the view doesn't show,
such as one that was removed, and for an element that isn't a graphics
element, such as a `<mask>`. As SVG 2 has it, an element that isn't rendered,
such as one in a `<defs>` element or with `display: none`, has the geometry
that it would have if it were rendered. The geometry depends on the size and
the content mode of the view, so read it again when they change.

### Editing text

An app that edits text, such as text that a person adds to a picture, puts a
caret between its characters and selects them. ``SVGDocument/Element/textLayout()``
reads where the characters of a `<text>` element, or of a `<tspan>` in it, are,
as the DOM's `getStartPositionOfChar()`, `getExtentOfChar()` and
`getCharNumAtPosition()` find them:

```swift
// Puts the caret where a finger tapped the text.
if let layout = await text.textLayout(),
  var transform = await text.transformToView() {
  let point = touch.location(in: svgView).applying(transform.inverted())
  caret = layout.insertionIndex(closestTo: point)
  caretLayer.path = layout.caretPath(at: caret)?.copy(using: &transform)
}
```

The layout has the characters that the text renders and, for each of them,
where it starts and ends on the baseline, the box of its cell and its angle, in
the user space of the text. ``SVGDocument/TextLayout/characterIndex(at:)``
finds the character at a point, and
``SVGDocument/TextLayout/insertionIndex(closestTo:)`` the position between
characters that's closest to it, which can be between the characters of a
ligature.

The characters are the ones after the white space is processed, and each
`Character` of Swift is one, so an emoji is one character. With
`white-space: pre`, or `xml:space="preserve"`, the white space stays as it is,
so the characters of a `<text>` element without spans are the ones of its
``SVGDocument/Element/textContent``, and the positions between them are the
ones of the string that the app changes. The layout is found off the main
actor, as a rendering is, so read it again after changing the text.

### Typing text

This section describes typing on iOS. On a Mac, a person types with the keys,
the input method and the mouse instead, and
<doc:ShowingDocumentsOnMac#Editing-text> lists what differs.

A person types into a `<text>` element of the document as into a text field:
``SVGUIView/SVGUIView/beginTextEditing(of:selecting:)`` makes the view the first
responder, shows the keyboard, and shows the caret, the selection with its
handles, the loupe and the edit menu over the text. Text that the keyboard
composes, such as Japanese before it's converted, is shown in the text,
underlined, until it's committed.

```swift
// Adds a text where a finger tapped, and lets the person type into it.
let text = svgView.document.createElement("text")
text.setAttribute("x", to: "\(point.x)")
text.setAttribute("y", to: "\(point.y)")
text.setAttribute("font-size", to: "32")
try svgView.document.rootElement?.append(text)
svgView.textEditingDelegate = self
await svgView.beginTextEditing(of: text)
```

A tap outside the text, ``SVGUIView/SVGUIView/endTextEditing()``, new data and
removing the element from the document end the editing. The
``SVGUIView/SVGUIView/textEditingDelegate`` hears when the editing begins and
ends, and each change of the text with the styled text and the selection before
it, which an app registers to undo. Undo selects the characters that the person
replaced, as a text view does:

```swift
func svgView(
  _ view: SVGUIView, didChangeTextOf element: SVGDocument.Element,
  fromStyledText oldText: SVGStyledText, selection: Range<Int>
) {
  undoManager?.registerUndo(withTarget: element.document) { _ in
    element.setStyledText(oldText, selecting: selection)
  }
}

func svgViewDidEndTextEditing(_ view: SVGUIView, element: SVGDocument.Element) {
  // A text that the person left empty is removed.
  if element.textContent.isEmpty { element.remove() }
}
```

While the keyboard composes text, the delegate hears of each change of the
marked characters with
``SVGUIViewTextEditingDelegate/svgView(_:didChangeMarkedTextOf:)`` instead,
which isn't for undo. An app that shows something with the text, such as a frame
around it, updates it from both methods:

```swift
func svgView(_ view: SVGUIView, didChangeMarkedTextOf element: SVGDocument.Element) {
  updateFrame(of: element)
}
```

The editing works as in a `UITextView`, with these differences from it:

- The view doesn't underline the words that are misspelled. It underlines a
  word that the keyboard corrected, as a `UITextView` does.
- How much one undo takes back, such as the characters that a person typed one
  after another, is up to the undo that the app registers for each change. A
  `UITextView` takes back the characters typed together at once.
- Replace… of the edit menu offers the words that `UITextChecker` guesses for
  the selected word, in the language of the keyboard, so they can differ from
  the words that the keyboard suggests, which a `UITextView` offers.
- The words that the system suggests when a person taps a misspelled word don't
  replace it, because the system gives the chosen word to a `UITextView` only.
  A person can choose a word from Replace… of the edit menu instead, after a
  double tap on the word. The words that undo a correction of the keyboard
  replace the word as in a `UITextView`.
- A tap in the characters that the keyboard composes, such as kana that it
  converts, moves the caret into them, and the keyboard goes on offering
  candidates for all the characters. In a `UITextView`, it offers candidates
  for the characters before the caret, because the system handles the tap in a
  `UITextView` with an interaction that it doesn't give other views.

The text is a `<text>` element with character data and `<tspan>` elements of
runs, or with `<tspan>` elements that are its lines of them, each line with an
`x` attribute, or a `y` attribute in vertical text. The `<tspan>` of a run has
no position attributes, such as `dx`, and no child elements. It can also be on
a path, as <doc:ChangingDocuments#Typing-along-a-path> describes. Other text, such
as text with spans that move their characters, isn't edited. The editing sets
`xml:space="preserve"`, so that the spaces that the person types are kept, and
writes a text of more than one line as `<tspan>` elements, each `1.2em` after
the one before it, as other editors write it. The style of the whole text, such
as its fill, font and `text-anchor`, is changed with its attributes and its
style, as the style of any element is. <doc:EditingArchitecture#Text-editing>
describes how the view works with the keyboard and why the text is written in
this form.

### Formatting ranges of text

A range of the text that a person types into can have attributes of its own,
such as bold or another color.
``SVGUIView/SVGUIView/setTextAttribute(_:to:in:)`` sets an attribute of the
selection, and the characters are written as a `<tspan>` element with the
attribute. Without a selection, the attribute is for the characters that are
typed next. Typed characters take the attributes of the character before them.
``SVGUIView/SVGUIView/textAttributes(in:)`` gives the attributes that the
selection has, which an app shows in its controls:

```swift
@objc func bold() {
  let isBold = svgView.textAttributes()["font-weight"] == "bold"
  svgView.setTextAttribute("font-weight", to: isBold ? nil : "bold")
}
// <text x="10" y="50">Hello, <tspan font-weight="bold">world</tspan></text>
```

With ``SVGUIView/SVGUIView/allowsEditingTextAttributes``, a person also toggles
bold, italic and underline with the edit menu and with ⌘B, ⌘I and ⌘U of a
keyboard. ``SVGDocument/Element/styledText`` reads the text with the
attributes of its runs as an ``SVGStyledText``, and
``SVGDocument/Element/setStyledText(_:selecting:)`` writes it, which undoes a
change.

In SwiftUI, an ``SVGTextEditing`` edits the text of a document that an `SVGView`
shows. It begins and ends the editing, and has the text, the selection, the
frame of the caret and the attributes of the selection as `Observable` values:

```swift
SVGView(document: document)
  .svgTextEditing(editing)
  .onSVGTextChange { change in
    undoManager?.registerUndo(withTarget: change.element.document) { _ in
      change.element.setStyledText(change.oldText, selecting: change.oldSelection)
    }
  }
  .onSVGTextEditingEnd { element in
    if element.textContent.isEmpty { element.remove() }
  }
Button("Bold") { editing.toggleBold() }
```

### Wrapping the lines of a box of text

A text with a width, which ``SVGDocument/Element/inlineSize`` sets as its
`inline-size`, wraps its lines in the width as a person types, as the boxes of
text of editing apps do. A line feed that the person types starts a paragraph,
and each paragraph wraps into lines at the places where Unicode allows a line
break. A word that is wider than the width breaks between its characters.

```swift
@objc func addBox(_ gesture: UIPanGestureRecognizer) {
  // ... the box that the finger drew, in the user space of the document
  let text = svgView.document.createElement("text")
  text.setAttribute("x", to: "\(box.minX)")
  text.setAttribute("y", to: "\(box.minY + 30)")
  try? svgView.document.rootElement?.append(text)
  text.inlineSize = box.width
  Task { await svgView.beginTextEditing(of: text) }
}
```

Browsers don't wrap text by `inline-size`, which SVG 2 defines, and SVGUIView
doesn't either, so the lines are written as elements, which every renderer
draws: each paragraph is a `<tspan>` element without position attributes, and
the lines that it wraps into are `<tspan>` elements in it, each with `x` and
`dy`. The space where a line wraps stays at the end of the line.

```xml
<text x="10" y="40" style="inline-size:150px" xml:space="preserve">
  <tspan><tspan x="10" dy="0">The quick brown </tspan><tspan x="10" dy="1.2em">fox</tspan></tspan>
  <tspan><tspan x="10" dy="1.2em">A second paragraph</tspan></tspan>
</text>
```

The text that the view edits, ``SVGDocument/Element/styledText`` and the text
that the delegate gives have a line feed between the paragraphs, and none
where a paragraph wraps, so undoing a change wraps the paragraphs again.
Setting the width again wraps the lines in the new width, and setting `nil`
makes each paragraph one line. An app that lets a person change the width,
such as with a handle on the side of the box, keeps the width before the change
to undo it. The view that shows the document measures the characters to wrap
them, so a text that no view shows has each paragraph as one line until it's
written again in a view.

### Typing along a path

A text on a path, a `<text>` element whose content is a `<textPath>` element, is
edited where it's shown: the characters that a person types follow the path,
and the caret and the selection turn with it.

```xml
<circle id="badge" cx="100" cy="100" r="60"/>
<text><textPath href="#badge" startOffset="25%">Around the badge</textPath></text>
```

```swift
await svgView.beginTextEditing(of: text)
```

The `<text>` has nothing but the `<textPath>`, which has character data and
`<tspan>` elements of runs, and the path is a `<path>` element or a basic shape
of the document, or the `path` attribute. ``SVGDocument/Element/styledText``
reads the text in the `<textPath>`, and
``SVGDocument/Element/setStyledText(_:selecting:)`` writes it there, so
attributes and undo work as for other text.

- Text on a path is one line. Return types nothing, and the line breaks of text
  that a person pastes or an app sets become spaces.
  ``SVGDocument/Element/inlineSize`` is `nil`, and setting it does nothing.
- The characters past the end of the path stay in the text, and aren't drawn, as
  SVG defines. They're drawn again when the path or the font size makes room.

### Putting text on a shape

``SVGDocument/Element/textPath`` puts a text on a `<path>` element or a basic
shape, moves it, and takes it off again. An app doesn't write the `<textPath>`
element itself:

```swift
// Over the center of a circle, which starts at its right and goes clockwise.
text.setAttribute("text-anchor", to: "middle")
text.textPath = SVGTextPath(shape: circle, startOffset: 0.75)
// Inside the circle. The right side goes the other way, from the end.
text.textPath = SVGTextPath(shape: circle, startOffset: 0.25, side: .right)
// A straight text again, where it started.
text.textPath = nil
```

``SVGTextPath/startOffset`` is a part of the length of the shape, from 0 to 1,
so a text in the middle of a curve stays in the middle when the curve changes.
It's written as a percentage.

An app that lets a person drag the text along the shape draws a handle at
``SVGDocument/Element/textPathPoint(at:)``, and finds the place for the finger
with ``SVGDocument/Element/textPathPosition(closestTo:sideTolerance:)``:

```swift
func dragHandle(to finger: CGPoint) async {
  guard let transform = await text.transformToView(), var path = text.textPath,
    let position = text.textPathPosition(
      closestTo: finger.applying(transform.inverted()), sideTolerance: 20)
  else { return }
  path.startOffset = position.startOffset
  path.side = position.side
  text.textPath = path
}
```

The handle is on the shape, so a finger that drags it crosses the shape again
and again. The text stays on its side while the finger is within the tolerance,
and goes to the other side when the finger leaves the shape there.

- The text and the shape belong in the same parent. The `transform` of the shape
  applies to its text, and the transforms of the ancestors of the shape don't, as
  SVG defines.
- A text isn't drawn after its shape is removed, so take it off the shape first.
- Putting a text on a shape makes its lines one line, and removes its width, its
  `x` and its `y`. Taking it off doesn't bring them back, so keep
  ``SVGDocument/Element/styledText``, ``SVGDocument/Element/inlineSize`` and the
  attributes from before to undo it.
- The text can be edited meanwhile. The caret and the selection follow it.

Browsers draw two kinds of text on a path differently, which matters to an app
that writes documents for them:

- Chrome doesn't draw text on a basic shape, such as a `<circle>`. Firefox and
  Safari draw it. A `<path>` element of the same shape works in all of them, and
  <doc:#Saving-a-document> can write the shape as one.
- Safari ignores `side="right"`. It draws the text on the left side of the path,
  and measures `startOffset` from the start of the path, so the text is at another
  place too. Chrome and Firefox draw it on the right side, and measure from the
  end.

### Measuring shapes

An app places things along a shape, or lets a finger slide along it, with
two methods that measure a `<path>` element or a basic shape, such as a
`<circle>`, as the DOM's `getTotalLength()` and `getPointAtLength()` do:

- ``SVGDocument/Element/totalLength()`` reads the length of the shape.
- ``SVGDocument/Element/point(atLength:)`` reads the point at a length along
  the shape from its start, and the angle of the direction that the shape
  goes in there.

```swift
// Places a mark at the middle of a path, turned along it.
if let length = path.totalLength(),
  let point = path.point(atLength: length / 2) {
  mark.setAttribute(
    "transform",
    to: "translate(\(point.location.x) \(point.location.y)) rotate(\(point.angle * 180 / .pi))")
}
```

The points are in the user space of the shape, as the shapes that
``SVGDocument/Element/path()`` reads are. The `pathLength` attribute of the
shape doesn't change the lengths, as it doesn't in the DOM. A basic shape
starts and goes as SVG 2 specifies its path: a `<circle>` starts at the right
of its center and goes clockwise. The curves are measured as text on a path
and motion along a path measure them, as many short lines, so the length of
a curve differs a little from its exact length.

Unlike the methods that read the geometry, the two methods return at once.
They measure the shape on the main actor, with every change made so far, at
the time that the view displays. Its percentages are resolved with the size
of the view, so they return `nil` for an element that the view doesn't show,
and for an element that isn't a `<path>` element or a basic shape.

### Finding the element at a point

``SVGDocument/element(at:tolerance:)`` finds the frontmost element at a point
of the view, as the DOM's `elementFromPoint()` does, and
``SVGDocument/elements(at:tolerance:)`` finds every element there from the
front, such as to pick the shape under the one that a finger selected. A
tolerance in points of the view lets a finger pick a thin line or a small
shape near the point.

```swift
let point = touch.location(in: svgView)
guard let shape = await svgView.document.element(at: point, tolerance: 8)
else { return }
// Outline the shape that the finger picked.
if let box = await shape.boundingBox(includingStroke: true),
  let transform = await shape.transformToView() {
  selectionLayer.path = CGPath(rect: box, transform: [transform])
}
```

As SVG 2 hit-tests the targets of pointer events, an element is hit where its
fill and its stroke paint, while it's visible, and its `pointer-events`
property chooses other areas: `all` hits a shape over its fill and its stroke
whatever they paint, and `none` makes an element, such as a decoration over
the shapes, never hit, so that the shapes under it are. Text is hit over the
cells of its glyphs, as the `text` or the `tspan` element of the glyph, and
the content of a `<use>` element as the `<use>` element. Clip paths limit where
an element is hit, while its opacity, its filter and its mask don't, and the
markers of a shape aren't hit, as in browsers.

```swift
// Selection handles drawn in the document don't hide the shapes under them.
handles.style.setProperty("pointer-events", to: "none")
```

### Showing the changes

The view shows the changes of its document at its next rendering, and the
changes made in one turn of the run loop are rendered together.
``SVGUIView/SVGUIView/takeSnapshot(rect:at:scale:)`` includes the changes that the
view hasn't rendered yet.

``SVGDocument/takeSnapshot(size:at:scale:)`` renders the document as its view
displays it, for an app that has the document and not the view, such as one that
shows it in a SwiftUI view. It also renders a document that no view shows, such
as for a thumbnail:

```swift
let document = try await SVGDocument.load(contentsOf: url)
let thumbnail = try await document.takeSnapshot(
  size: CGSize(width: 120, height: 120), scale: 2)
```

A change doesn't stop the rendering in progress: the view shows it, and then
renders the latest document. So an app that changes the document at every frame,
such as while a finger drags a shape, sees renderings even when rendering the
document takes longer than a frame.

Changes that follow one another within a short time are continuous changes.
While they last, the view shows the document in layers, as it shows playing
animations: an element whose `transform` attribute changes moves its layer, and
only the layers of the elements whose painting changes are painted again.
Inserting, removing or moving an element, or changing the character data of a
text, likewise paints again only the layers of the elements that it changes.
When the document stops changing, the view shows one image again, as a snapshot
renders it. So dragging a shape doesn't paint the rest of the document again,
while the pixels of a still view stay those of a snapshot. See
<doc:EditingArchitecture#Showing-continuous-changes> for which layers the
changes paint again.

Assigning new ``SVGUIView/SVGUIView/data`` to the view, or giving it to
``SVGUIView/SVGUIView/setData(_:)``, replaces its document.
The document that it replaces can still be read and changed, but the view no
longer shows it.

A change can start CSS animations, such as ones that a new class sets. They
start at the time of the change, as in a browser, while the animations that
the elements keep running play on. Removing an animation and adding it again
starts it again.

### Dragging an element

The view renders a change off the main thread and shows it a frame or more
after the app makes it, so a shape that follows a finger through the document
trails behind it. An app that edits shapes moves a stand-in layer instead,
which follows the finger in the same frame, and lets the document catch up.

``SVGDocument/Element/takeSnapshot(scale:)`` renders an element and its
descendants into an image for the stand-in, with the frame in the coordinates
of the view where the view shows it. Hide the element while the stand-in is
shown, and change the document as the finger moves.
``SVGUIView/SVGUIView/waitUntilDisplayed()`` returns when the view has put a
rendering of the changes made until then into its layer, so that the stand-in
comes in the same Core Animation transaction as the element goes, and neither a
gap nor both of them show:

```swift
// When the drag begins.
guard let snapshot = try await shape.takeSnapshot() else { return }
shape.setAttribute("visibility", to: "hidden")
await svgView.waitUntilDisplayed()
standIn.contents = snapshot.image
standIn.frame = snapshot.frame
svgView.layer.addSublayer(standIn)

// As the finger moves.
standIn.position = position
shape.setAttribute("transform", to: "translate(\(x) \(y))")
```

A layer that an app adds to the view's layer, such as the stand-in, stays above
the document, also while the view shows the changes in layers.

The image has the element's own transform, clip path, mask, opacity and filter,
and the transforms of its ancestors, but not the opacities, clip paths, masks
and filters of its ancestors, or the other elements, so that the stand-in is
the element alone.

The finger can move while the app waits, so move the stand-in by that when it
comes. When the drag ends, show the element again, and remove the stand-in in
the same way:

```swift
shape.removeAttribute("visibility")
await svgView.waitUntilDisplayed()
standIn.removeFromSuperlayer()
```

In SwiftUI, the stand-in is an `Image` over the view, in its coordinates, that
the state of a view shows and removes. ``SVGDocument/waitUntilDisplayed()``
waits for the view that shows the document:

```swift
SVGView(document: document)
  .overlay {
    if let standIn {
      Image(decorative: standIn.image, scale: 1)
        .resizable()
        .frame(width: standIn.frame.width, height: standIn.frame.height)
        .position(x: standIn.frame.midX, y: standIn.frame.midY)
    }
  }

// When the drag ends.
shape.removeAttribute("visibility")
await document.waitUntilDisplayed()
standIn = nil
```

### Saving a document

``SVGDocument/svgData(options:)`` writes the document with every change made so far
as SVG, which an app saves to a file or shares, and which a view shows again as
it shows the document now.

```swift
// Shares the drawing as an SVG file, such as to the Files app.
ShareLink(
  item: Drawing(data: view.document.svgData()),
  preview: SharePreview("Drawing.svg"))
```

It writes the elements of the document with their attributes as written,
the style sheets of `<style>` elements, and the text of `<text>`, `<title>` and
`<desc>` elements. An element of another namespace, such as the content of a
`<foreignObject>`, keeps its namespace. What parsing left out isn't written:
comments, the document type declaration, and the attributes of other
namespaces, such as the ones that an editor adds. The values that SMIL
animations give attributes aren't written, while the animation elements are.
A reference to another file, such as the `href` of an `<image>`, is written as
it is, so a relative one refers to a file next to where the document is saved.

``SVGDocument/writeSVG(to:options:)`` writes the same to a file. The whole of the
data is never in memory, and the main actor doesn't wait for the file, so use it
for documents that can be large, such as ones with images in `data` URLs:

```swift
// Saves the drawing, which can change meanwhile.
try await view.document.writeSVG(to: url)
```

The file is replaced when the new one is complete. It stays as it is if writing
fails, or if the task is cancelled.

Chrome doesn't draw text on a basic shape, such as a `<circle>`. An app that
shares its documents can write such shapes as `<path>` elements, which every
browser draws text on:

```swift
let data = view.document.svgData(options: .textShapesAsPaths)
```

Only the shapes that text follows are written so, with their other attributes and
their children, and the document of the view keeps its shapes. Leave the option
out for the file that the app itself opens again, since the shapes are paths there
and no longer have a center or a radius to edit. Some shapes look different or
stay as they are, which
``SVGDocument/WritingOptions/textShapesAsPaths`` describes: a rule such as
`circle { fill: red }` doesn't apply to a path, percentages get the size that
they have in the view, and a shape whose geometry is animated isn't written as a
path.

### Copying and pasting elements

``SVGDocument/Element/svgData(options:)`` writes an element and its descendants as an
SVG document that renders them alone, which an app puts on the pasteboard.
``SVGDocument/Element/append(svgData:)`` and
``SVGDocument/Element/insert(svgData:before:)`` insert the elements of SVG
data into a document, which an app takes from the pasteboard:

```swift
// Copies the selected shape.
UIPasteboard.general.setData(shape.svgData(), forPasteboardType: UTType.svg.identifier)

// Pastes it into a layer, in this document or in another one.
if let data = UIPasteboard.general.data(forPasteboardType: UTType.svg.identifier) {
  let pasted = try layer.append(svgData: data)
  select(pasted)
}
```

The written document has the elements that the element references, such as
the gradient of its `fill`, its clip path or the element that a `<use>` shows,
in a `<defs>` element, so that it renders the same in another document or in
another app. Its root has the size and the view box of the root element. The
element is in the user space of its parent: the transforms of its ancestors
aren't written, nor the rules of the style sheets, which apply only where the
same rules do.

Pasting the data inserts the `<defs>` element and the element. The data can
also be SVG elements written one after another, without namespace
declarations, such as `<rect width="10" height="10"/><circle r="5"/>`. The
identifiers of the inserted elements are kept as they are, also where the
document already has them, as the DOM keeps them: a reference finds the first
element with the identifier in document order, so pasting the same element
twice renders the same, and an app that wants the copies apart changes their
`id` attributes. A `<style>` element that the data has applies its rules to the
whole document. Data that isn't well-formed XML throws
``SVGDocument/SVGDataError`` and changes nothing.

### Starting transitions

A change starts CSS transitions of the properties whose values it changes, as
the `transition` properties of the elements give. The transitions start at the
time of the change, from the values that the elements show then, and the
changes made in one turn of the run loop start them together.

```swift
// With `#box { transition: transform 1s }` and a `.moved` class that sets the
// transform, the box moves to its new place in one second.
svgView.document.element(id: "box")?.classList.add("moved")
```

Changing a value back while its transition runs reverses the transition from
where it is, and changing it to another value starts a new transition from
there, as in a browser. A change of a value that an animation changes starts
no transition.

An element that isn't rendered, because its `display` or that of an ancestor
is `none`, has no transitions: a change that hides it cancels them, and a
change that shows it again shows the new values at once. A transition of
`display` with `transition-behavior: allow-discrete` keeps the element rendered
until it ends, so that its other transitions, such as one of `opacity`, can
play before it disappears.

A view whose ``SVGUIViewConfiguration/animation`` is
``SVGUIViewConfiguration/AnimationMode/none``, or that holds its animations
because Reduce Motion is on, shows the new values at once and starts no
transitions. The transitions play on the timeline of the view, so they advance
only while the view plays. ``SVGDocument/animations`` doesn't list them.

### Controlling animations

``SVGDocument/animations`` and ``SVGDocument/Element/animations`` list the CSS
animations that the elements run, as ``SVGDocument/Animation`` values. An
animation follows the Web Animations API: it plays from the time that it
starts, and ``SVGDocument/Animation/pause()``,
``SVGDocument/Animation/play()``, ``SVGDocument/Animation/currentTime`` and
``SVGDocument/Animation/playbackRate`` change how it plays from then on.
``SVGDocument/Animation/finished()`` waits until it reaches its end.

```swift
for animation in svgView.document.animations {
  animation.pause()
}
if let spin = svgView.document.element(id: "wheel")?.animations.first {
  spin.playbackRate = 2
  spin.play()
  await spin.finished()
}
```

The animations play on the timeline of the view, so they advance only while
the view plays: ``SVGUIView/SVGUIView/pause()`` holds all of them. A view
whose ``SVGUIViewConfiguration/animation`` is
``SVGUIViewConfiguration/AnimationMode/none`` displays time zero, where the
animations don't advance, but setting an animation's
``SVGDocument/Animation/currentTime`` shows it at that time.

The list doesn't include SMIL animations, which play on the timeline of the
document.

### Beginning and ending SMIL animations

A SMIL animation whose `begin` is `indefinite`, or an event that SVGUIView
doesn't have, such as `mouseover`, never begins by itself. One that waits for a
`click` begins with a tap, as <doc:RespondingToLinks> describes. The element of an
animation, such as `<animate>`, begins it at the current time with
``SVGDocument/Element/beginElement()``, and ends it with
``SVGDocument/Element/endElement()``, as the DOM methods of the same names do.

```swift
svgView.document.element(id: "fade-in")?.beginElement()
```

A begin follows the animation's `restart` attribute: an animation with
`restart="whenNotActive"` doesn't begin again while it plays. The animations
whose `begin` or `end` refer to the animation, such as `fade-in.end`, follow
its new times. Elements that aren't animations do nothing. A view whose
``SVGUIViewConfiguration/animation`` is
``SVGUIViewConfiguration/AnimationMode/none`` displays time zero, so an
animation that it begins begins at time zero.
