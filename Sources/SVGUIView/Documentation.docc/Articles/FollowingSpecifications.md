# How SVGUIView Follows the Specifications

Learn which specifications SVGUIView renders documents by, how it decides what they leave open, and what it doesn't support.

## Overview

SVGUIView renders SVG documents as the specifications describe them, so that a
document looks the way it does in a browser. It follows:

- SVG 2, and SVG 1.1 where SVG 2 doesn't describe a feature.
- The CSS specifications that SVG uses, such as CSS Values and Units 4, CSS
  Color 4 and 5, CSS Transforms, CSS Masking, CSS Animations and Transitions,
  and CSS Custom Properties.
- Filter Effects 1.
- The SMIL animation elements of SVG: `<animate>`, `<set>`,
  `<animateTransform>` and `<animateMotion>`.

### Deciding what the specifications leave open

Some behaviors aren't described by the specifications, are left to the user
agent, or are described in a way that the specifications and browsers disagree
about. SVGUIView decides each of them by the first of these rules that
applies:

1. **The text of the specifications.** When a normative statement, a
   definition or a grammar decides the behavior, SVGUIView follows it, even
   where some browsers differ.
2. **The intent of the tests.** The pass conditions of the W3C SVG 1.1 tests
   and the expectations of the reference tests of web-platform-tests decide
   the behavior, unless no browser meets them.
3. **The majority of browsers.** The behavior of at least two of Chrome,
   Firefox and Safari decides it. This includes what the specifications leave
   to the user agent.
4. **resvg.** When browsers disagree, or their behavior can't be checked, the
   rendering of [resvg](https://github.com/linebender/resvg), an SVG renderer
   with a large test suite, decides it.
5. **The limits of the implementation.** When Core Graphics or Core Text can't
   render the behavior that the rules above decide, or rendering it would be
   too slow, SVGUIView renders the closest behavior it can.

Features that the specifications mark as tentative, and features that no
browser implements, aren't supported.

### Invalid values

SVGUIView treats invalid values as the specifications do:

- An invalid declaration in a style sheet or a `style` attribute is ignored,
  and the property keeps the value of the cascade without it.
- An invalid presentation attribute is ignored. A negative `r`, `width` or
  `height` attribute is an error of the element, which isn't rendered, and a
  negative `rx` or `ry` attribute is `auto`.
- A negative `markerWidth` or `markerHeight` of a marker, or a negative `r` or
  `fr` of a radial gradient, is the initial value of the attribute, and not
  the value of a gradient that the `href` attribute refers to.
- A math function such as `calc()` whose value is out of the range of the
  property is clamped to the range: `width: calc(-10px)` is a width of 0. A
  math function without white space around `+` or `-`, such as
  `calc(10%+10px)`, is invalid.
- A custom property that refers to itself through `var()` is invalid, and a
  `var()` of it takes its fallback.

### The size of a document

A view sizes a document as browsers size an SVG image in an `<img>` element
without a size. This size is the intrinsic content size of the view, the frame
that ``SVGUIView/SVGUIView/init(data:)`` and
``SVGUIView/SVGUIView/init(contentsOf:)`` give the view, and the size that
`SVGView` takes where SwiftUI proposes none:

- The `width` and `height` of the root element are its size where they're
  absolute lengths, such as `width="24"`.
- A missing one takes the other one and the ratio of the view box.
- Without them, the document fits the ratio of its view box in 300 × 150
  points, the default size of an image in CSS. A document with only
  `viewBox="0 0 24 24"` is 150 × 150 points, and one without a view box is
  300 × 150 points.
- Percentages and viewport units, such as `width="100%"`, aren't sizes, since
  they're relative to the view.

In a view of another size, the percentages and the viewport units of the
document are relative to the view, and the content mode of the view places
the document in it.

An app places the view as a web page places an image, so the view sizes the
document as SVG 2 sizes SVG in CSS, which it lets other hosts adapt: the
`width` and `height` of the root element and the ratio of its view box give
the size, and the ratio is kept. A browser that opens a document on its own
sizes it differently, since the document fills the window there: a missing
`width` or `height` is 100% of the window, and the view box is centered in it.
A document with only `width="200"` and `viewBox="0 0 100 50"` is 200 × 100
points in a view, and as tall as the window in a browser.

### Features that SVGUIView doesn't support

These features aren't supported, and documents that use them are rendered
without them:

- Scripts and the DOM. An app reads and changes the document with
  ``SVGDocument`` instead. See <doc:ChangingDocuments>.
- User interaction and events, such as `:hover` and SMIL begin times that wait
  for `mouseover` or a key. Taps on links and for `click` work, as
  <doc:RespondingToLinks> describes. An app begins and ends the other
  animations with
  ``SVGDocument/Element/beginElement()`` and
  ``SVGDocument/Element/endElement()``.
- SVG fonts.
- The `<tref>` element, which SVG 2 removed.
- `enable-background`, and the `BackgroundImage` and `BackgroundAlpha` inputs
  of filter primitives, which are empty.
- The `FillPaint` and `StrokePaint` inputs of filter primitives.
- SVG Tiny 1.2.
- HTML inside `<foreignObject>`.
- Wrapping text by `inline-size`. SVG 2 defines it, but no browser renders it.
  A text that a person types into with ``SVGDocument/Element/inlineSize`` has
  the lines that it wraps into written as `<tspan>` elements, which every
  renderer draws. SVG 2 ignores the positions of the characters of text that
  wraps, so a renderer that wraps it ignores the positions of the lines and
  wraps the text itself.
- `text-decoration-color` and `text-underline-offset` on the lines of text,
  as browsers don't render them on the text of SVG either. The lines are
  painted with the fill and the stroke of the element that declares them, as
  SVG 2 defines, where the font puts them. Their computed values are read, as
  ``SVGDocument/ComputedStyle/property(_:)`` gives them.
- Compositing in the color space of `color-interpolation`. SVG 2 says that
  the property also chooses the space that graphics elements are composited
  in, but no browser composites in another space than sRGB, so SVGUIView
  composites in sRGB too. The property chooses the space that gradients are
  interpolated in, and the space of the luminance of masks. Its values of
  `<color-interpolation-method>`, such as `in oklab`, which a later draft of
  SVG 2 adds and no browser reads, are invalid.
- The network, unless ``ExternalResources/allowingNetwork()`` allows it. By
  default, only `data:` URLs, references within the document, and the files
  that ``ExternalResources`` allows are loaded. `http` URLs are never read.

### Where rendering differs from browsers

Because of the limits of Core Graphics and Core Text, a few features are
rendered in a way that differs from browsers:

- `unicode-bidi: isolate` and `plaintext` are rendered as `embed`, and
  `isolate-override` as `bidi-override`.
- Vertical text uses vertical glyph forms only for East Asian characters, so
  Latin letters set upright aren't turned by the vertical forms of the font.
- Color emoji inside a `<clipPath>` don't clip, since their glyphs have no
  outlines.
- The dots, the dashes and the wave of `text-decoration-style`, whose sizes CSS
  leaves to user agents, are in proportion to the thickness of the line, close
  to the ones of Chrome.
- A SMIL animation of `text-decoration` changes only its lines, and the style
  and the thickness stay as the element declares them.
- `image-rendering: crisp-edges` scales images by their nearest pixels, as
  `pixelated` does.
- SMIL animations of the basic shapes of `clip-path` change discretely. CSS
  animations and transitions interpolate them.
- An interpolation of lengths in different units keeps up to three units, and
  changes discretely beyond them. A `min()`, `max()` or `clamp()` of lengths in
  different units changes discretely too.
- The value that `var()` substitutes is invalid when it's longer than 64 KiB.
- A missing component of the color of a nested `color-mix()` is 0 in the
  outer one.
- A CSS animation from a rule that matches only the copy of an element that a
  `<use>` element makes doesn't run.
- A style sheet in another file whose media queries have conditions, such as
  `@import url(a.css) screen and (min-width: 600px)`, doesn't apply. One
  without media queries, or for `all` or `screen`, applies.
- The `unicode-range` of an `@font-face` rule isn't read, so its font applies
  to every character. A length in `ex`, `ch`, `ic` or `lh` is measured with
  the fonts of the system, without the fonts of `@font-face` rules.
- A document in another file that a `<use>` element shows is shown without
  its animations, at time zero.
- A marker can be an element of the SVG document of a `data:` URL, such as
  `marker-start="url(data:image/svg+xml;base64,…#m)"`, which reads no other
  files. A marker of another file, and a paint server, a clip path, a mask or
  a filter of another document, aren't drawn.
- `vector-effect: non-scaling-stroke` strokes a shape as wide as its
  `stroke-width` in the coordinates of the view, whatever the transforms are,
  the ones of the view box of the root element and of the content mode of the
  view included. In the content of a clip path, a mask or a pattern, whose
  coordinates aren't placed in the view, it strokes the shape as any other
  stroke is.
- The animations of an SVG image run on the timeline of the document that
  shows it, from the time that the document is loaded, while a browser runs
  them on a timeline of the image, from the time that it loads the image. They
  differ for an image that a change of the document adds later.

SVGUIView follows the text of the specifications in a few places where some
browsers don't:

- `<textPath>` bends glyphs with `method="stretch"`, and follows the path
  backward with `side="right"`.
- Text on a closed shape, such as a circle, goes around the shape once and
  over the point where the shape starts. Browsers cut the text off there, so
  for them, `startOffset` places the text away from that point.
- `glyph-orientation-vertical="0"` sets the characters of vertical text
  upright.
- The central baseline of vertical text is at its `x` also with
  `text-orientation: sideways` and with the `sideways-rl` and `sideways-lr`
  values of `writing-mode`, as CSS Inline 3 places the glyphs of SVG text.
  Chrome and Firefox place the alphabetic baseline there.
- Text with `writing-mode: sideways-lr` starts at its `y` and goes up. Of the
  browsers, only Chrome draws it so.
- Selectors match the copies that `<use>` elements make within their own tree.
- `context-fill` and `context-stroke` paint with the fill and the stroke of
  the shape that references a marker, for the content of the marker, and of
  the `<use>` element that shows an element, for its copy. A gradient or a
  pattern paints in the user space and the bounding box of that shape or
  `<use>` element, so that it continues across them, and an element that
  isn't in a marker or a `<use>` element paints nothing with them. The
  opacity and the `currentcolor` are the ones of the element that's painted.
- The copy of an element of another file that a `<use>` element shows is
  styled by the style sheets of that file, and not of the document of the
  `<use>` element.
- The attributes that take a length, such as the `x1` of a `<line>` element or
  a gradient, the `width` of a pattern, and each length of the `x` of a text,
  take math functions, such as `x1="calc(30% + 10px)"`, as SVG 2 defines them
  with the types of CSS. Chrome reads them too, except in the lists of a text,
  while Safari and Firefox read them only in attributes that are properties.
- Selectors don't see the values that SMIL animations give attributes, except
  that class selectors see the class that an animation of `class` gives. A
  SMIL animation of the `style` attribute changes nothing.
- A bitmap image, such as a photo, is drawn in the orientation that its EXIF
  metadata gives, as `image-orientation: from-image`, the initial value,
  describes. With `image-orientation: none`, it's drawn as its pixels are
  stored, in the size of those pixels, even where its metadata turns it by 90
  degrees. The legacy values of an angle and `flip` aren't accepted, as no
  browser accepts them, and a `<feImage>` always draws its image in the
  orientation of its metadata, as Chrome and Firefox do.
- A `path()` of `clip-path` whose path data draws nothing, such as
  `path("M 0 0")`, is invalid, as CSS Shapes 1 says, so the element isn't
  clipped. Browsers clip the element to the empty path, which hides it.
- A computed value of a color keeps the channels of sRGB that the color is
  drawn with, and converts its components back from them, so a component
  whose size is under the errors of the conversions is 0, as Safari writes
  it. Chrome and Firefox write such a component with its digits.
- CSS animations and transitions interpolate two colors in sRGB when both are
  hex colors, named colors, `currentcolor`, or colors of `rgb()`, `hsl()` or
  `hwb()` without missing components, and in Oklab otherwise, as CSS Color 4
  says. A missing component, such as in `rgb(none 0 0)`, takes the value of
  the analogous component of the other color, such as the lightness of `lab()`
  for the lightness of Oklab. Safari and Firefox interpolate `rgb(none 0 0)`
  in sRGB, Safari interpolates `currentcolor` in the space of its color, and
  Chrome doesn't carry missing components forward to another space.
- A `<feTile>` places each tile where Filter Effects 1 places it, at the pixel
  nearest to its corner, so that tiles whose size is a fraction of pixels stay
  in their places, and are a pixel wider or narrower than one another. Browsers
  repeat such tiles every whole number of pixels, which moves the tiles further
  from their places one after another.
- The glyphs of a font without an italic or oblique face are slanted for
  `font-style`: by the angle of `oblique`, such as 30 degrees or 5 degrees to
  the left, and by 14 degrees without an angle and for `italic`, as CSS Fonts 4
  says and Firefox draws them. Chrome and Safari slant them by 14 degrees for
  every angle from 14 degrees, and leave them upright for the angles under it.
  The right side of a glyph that stands upright in vertical text moves down
  about its center, as in Firefox, while Chrome and Safari slant it as in
  horizontal text. With `font-synthesis-style: oblique-only`, `italic` slants
  nothing, as in Firefox, while Chrome and Safari slant it.
- `font-style: oblique` uses the italic face of a font that has one, at any
  angle to the right, as Chrome and Firefox do, though CSS Fonts 4 slants the
  upright face by the angle. At an angle to the left, the upright face is
  slanted, as CSS Fonts 4 says, while Chrome and Firefox use the italic face,
  and Safari slants the upright face to the right.
- The glyphs of a font without a bold face are made bold for a weight of 600 or
  more, by an amount that CSS leaves to user agents. They grow on every side,
  as in Chrome, and keep their advances. Firefox and Safari make them bold to
  the right only, and move the next glyphs a little.
- `font-stretch` can be written `font-width` in style sheets, as CSS Fonts 4
  names it, but not as an attribute. Chrome reads only `font-stretch`. The
  values `narrower` and `wider` of SVG 1.1 aren't valid, as in browsers.
- `::first-letter` applies to `<text>`, as SVG 2 requires. Firefox draws it too,
  while Chrome and Safari don't draw it in SVG text. The properties of fonts,
  `color`, the fill and the stroke, `opacity`, `text-decoration`, the spacings
  and the baselines apply to it, and other properties are ignored. As CSS
  Pseudo-Elements 4 says, text with only punctuation has no first letter, where
  Firefox takes the punctuation. When the first letter and the punctuation
  around it are in different elements, all of them are styled, where Firefox
  styles only the ones in the first element.
  `dominant-baseline` and `alignment-baseline` move the first letter, and a
  gradient paints only the first letter, as in a `<tspan>` around it. Firefox
  ignores the baselines, and paints the rest of the text with the gradient too.
- `font-size-adjust` gives each font of a text its own size, as CSS Fonts 5
  says, so Japanese in a text of Helvetica has the x-height of the Latin
  letters, as in Chrome and Firefox. Safari scales every font of the text by the
  factor of the first one. With the value `0`, the text isn't drawn, and `ex`
  is 0, as in Firefox and Safari. In Chrome, `ex` isn't 0. The property is an
  attribute too, as in SVG 2, Firefox and Safari. Chrome reads it only in style
  sheets and `style`.
- A variable font of an `@font-face` rule is drawn at the weight, the width and
  the angle of the text, as near as the rule and the font have them. If the
  rule says that the font is `oblique` or `normal`, `italic` text is slanted,
  and doesn't use the font's `ital` axis. Where a font has axes for both,
  `italic` and `oblique` text differ, as in Firefox and Safari, while Chrome
  draws both of them like the one that it draws first.
- `font-variation-settings` sets the axes of a variable font after its weight, its
  width and its angle, and after the descriptor `font-variation-settings` of its
  `@font-face` rule, as CSS Fonts 4 says and Chrome and Firefox do. Safari doesn't
  read the descriptor. The settings don't change whether bold or oblique glyphs are
  synthesized, as in browsers. The descriptor `font-named-instance` isn't read, as
  in browsers.
- `size-adjust` scales the glyphs of the font of an `@font-face` rule and all of
  its metrics, such as `ex` and its underline, as CSS Fonts 5 says. Chrome and
  Safari don't move the underline. With a number in `font-size-adjust`, it has
  no effect, and with `from-font`, the text is as large as without
  `font-size-adjust`, as in Firefox and Safari. With `0%`, the text isn't drawn.
- Small capitals of `font-variant-caps` that a font doesn't have are its capital
  letters at 0.7 times the size, as in Chrome and Safari. Firefox draws them at
  0.8 times. Digits and punctuation keep their size, as CSS Fonts 4 says and
  Firefox draws them, while Chrome and Safari make them smaller for
  `all-small-caps`. `unicase` makes only the capital letters smaller.
- `font-variant-position` changes only the glyphs of a font that has
  superscripts or subscripts, as in Chrome and Safari, though CSS Fonts 4
  synthesizes them for the other fonts, as Firefox does. The value `position` of
  `font-synthesis` is read and has no effect.
- `font-kerning: normal` sets Japanese text with the proportional forms of its
  font, as CSS Fonts 4 says and Firefox does, while Chrome and Safari keep every
  character as wide as the others. The initial value, `auto`, keeps them so too.
- Ligatures aren't used in text with `letter-spacing`, as in browsers, unless
  `font-feature-settings` turns them on, as CSS Fonts 4 says and Firefox and
  Safari do. Chrome doesn't use them even then.
- Path data is drawn up to its first error, as SVG 2 says. A comma before the
  next command, such as in `M0 0 H10, V10`, is an error in its grammar, so the
  path ends at the comma, as in Firefox. Chrome and Safari go on after it.
- An additive or by SMIL animation of path data, in `d` or the `path` of a
  `<textPath>`, whose commands don't have the same structure as the path data
  under it has no effect, as SVG 2 says, so the element keeps the path data
  under the animation, as Chrome draws it. Firefox draws the path data of an
  additive animation, and Safari draws no path.
- SMIL animations don't add dashes in `stroke-dasharray`, as SVG 2 says that
  its values aren't additive: an additive animation replaces the dashes under
  it, and a by animation has no effect, as in Firefox. Chrome and Safari add
  the dashes one by one.

A view pauses its animations while it isn't on the screen, and resumes them
where they stopped. To keep them in step with the clock, seek to the time with
``SVGUIView/SVGUIView/seek(to:)`` when the view appears.

### Features that SVGUIView doesn't support yet

These features are planned, but not supported yet:

- Math functions other than `calc()`, `min()`, `max()` and `clamp()`, such as
  `round()` and `sin()`.
- `font-variant-alternates` and `font-variant-emoji`, and the descriptors of
  `@font-face` for font features.
- The pseudo-element `::first-line` of text.
- Colors wider than Display P3.
