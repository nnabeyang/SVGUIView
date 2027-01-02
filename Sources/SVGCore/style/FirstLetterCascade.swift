/// The cascaded values of the `::first-letter` pseudo-element of a `<text>` element, which the cascaded values of the
/// element keep.
final class FirstLetterCascade: Sendable {
  let cascaded: CascadedValues

  init(_ cascaded: CascadedValues) {
    self.cascaded = cascaded
  }

  /// The properties that apply to `::first-letter`: the ones that CSS Pseudo-Elements 4 lists and that text has, which
  /// are the properties of fonts, `color`, `opacity`, `text-decoration`, the spacings and the ones of inline layout,
  /// and the paints of the glyphs, which the specification leaves to user agents and which Firefox applies.
  static let properties: Set<PropertyID> = [
    .fontFamily, .fontSize, .fontWeight, .fontStyle, .fontStretch, .fontSynthesisWeight, .fontSynthesisStyle,
    .fontSizeAdjust, .fontSynthesisSmallCaps, .fontKerning, .fontVariantLigatures, .fontVariantCaps,
    .fontVariantNumeric, .fontVariantEastAsian, .fontVariantPosition, .fontFeatureSettings, .fontVariationSettings, .color, .opacity,
    .textDecorationLine, .textDecorationStyle, .textDecorationColor, .textDecorationThickness, .textUnderlineOffset,
    .letterSpacing, .wordSpacing, .dominantBaseline, .alignmentBaseline, .baselineShift, .fill, .fillOpacity, .stroke,
    .strokeOpacity, .strokeWidth, .strokeLinecap, .strokeLinejoin, .strokeMiterlimit, .strokeDasharray,
    .strokeDashoffset, .paintOrder,
  ]
}
