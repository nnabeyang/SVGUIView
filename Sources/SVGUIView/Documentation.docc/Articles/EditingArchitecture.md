# Editing Architecture

How SVGUIView lets an app change a document and type text into it, and how a view shows the changes.

## Overview

SVGUIView is built for apps that edit SVG documents, such as an app that draws
shapes and paths, or one that adds text to a picture. Such an app opens a
document in a view, changes it as a person works, reads the shapes of its
elements to draw handles over them, finds the element under a finger, lets a
person type into its text, and saves the document as SVG again. This article
describes how the package is built for that: how the document is kept, how a
change reaches the screen, and how typing works with UIKit. Each section also
notes the reasons for its design. <doc:ChangingDocuments> shows how an app uses
the API.

### Scope

- **Changing documents:** attributes, styles and classes, the tree of
  elements, the character data of elements and the style sheets, through
  ``SVGUIView/SVGUIView/document``, an ``SVGDocument``.
- **Reading documents:** computed values, the shapes and the boxes of elements,
  the positions of characters, the lengths of paths, and the elements at a
  point of the view.
- **Showing the changes:** at the next frame, also while a finger drags a
  shape at every frame.
- **Writing documents:** the whole document, or an element with what it
  references, as SVG, and inserting SVG data into a document.
- **Typing text:** on iOS, into a `<text>` element, with the system keyboard, the
  caret, the selection, the loupe and the edit menu, with ranges of their own
  attributes, and in boxes whose lines wrap.

Scripts aren't run. `<script>` elements and event handler attributes, such as
`onclick`, are ignored, and the Swift API takes their place. The stages that a
document goes through to be rendered, and how animations change it, are in
<doc:AnimationArchitecture>.

## Document model

The document is the document tree of the rendering pipeline (see
<doc:AnimationArchitecture#Document-tree>): a persistent tree whose elements
are immutable values that don't know their parents. A change makes a new tree
that copies the path from the changed element to the root, and shares every
other subtree with the tree before it. The view reads the tree as a value, so a
rendering or a hit test that runs in the background reads the document as it
was when it started, while the app goes on changing it.

```
before:      svg            after setting the fill of b:      svg'
            /   \                                             /   \
           g     rect                                        g'    rect
          / \                                               / \
         a   b                                             a   b'
```

The API follows the DOM, so that people who know the web find their way
around, and so that the tests of web-platform-tests that change documents can
be followed: an ``SVGDocument/Element`` is a reference to an element of the
document, which stays the same element through the changes of the tree.

- An element has an identity that doesn't change, which the document gives it
  when it's parsed, created or inserted from SVG data. The references of the
  API, the render tree and the record of the changes use it.
- An element that is removed, or created and not inserted yet, is kept by the
  document outside the tree, and is read and changed as any other element. It
  can be inserted again as the same element, such as to undo its removal.
- Inserting SVG data, as pasting does, parses it into elements outside the tree
  with identities of the document, and inserts them as any other elements.
- An insertion that can't be done throws an ``SVGDocument/HierarchyError``,
  and SVG data that isn't well-formed throws an ``SVGDocument/SVGDataError``,
  without changing the document.

Design notes:

- The tree stays immutable instead of becoming a tree of mutable objects with
  locks. Each rendering would then copy the tree or wait for its locks, while
  an app that only plays a document doesn't change it at all. With a
  persistent tree, a change costs a copy of the path to the root, and a
  rendering costs nothing to read the document.
- The document and its elements are isolated to the main actor, like the view.
  Renderings and the methods that find geometry read snapshots, so they never
  wait for the main actor.
- ``SVGDocument/Element`` is a `Sendable` value that names an element of its
  document, and it's compared by that element. The element type is nested in
  the document type, so that it doesn't clash with the names used inside the
  package.
- An element that the document couldn't write as XML isn't made: setting an
  attribute whose name isn't a name of XML does nothing, since the methods
  that set attributes don't throw. ``SVGDocument/createElement(_:)`` creates an
  element of any name, and the document isn't written with one whose name isn't
  a name of XML, which keeps the method from throwing.
- The document keeps the elements that are removed until it's released, since
  an app that undoes a removal inserts the same element again. A method to let
  them go can be added when apps need it.

### Documents and views

An app can create a document and keep it, and the views come and go, as the ones
of SwiftUI do. The document keeps what a view needs to go on where another one
stopped: its styles, the time of its animations, and the files that it has read.
So showing it again parses nothing.

One view shows a document at a time, the one that entered a window last. The
view that it takes the document from goes on with a copy of what it showed, and
takes the document back when the other view leaves the window or shows another
document, such as when a sheet is dismissed.

The document is `Observable`, so that views of SwiftUI that read it are updated.
It's observed as a whole: every change updates every view that reads it.

Design notes:

- The document keeps its state itself, instead of the view giving it back when
  it stops showing the document. A view that is only released would otherwise
  take the state with it.
- One view shows a document, since the geometry of the elements, the elements at
  a point and the playback need the size and the time of a view, and two views
  would give two answers.
- Which view shows the document isn't observed. It changes while SwiftUI updates
  its views, where a change of what they read would update them again.
- Observing each element or attribute would need a record of what each view
  reads, while selectors and inherited values make an element depend on others.
  An app reads the document in small views instead.

## Applying changes

A change is visible at once to the methods that read the document, and the
view renders it at its next frame. The changes that an app makes in one turn of
the run loop are recorded together, and the next rendering applies them:

1. The view takes the new tree and the record of what changed: the elements
   whose attributes changed, the parents whose children changed, the elements
   whose character data changed, and whether the style sheets changed.
2. The styles of only the elements whose computed values the changes can
   change are computed again: the changed elements and their descendants, the
   children of a parent whose children changed when a selector of the
   structure of the tree, such as `:nth-child()`, or text needs them, and the
   following siblings and their descendants when the style sheets use sibling
   combinators. Every other element keeps its computed values. A change of
   the `<style>` elements makes the style sheets again, and every element with
   them.
3. The transitions of the values that changed start, from the values that were
   current before the first change, and the CSS animations that the changes
   give elements start at the time of the changes. An inserted element starts
   no transitions.
4. The render tree and the painting follow, as in <doc:#Showing-continuous-changes>.

Design notes:

- A change doesn't cancel the rendering in progress, unlike a new size or new
  data, which make its image of no use: the view shows that rendering, and then
  renders the latest document, skipping the changes in between. An app that
  changes the document at every frame, such as while a finger drags a shape,
  would see no rendering at all if each change cancelled the one before.
- The changes aren't replayed one by one. The new tree and the record of the
  changes are enough to find the elements to make again.
- A finer index, such as of the classes and the attributes that selectors use,
  is added only when measurements show the need.

## Showing continuous changes

A single change is rendered into one image, as a still view shows its
document. A change that follows another one within 0.3 seconds makes the
changes continuous, as an app makes them while a finger drags a shape. Until the
document doesn't change for 0.3 seconds, the view shows it in layers, as it
shows playing animations, and then it shows one image again:

- Each element whose attributes change gets a layer of its own, like an element
  whose `transform` or `opacity` an animation changes. A change of only its
  `transform` attribute moves the layer, and paints nothing again, unless a
  selector of the style sheets matches attributes.
- An element that's inserted or moved, or whose character data changes, gets a
  layer of its own too, and so do the parent whose children change and the
  element that followed a removed or moved element. The layers of the elements
  around them then paint the same elements whether they're there or not, so
  they aren't painted again, and an element whose children only change their
  order paints none of them again. At most 64 elements get layers of their own
  this way while the changes last, so that inserting an element at every frame,
  as drawing does, doesn't make layers without end.
- A rendering reuses the render nodes and the painted layers of the one before,
  except the ones of the elements that the changes made again, of the elements
  whose children changed, and of the elements that reference them, such as a
  `<use>` element or a shape painted with a gradient, or that reference an ID
  that names another element after the changes. It finds them from the
  subtrees that the changes made again, removed and inserted, and from what the
  elements of the rendering before reference, without visiting the other
  elements, unless the document has animations.

Even with layers, a rendering is shown a frame or more after the change, since
it's made off the main thread. An app that moves a shape with a finger shows a
stand-in layer that follows the finger in the same frame, and lets the
document catch up:

- ``SVGDocument/Element/takeSnapshot(scale:)`` renders the element alone for
  the stand-in. It builds the render tree of the chain from the root to the
  element only, takes the transforms of the ancestors, and leaves out their
  opacities, clip paths, masks and filters, which would paint the rest of the
  document into the element.
- ``SVGUIView/SVGUIView/waitUntilDisplayed()`` returns when the view has put a
  rendering of the changes made until then into its layer, so that the app
  shows and removes the stand-in in the same Core Animation transaction.
  ``SVGDocument/waitUntilDisplayed()`` does so for an app that has the document
  and not the view. It doesn't wait for a view that isn't in a window, which
  may never render the changes, and doesn't keep the view while it waits.

Design notes:

- Painting again only the rectangle that the changes cover, in one bitmap,
  was considered first. It still paints on the background and shows the result
  a frame or more later, so a dragged shape would still trail the finger, and
  it doesn't help a change that moves a shape over a large area. Layers make
  a moved shape cost no painting, and the stand-in removes the delay that
  remains.
- The view shows one image again when the changes end, so that a still view
  shows the pixels of a snapshot, as when its animations don't play. See
  <doc:AnimationArchitecture#Still-frames-and-snapshots>.
- The layout of what the stand-in and the document show is left to the app,
  with the two methods above, instead of a gesture of the view that moves
  elements. Editing apps differ in how they select, move and turn shapes.

## Reading shapes and finding elements

An app that edits a document draws over the view, such as the frame and the
handles of a selected shape, and finds the element under a finger. The view
reads them from the document with every change made so far, at the time that it
displays, without waiting for a rendering:

- **Geometry:** ``SVGDocument/Element/boundingBox(includingStroke:)``,
  ``SVGDocument/Element/path()`` and ``SVGDocument/Element/transformToView()``
  build the render tree and read the element's node. The boxes and the shapes
  are in the user space of the element, before its own `transform`, as the
  DOM's `getBBox()` gives them, and an element that isn't rendered, such as one
  in `<defs>`, has the geometry that it would have if it were, as SVG 2 has it.
- **Hit testing:** ``SVGDocument/element(at:tolerance:)`` and
  ``SVGDocument/elements(at:tolerance:)`` hit-test the render tree as SVG 2
  hit-tests the targets of pointer events, with `pointer-events`. The dashes,
  the caps and the joins of a stroke are hit as they paint, while the markers
  aren't. An element in the content of a `<use>` element is hit as the `<use>`
  element, and a glyph as its `<text>` or `<tspan>` element, which is what an
  app selects.
- **Text:** ``SVGDocument/Element/textLayout()`` reads the positions of the
  characters. See <doc:#Characters-and-positions>.
- **Lengths:** ``SVGDocument/Element/totalLength()`` and
  ``SVGDocument/Element/point(atLength:)`` measure a path as text on a path and
  motion along a path measure it, so that the three agree.
- **Text on a shape:** ``SVGDocument/Element/textPathPoint(at:)`` and
  ``SVGDocument/Element/textPathPosition(closestTo:sideTolerance:)`` measure the
  path that the rendering lays the text out along, with the `transform` of the
  shape, and from its end on the right side. The points are in the user space of
  the text, and the lengths are parts of the whole, so an app doesn't convert
  them. At a corner, the side of a point is the one of the direction between the
  directions of the two lines.

Design notes:

- The methods that build a render tree are `async`, and build it off the main
  actor, as a rendering does. The ones that only need the computed values of
  the document, such as ``SVGDocument/Element/computedStyle`` and the lengths,
  return at once.
- The view keeps the tree that it hit-tests until the document, its size, its
  content mode or the time changes, so that a finger that moves over the view
  hit-tests the same tree. After a change, it reuses the nodes of the elements
  that the change didn't make again, as a rendering does.
- ``SVGDocument/elements(at:tolerance:)`` leaves out the ancestors of the
  elements, such as the root `svg` element, which would be at every point.
  ``SVGDocument/Element/parent`` finds them.
- Where the specifications leave the geometry or the hit testing open, it
  follows the browsers. See <doc:FollowingSpecifications>.

## Writing documents

``SVGDocument/svgData(options:)`` writes the tree as SVG, and
``SVGDocument/Element/svgData(options:)`` writes an element as a document of its
own. ``SVGDocument/writeSVG(to:options:)`` and
``SVGDocument/Element/writeSVG(to:options:)`` write the same to a file.

- What's written is what rendering uses, and the namespaces: the elements with
  their attributes as written, in the order of their names, the style sheets,
  and the text of `<text>`, `<title>` and `<desc>` elements. What parsing leaves
  out, such as comments and the attributes of other namespaces, isn't written.
- `xlink:href` is written as `xlink:href`, with its namespace declared, and
  `href` as `href`, so that reading the written data gives the same document.
- An element is written with the elements that it references, such as the
  gradient of its fill or the content of a `<use>`, in a `<defs>` element,
  so that it renders the same in another document. The identifiers stay as
  they are, as the DOM keeps them.
- With ``SVGDocument/WritingOptions/textShapesAsPaths``, the basic shapes that
  text follows are written as `<path>` elements, for Chrome. The path data is
  the one that the text is laid out along, from the values without animations.

Design notes:

- The same code writes the data and the file, as UTF-8 into a buffer. The buffer
  is the data, or goes to the file each time that it's full, so the size of the
  document doesn't matter to the memory that writing a file takes.
- The tree is a value, so a file is written off the main actor from the tree at
  the time of the call, while the document changes.
- A written document, read again, renders as the document that was written.
  This was checked by writing every document of the test suite, reading it
  again and comparing the renderings, and the tests of the package check the
  cases that need care, such as escaping, namespaces and the names of
  attributes.

## Text editing

A person types into a `<text>` element of the document as into a text field.
``SVGUIView/SVGUIView/beginTextEditing(of:selecting:)`` begins it, and a tap
outside the text, ``SVGUIView/SVGUIView/endTextEditing()``, new data, or a
change that leaves the text in a form that can't be edited ends it. Removing the
text, or an element around it, ends it once the changes of that turn of the run
loop are made, so that an app can take the text out and put it back elsewhere
in the document while a person edits it. The text stays an element of the
document all along: each typed character changes the document, and the view
renders it as it renders other changes.

### Text input

The view itself adopts `UITextInput`, and adds a `UITextInteraction` and a
`UITextSelectionDisplayInteraction`, so that the system shows the keyboard, the
caret, the selection with its handles, the loupe and the edit menu, as it does
for a text view. The state of the editing, such as the element, its text, the
selection and the marked characters, is kept in one session object while the
editing lasts, and is gone when it ends.

```
keyboard ─▶ UITextInput (SVGUIView) ─▶ styled text ─▶ document ─▶ rendering
                    ▲                                     │
                    └──── layout of the characters ◀──────┘
```

- The text is read from the document as an ``SVGStyledText``, the characters
  and the attributes of their runs, and each change writes it back into the
  element.
- The view answers the geometry that `UITextInput` asks for, such as the
  rectangle of the caret, from the layout of the characters, which it finds on
  the main actor, since `UITextInput` asks synchronously.
- Beginning the editing is `async`, since the caret needs the transform from
  the text to the view, which is found as other geometry is.

Design notes:

- The view does the editing, instead of giving an app the geometry to adopt
  `UITextInput` itself. Every app would otherwise build the marked text, the
  selection with its handles, the loupe and the edit menu again. A text view
  that an app lays over the document doesn't do either, since it lays out text
  with UIKit, not as SVG does. With the view itself, what a person types is the
  document, laid out as SVG lays it out and turned and scaled as the text is.
- The view activates its selection display when it becomes the first
  responder, as Apple's "Adopting system selection UI in custom text views"
  describes for custom text views.
- In SwiftUI, an ``SVGTextEditing`` has the state of the editing in place of the
  delegate and the methods of the view, and the view that it wraps still does
  the editing. Its ranges are offsets of characters and its frames are
  `CGRect` values, without types of UIKit, so that the same API can work where
  there is no UIKit. `TextSelection` of SwiftUI doesn't tell which characters
  the keyboard composes, so it isn't used.

### Characters and positions

The characters of the text are the ones after its white space is processed, and
each `Character` of Swift is one, so an emoji is one character. A position is
the number of characters before it, which makes the positions of the editing
and of ``SVGDocument/TextLayout`` the same.

- The caret between the characters of a ligature divides the ligature evenly.
- The caret and the rectangles of the selection reach from the ascent to the
  descent of the fonts of the line, as in a text view. The cells of the
  characters, which ``SVGDocument/CharacterGeometry/extent`` and the bounding
  box of the text use, also include the leading of the fonts, which some fonts,
  such as the Japanese fonts of the system, have a lot of.
- The caret of an empty line is placed from the nearest line with characters,
  `1.2em` apart, as the lines are written.

### Marked text

Characters that the keyboard composes, such as Japanese before it's converted,
are marked. They're written into the document, underlined by a layer of the
view, until the person commits them.

- While the keyboard marks characters, it sets the selection in them itself,
  so the view doesn't tell it that the selection changes.
- UIKit deactivates the selection display of a view that adds its own text
  interaction when the keyboard begins or ends marking characters, which hides
  the caret, and the display keeps the selection of when the marking began. The
  view activates the display again after each change of the marked characters,
  which shows the caret and reads the selection again.
- The delegate hears of the change of the text once, when the marked
  characters are committed, so that an app registers one undo for a converted
  word. Until then, it hears of each change of the marked characters with
  ``SVGUIViewTextEditingDelegate/svgView(_:didChangeMarkedTextOf:)``, so that
  what an app shows with the text, such as a frame around it, follows the
  characters while they're composed. It hears of their end the same way when
  they leave the text as it was before them, such as when the person deletes
  them, since there's no change to undo then.
- The view calls one of the two methods for each change that a person makes, so
  that an app doesn't update twice for one change.
- The view calls the delegate after it has updated the document, its own state,
  the display and the keyboard, and uses none of that state afterwards, since
  the app can change the document or end the editing in the method. Otherwise,
  an app that ended the editing there would hear of the same change again, and
  register it for undo twice.

### Telling the keyboard

The keyboard is told of the changes of the text that it doesn't make itself, and
of the changes of the selection, but not of a new place of the text or a new
width of its lines:

- Cutting, pasting, and other text or attributes that an app sets with
  ``SVGDocument/Element/setStyledText(_:selecting:)`` change the text without
  the keyboard, so the view tells it that the text changes, and ends the
  marking of characters. Text with the same characters and attributes as the
  edited text is handled as a new width is, below, and a selection that the
  app gives with it is set as `selectedTextRange` sets it.
- Except while the keyboard marks characters, the view tells it that the
  selection changes when a person types, cuts or pastes, and when the view
  moves the selection itself, as Select All and a handle that the view drags
  do. It also tells it when the attributes of a range change.
- Except while the keyboard marks characters, the view also tells the keyboard
  when the selection is set with `selectedTextRange`, as the text interaction
  sets it when a person taps or selects a word, before and after it changes, as
  a text view tells the keyboard. The keyboard settles what it offers for the
  selection before then, such as an autocorrection of the word at the caret.
  Without that, it would apply the autocorrection later, such as when the person
  touches a button that changes the attributes of the selection, to the selected
  word instead. The keyboard replaces the characters while it's told, before the
  view sets the new selection, so the view moves the new selection with the
  characters that it replaces.
- When only the place of the text in the view changes, such as when the view
  changes its size or the person turns the device, the view updates the
  display, and doesn't tell the keyboard that the selection changed. The
  keyboard accepts the correction that it offers, and collapses the selection,
  when it hears that.
- Changing only the width that the lines wrap in, with
  ``SVGDocument/Element/inlineSize``, keeps the text, the selection and the
  marked characters, so it's handled the same way: the person goes on composing
  the characters while the lines wrap again.
- An app can change the document while a person types, such as the font size of
  the text, or the shape that it's on. Each change makes the view find the
  characters again, and the changes of one turn of the run loop place the caret,
  the selection and the line under the marked characters once. The keyboard isn't
  told. The view places them itself after a change that the typing makes.
- The transform from the text to the view is found off the main actor. Each
  request has a number, so that a request that began before a change of the
  size, and ended after it, doesn't put back the transform before it.

### Turned text

A text whose transform turns it, such as one that a person turned with two
fingers, is edited as it's shown:

- `UITextInput` gives the caret and the selection as rectangles with
  transforms. UIKit turns the caret about the origin of the view, while the
  loupe is placed by the rectangle alone, so each rectangle is the upright one
  at the center of the turned one, and its transform turns it about its center.
- The caret is a view of the class of the standard caret, which turns its bar
  by the angle of the text. While a person drags the caret, UIKit makes a copy
  of the caret's view, of the same class, and gives it the rectangle without
  the transform, so the bar turns in the view, and the rectangle of the caret
  has no transform.
- The text interaction finds the handles of a turned text where they would be
  without the angle, so the view drags them itself with a pan gesture, and
  shows the loupe with `UITextLoupeSession`. It also drags the knob of a handle
  that sticks out of the lines, which the interaction doesn't find.
- The text interaction shows its edit menu when a person lets go of a handle
  that it drags, but it can't be asked to show it from a handle that the view
  drags. The view shows the edit menu itself with a `UIEditMenuInteraction`
  around the selection. The menu has the actions that the view can perform,
  such as Cut, Copy and Format, and Look Up, Translate and Share, which UIKit
  suggests, and the text input can change it with
  `editMenu(for:suggestedActions:)`, as for the menu of the text interaction.
  It doesn't have AutoFill and Search Web, which the text interaction adds
  itself.
- A press on the caret a little longer than a tap begins the loupe of the text
  interaction, which drags the caret. A text view shows the edit menu when the
  person lets go without moving the caret, as for a tap on the caret, but the
  text interaction doesn't. The view shows the same menu as for a handle, at
  the caret then. The loupe is the long press among the gestures of the
  interaction.
- A tap is outside the text when it's outside the rectangle along the angle of
  the text around its caret and its lines, so that a tap away from a turned
  text ends the editing at any scale of the view. A tap near the caret or a
  handle of the selection, as near as a finger holds a handle, isn't outside
  the text: a finger that taps the caret at the end of a line can touch just
  outside the line, and the tap shows the edit menu, as on a text view.

### Text on a path

The characters of a text in a `<textPath>` each have an angle of their own, so
the view finds the angle at each character instead of one for the text:

- The caret has the angle of the character after it. Its view finds the angle
  each time that the selection or the layout changes, and so does the copy that
  UIKit makes while a person drags the caret.
- The selection is a rectangle for each character, which UIKit draws with its
  transform, and one for characters next to each other where the path is
  straight. The characters of a ligature have one rectangle.
- A tap is in the text when it's in the cell of a character, or between two of
  them, so that a tap in the middle of a circle that the text goes around ends
  the editing.
- The view drags the handles of the selection, as it does on a turned text.
- The characters past the ends of the path aren't drawn, and have no place. The
  caret there stands after the last character before it that's drawn, or before
  the first one after it.
- An empty text has no character to stand at. The view measures a character in a
  copy of the document that it doesn't show, so that the caret stands where the
  first character goes, with the `startOffset`, the `side`, the `pathLength`
  and the `text-anchor` of the text. A `<textPath>` without a path has no such
  place, so its editing doesn't begin.

The editing keeps the spaces of the text, so the white space around the
`<textPath>`, and the white space in it that the rendering collapses, is left out
when the editing begins. Otherwise, the characters would move along the path.

### How typed text is written

The editing writes the text in one form, which every renderer draws:

```xml
<text x="10" y="40" xml:space="preserve">
  <tspan x="10" dy="0">Hello, <tspan font-weight="bold">world</tspan></tspan>
  <tspan x="10" dy="1.2em">A second line</tspan>
</text>
```

- A line of one run is character data of the `<text>`. A range with attributes
  of its own is a `<tspan>` of a run, without position attributes, so that the
  lines place the characters in every renderer.
- More than one line is written as `<tspan>` elements of lines, each with `x`
  and `dy="1.2em"`, or `y` and `dx` in vertical text, as other editors write
  them, since SVG 1.1 renderers and browsers don't break lines at line feeds.
- `xml:space="preserve"` keeps the spaces that a person types. With it, the
  character data between the lines would be rendered, so the editing writes
  none there, and writes the text in this form when the editing begins.
- An element that's already in the form is kept, so that typing a character
  changes the character data of one element, and the view paints only that
  element again.

A text on a path is one line, which is written into its `<textPath>` with a
space in place of each line feed. A path has no second line, and SVG renders a
line feed there as a space.

Other text, such as text with spans that move their characters, isn't edited:
``SVGUIView/SVGUIView/beginTextEditing(of:selecting:)`` returns `false`, and
the app can show it as it is.

### Formatting ranges

``SVGStyledText`` is the characters of the text and the attributes of their
runs, which are the attributes of the `<tspan>` elements of the runs.

- Typed characters take the attributes that are set for typing, or else the
  ones of the first character of the selection that they replace, of the
  character before them in their line, or, at the start of a line, of the
  character after them.
- Bold and italic toggle as the text looks: where the text that the
  characters inherit from is bold, turning bold off sets `font-weight` to
  `normal` on the runs, and elsewhere turning it on sets `bold`.
- Underline toggles the `text-decoration` of the runs. The lines of
  `text-decoration` aren't inherited but propagated, so a run can't remove an
  underline that the text or an element around it declares, even with
  `none`. In such text, the edit menu and ⌘U don't offer the toggle, and it
  does nothing.
- The edit menu and the keys of a keyboard, such as ⌘B, toggle them only with
  ``SVGUIView/SVGUIView/allowsEditingTextAttributes``, which is `false` by
  default, as `allowsEditingTextAttributes` is in a text view. An app can
  always set the attributes with ``SVGUIView/SVGUIView/setTextAttribute(_:to:in:)``.

### Wrapping boxes

A text with an ``SVGDocument/Element/inlineSize`` wraps its paragraphs into
lines of that width as a person types. Browsers don't wrap text by
`inline-size`, and SVGUIView doesn't either, so the editing writes the lines
that it wraps into: each paragraph is a `<tspan>` without position attributes,
and its lines are `<tspan>` elements in it, each with `x` and `dy`.

- The lines break where Unicode allows a line break, and a word wider than the
  width breaks between its characters, as in the boxes of other editing apps.
- The characters are measured with the layout of the text in the view, so a
  text that no view shows keeps each paragraph as one line. They're measured
  in a copy of the document that the view doesn't show, so a character that
  a person types changes the document once, and the elements of the lines are
  kept while a paragraph wraps into as many lines as before.
- The text that the view edits, and the text that the delegate gives, have a
  line feed between the paragraphs, and none where a paragraph wraps, so that
  undoing a change wraps the paragraphs again.

### Undo

The view doesn't register changes with an undo manager. The
``SVGUIViewTextEditingDelegate`` hears each change of the text, other than of
the marked characters until they're committed, with the
``SVGStyledText`` and the selection before it, and the app registers the undo,
which ``SVGDocument/Element/setStyledText(_:selecting:)`` does. In SwiftUI, the
action of the `onSVGTextChange(_:)` modifier of `SVGView` gets the same as an
``SVGTextChange``. The undo selects the characters that it puts back, as a text
view does, since the selection of the view has moved with the change when the
app hears of it. The selection of the marked characters that are committed is
the one before they began, as the text is. The app owns its undo stack, with
the changes of its shapes and of the widths of its boxes, so that one stack
undoes them in the order a person made them.

## Concurrency

The document, its elements, the editing and the delegate are on the main actor,
like the view. What takes time runs in the background on values that the main
actor passed it, as <doc:AnimationArchitecture#Concurrency> describes for
rendering:

- A rendering, a hit test and the geometry of an element read the tree and the
  computed values as `Sendable` values, so the app goes on changing the
  document while they run.
- Each result carries the state it was found for, such as the document, the
  size and the time, and a result for a state that has changed since is
  dropped.
- Only the layout of the text that is edited is found on the main actor, since
  `UITextInput` asks for it synchronously.
- Beginning the editing awaits the transform of the text, so the view checks
  that the editing is still the same one after each wait.

## Testing and evaluation

- **Changes against written documents:** A changed document must render as the
  document written with the change and read again. The tests make each kind
  of change, before and after the first rendering of a document, and compare
  the renderings and the styles, so that what the view shows doesn't depend on how the document
  got there. Text that a person types is checked the same way.
- **Reuse against a whole rendering:** The elements that a change makes again,
  and the render nodes and the layers that a rendering reuses, are compared
  with the ones that a rendering of the whole tree finds. The layers of
  continuous changes are compared with a snapshot of the document, and the
  tests count the layers that each kind of change paints again.
- **Writing and reading:** The written data is parsed again and compared, also
  for escaped characters, namespaces and the names that can't be written.
- **Hit testing and geometry:** The elements at points and the geometry of
  elements are checked for each kind of element and of `pointer-events`, and the
  reused tree against a new one.
- **Typing:** The tests drive the view through `UITextInput`, as the keyboard
  does: typing, line feeds, marked text, the selection, turned text, the
  handles, the edit menu, the attributes of runs and wrapping.
- **Performance:** The changes of the document are recorded as "Changes"
  signpost intervals with the renderings (see
  <doc:AnimationArchitecture#Smooth-playback>), and benchmarks change documents
  of many elements at every frame. The demos of the test app, such as dragging
  a shape, drawing and sharing, and typing text, are used to check how the
  editing feels on a device.
