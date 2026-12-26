import CoreGraphics
import Foundation
import Testing
import _CSSParser

@testable import SVGCore

/// The declared value of a declaration in a style sheet, such as the part of `fill: red` after the colon.
private func declared<P: StyleProperty>(_: P.Type, css text: String) -> Declared<P.Specified>? {
  var input = _CSSParser.Parser(input: ParserInput(input: text))
  return P.declared(css: &input)
}

private func style(
  _ declarations: [PropertyDeclaration], parent: ComputedStyle? = nil, root: ComputedStyle? = nil
) -> ComputedStyle {
  ComputedStyle(cascaded: CascadedValues(declarations), parent: parent, root: root)
}

/// The size in pixels, or `nil` for a size in another unit or a keyword.
private func pixels(_ size: SVGUIFont.Size) -> CGFloat? {
  if case .length(.pixel(let value)) = size { return value }
  return nil
}

@Suite("Style")
struct StyleTests {
  @Test("every property is described by the type for its name")
  func registryMatchesNames() {
    for id in PropertyID.allCases {
      #expect(id.property.id == id)
    }
  }

  @Test("font-size is computed after font-family, and lengths after font-size")
  func computationOrder() throws {
    let order = PropertyID.allCases
    let family = try #require(order.firstIndex(of: .fontFamily))
    let size = try #require(order.firstIndex(of: .fontSize))
    for id in [PropertyID.strokeWidth, .x, .y, .width, .height] {
      let index = try #require(order.firstIndex(of: id))
      #expect(size < index)
    }
    #expect(family < size)
  }

  @Test("presentation attributes take inherit, but no other keyword that every property takes")
  func attributeKeywords() throws {
    #expect(try #require(OpacityProperty.declared(attribute: " inherit ")).isInherit)
    #expect(OpacityProperty.declared(attribute: "initial") == nil)
    #expect(OpacityProperty.declared(attribute: "unset") == nil)
  }

  @Test("declarations in style sheets take inherit, initial and unset")
  func cssKeywords() {
    func kind(_ value: Declared<Double>?) -> String? {
      switch value {
      case .value: "value"
      case .inherit: "inherit"
      case .initial: "initial"
      case .unset: "unset"
      case nil: nil
      }
    }
    #expect(kind(declared(OpacityProperty.self, css: "INHERIT")) == "inherit")
    #expect(kind(declared(OpacityProperty.self, css: "initial")) == "initial")
    #expect(kind(declared(OpacityProperty.self, css: "unset")) == "unset")
    #expect(kind(declared(OpacityProperty.self, css: "0.5")) == "value")
    #expect(kind(declared(OpacityProperty.self, css: "foo")) == nil)
  }

  @Test("declarations in style sheets are parsed without their comments")
  func cssComments() throws {
    let width = try #require(declared(StrokeWidthProperty.self, css: "/* a */ 2px /* b */")?.value, "stroke-width isn't parsed")
    #expect(width == .pixel(2))
  }

  @Test("fill and stroke take none, currentColor, colors, paint servers, context-fill and context-stroke")
  func paints() {
    func describe(_ value: Declared<Paint>?) -> String? {
      guard case .value(let paint) = value else { return nil }
      return switch paint {
      case .none: "none"
      case .currentColor: "currentColor"
      case .expression: "expression"
      case .color(let color): color.description
      case .url(let id, _): "url(\(id))"
      case .contextFill: "context-fill"
      case .contextStroke: "context-stroke"
      }
    }
    #expect(describe(declared(FillProperty.self, css: "none")) == "none")
    #expect(describe(declared(FillProperty.self, css: "currentColor")) == "currentColor")
    #expect(describe(declared(FillProperty.self, css: "url(#a)")) == "url(a)")
    #expect(describe(StrokeProperty.declared(attribute: "currentcolor")) == "currentColor")
    #expect(describe(StrokeProperty.declared(attribute: "#ff0000")) == SVGColor.hex(SVGHexColor(hex: "ff0000")!).description)
    #expect(describe(declared(FillProperty.self, css: "context-fill")) == "context-fill")
    #expect(describe(declared(StrokeProperty.self, css: "Context-Stroke")) == "context-stroke")
    #expect(describe(FillProperty.declared(attribute: " context-stroke ")) == "context-stroke")
    // The fallback of a paint server is `none` or a color.
    #expect(FillProperty.declared(attribute: "url(#a) context-fill") == nil)
  }

  @Test("a name that isn't a color and a function that isn't supported are invalid")
  func invalidColors() {
    #expect(FillProperty.declared(attribute: "bogus") == nil)
    #expect(StopColorProperty.declared(attribute: "light-dark(red, blue)") == nil)
    #expect(declared(FloodColorProperty.self, css: "bogus") == nil)
    #expect(declared(LightingColorProperty.self, css: "bogus") == nil)
    #expect(FillProperty.declared(attribute: "green") != nil)
  }

  @Test("transform in a style sheet, whose lengths have units")
  func cssTransform() throws {
    let transform = try #require(
      declared(TransformProperty.self, css: "translate(10px, 20px) scale(2)")?.value, "transform isn't parsed")
    #expect(transform == TransformList(functions: [.translate(.pixel(10), .pixel(20)), .scale(2, 2)]))
    #expect(declared(TransformProperty.self, css: "translate(10, 20)") == nil)
  }

  @Test("lengths of transform functions relative to the font are computed in pixels")
  func transformFontRelativeLengths() throws {
    let parent = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(20))))])
    let list = try #require(TransformProperty.parse("translate(2em 5%)", origin: .attribute))
    let child = style([PropertyDeclaration(TransformProperty.self, .value(list))], parent: parent)
    #expect(child.transform == TransformList(functions: [.translate(.pixel(40), .percent(5))]))
  }

  /// Values of `transform-origin` in a style sheet, and their origins.
  private static let transformOrigins: [(String, TransformOrigin)] = [
    ("center", TransformOrigin(x: .percent(50), y: .percent(50))),
    ("top", TransformOrigin(x: .percent(50), y: .percent(0))),
    ("right", TransformOrigin(x: .percent(100), y: .percent(50))),
    ("10px", TransformOrigin(x: .pixel(10), y: .percent(50))),
    ("left bottom", TransformOrigin(x: .percent(0), y: .percent(100))),
    ("bottom left", TransformOrigin(x: .percent(0), y: .percent(100))),
    ("top center", TransformOrigin(x: .percent(50), y: .percent(0))),
    ("CENTER Right", TransformOrigin(x: .percent(100), y: .percent(50))),
    ("10px 20%", TransformOrigin(x: .pixel(10), y: .percent(20))),
    ("right 5px 3px", TransformOrigin(x: .percent(100), y: .pixel(5))),
  ]

  @Test("transform-origin in a style sheet", arguments: transformOrigins)
  func cssTransformOrigin(text: String, origin: TransformOrigin) throws {
    let value = try #require(declared(TransformOriginProperty.self, css: text)?.value, "transform-origin isn't parsed")
    #expect(value == origin)
  }

  private static let invalidTransformOrigins = [
    "left right", "10px left", "top 10px", "1px 2px 3%", "1px 2px 3px 4px", "10 20", "middle", "",
  ]

  @Test("transform-origin that isn't valid", arguments: invalidTransformOrigins)
  func invalidTransformOrigin(text: String) {
    #expect(declared(TransformOriginProperty.self, css: text) == nil)
  }

  @Test("transform-origin is a presentation attribute, and transform-box isn't")
  func transformOriginAttribute() throws {
    let origin = try #require(TransformOriginProperty.declared(attribute: "10 20")?.value, "The attribute isn't parsed")
    #expect(origin == TransformOrigin(x: .number(10), y: .number(20)))
    let cascaded = CascadedValues(
      CascadedValues.presentationAttributes(
        of: .rect, attributes: ["transform-origin": "center", "transform-box": "fill-box"]))
    #expect(cascaded[TransformOriginProperty.self] != nil)
    #expect(cascaded[TransformBoxProperty.self] == nil)
  }

  @Test("the user agent hides the overflow of the elements that establish viewports, except the root element")
  func overflowDefaults() {
    func overflow(_ name: SVGElementName, isRoot: Bool = false, attributes: [String: String] = [:]) -> SVGOverflow {
      style(
        CascadedValues.userAgentDeclarations(of: name, isRoot: isRoot)
          + CascadedValues.presentationAttributes(of: name, attributes: attributes)
      ).overflow
    }
    #expect(ComputedStyle.initial.overflow == .visible)
    #expect(overflow(.svg, isRoot: true) == .visible)
    #expect(overflow(.svg) == .hidden)
    #expect(overflow(.marker) == .hidden)
    #expect(overflow(.pattern) == .hidden)
    #expect(overflow(.symbol) == .hidden)
    #expect(overflow(.g) == .visible)
    #expect(overflow(.marker, attributes: ["overflow": "visible"]) == .visible)
    // A marker that inherits its overflow from the root element without one shows its overflow.
    let root = style(CascadedValues.userAgentDeclarations(of: .svg, isRoot: true))
    let marker = style(
      CascadedValues.userAgentDeclarations(of: .marker, isRoot: false)
        + CascadedValues.presentationAttributes(of: .marker, attributes: ["overflow": "inherit"]),
      parent: root)
    #expect(marker.overflow == .visible)
  }

  @Test("the initial style has the initial value of every property, which properties that nothing sets keep")
  func initialValues() {
    struct Check: StylePropertyVisitor {
      mutating func visit<P: StyleProperty>(_: P.Type) -> Bool {
        ComputedStyle.initial[keyPath: P.computed] == P.initial
      }
    }
    var check = Check()
    for id in PropertyID.allCases {
      #expect(id.visit(&check), "\(id)")
    }
    // The properties that nothing sets are kept in a set of 128 bits.
    #expect(PropertyID.allCases.count <= 128)
  }

  @Test("properties that nothing sets take the values that computing them gives")
  func unsetProperties() throws {
    func declaration<P: StyleProperty>(_ property: P.Type, _ text: String) throws -> PropertyDeclaration {
      PropertyDeclaration(property, try #require(declared(property, css: text)))
    }
    let root = style([try declaration(FontSizeProperty.self, "20px")])
    let parent = style(
      [
        try declaration(FillProperty.self, "red"), try declaration(StrokeWidthProperty.self, "3"),
        try declaration(OpacityProperty.self, "0.5"), try declaration(DirectionProperty.self, "rtl"),
        try declaration(TextDecorationLineProperty.self, "underline"), try declaration(FontSizeProperty.self, "2em"),
      ], parent: root, root: root)
    let children: [[PropertyDeclaration]] = [
      [],
      [try declaration(OpacityProperty.self, "inherit"), try declaration(FillProperty.self, "initial")],
      [try declaration(StrokeWidthProperty.self, "unset"), try declaration(VisibilityProperty.self, "hidden")],
      [try declaration(FontSizeProperty.self, "50%"), try declaration(StrokeWidthProperty.self, "1em")],
    ]
    for declarations in children {
      let cascaded = CascadedValues(declarations)
      #expect(
        ComputedStyle(cascaded: cascaded, parent: parent, root: root)
          == ComputedStyle(cascaded: cascaded, parent: parent, root: root, computesEveryProperty: true))
    }
  }

  @Test("an element takes the color of its parent with its missing components, and without them if it has none")
  func inheritedColor() throws {
    func declaration<P: StyleProperty>(_ property: P.Type, _ text: String) throws -> PropertyDeclaration {
      PropertyDeclaration(property, try #require(declared(property, css: text)))
    }
    let missing = style([try declaration(ColorProperty.self, "oklch(60% 0.1 none)")])
    #expect(missing.colorMissing != nil)
    let plain = style([try declaration(ColorProperty.self, "red")])
    #expect(plain.colorMissing == nil)
    // A value that few elements have, which the style keeps apart as it keeps the missing components.
    let children = [[], [try declaration(TextUnderlineOffsetProperty.self, "3px")]]
    for parent in [missing, plain] {
      for declarations in children {
        let child = style(declarations, parent: parent)
        #expect(child.color == parent.color)
        #expect(child.colorMissing == parent.colorMissing)
      }
    }
  }

  @Test("the language is xml:lang, then lang, or the language of the parent, in the canonical case")
  func language() {
    var parent = ComputedStyle.initial
    parent.language = Language("ja")
    #expect(ElementLanguage(attributes: ["xml:lang": "zh-HANT", "lang": "ko"]).resolved(parent: parent)?.tag == "zh-Hant")
    #expect(ElementLanguage(attributes: ["lang": "ko"]).resolved(parent: parent)?.tag == "ko")
    #expect(ElementLanguage(attributes: [:]).resolved(parent: parent)?.tag == "ja")
    #expect(ElementLanguage(attributes: [:]).resolved(parent: nil)?.tag == nil)
    // An empty language is unknown, without the language of the parent.
    #expect(ElementLanguage(attributes: ["xml:lang": ""]).resolved(parent: parent)?.tag == nil)
  }

  @Test("font-style is normal, italic, oblique or oblique with an angle, which is inherited")
  func fontStyle() throws {
    #expect(FontStyleProperty.parse("italic", origin: .attribute) == .italic)
    #expect(FontStyleProperty.parse(" oblique ", origin: .attribute) == .oblique(nil))
    #expect(FontStyleProperty.parse("oblique 20deg", origin: .attribute) == .oblique(20))
    #expect(FontStyleProperty.parse("oblique 0.5rad", origin: .attribute) == .oblique(0.5 * 180 / .pi))
    #expect(FontStyleProperty.parse("oblique 91deg", origin: .attribute) == nil)
    #expect(FontStyleProperty.parse("Italic", origin: .attribute) == nil)
    #expect(FontStyleProperty.parse("bold", origin: .attribute) == nil)
    let declared = try #require(declared(FontStyleProperty.self, css: "ITALIC"))
    let parent = style([PropertyDeclaration(FontStyleProperty.self, declared)])
    #expect(parent.fontStyle == .italic)
    #expect(style([], parent: parent).fontStyle == .italic)
    #expect(ComputedStyle.initial.fontStyle == .normal)
    // Italic and oblique faces are chosen by the slope of italic faces, also at an angle to the right.
    #expect(FontStyle.italic.slope == .italicValue)
    #expect(FontStyle.oblique(nil).slope == .italicValue)
    #expect(FontStyle.oblique(10).slope == .italicValue)
    #expect(FontStyle.oblique(-10).slope == nil)
    #expect(FontStyle.normal.slope == nil)
    #expect(FontSelectionValue.isItalic(slope: FontStyle.italic.slope))
  }

  @Test("shape-rendering is a keyword, case-sensitive in attributes, which is inherited and is auto initially")
  func shapeRendering() throws {
    #expect(ShapeRenderingProperty.parse("crispEdges", origin: .attribute) == .crispEdges)
    #expect(ShapeRenderingProperty.parse(" optimizeSpeed ", origin: .attribute) == .optimizeSpeed)
    #expect(ShapeRenderingProperty.parse("crispedges", origin: .attribute) == nil)
    #expect(ShapeRenderingProperty.parse("invalid", origin: .attribute) == nil)
    let declared = try #require(declared(ShapeRenderingProperty.self, css: "CRISPEDGES"))
    let parent = style([PropertyDeclaration(ShapeRenderingProperty.self, declared)])
    #expect(parent.shapeRendering == .crispEdges)
    #expect(style([], parent: parent).shapeRendering == .crispEdges)
    #expect(ComputedStyle.initial.shapeRendering == .auto)
    #expect(ShapeRendering.allCases.filter(\.antialiases) == [.auto, .geometricPrecision])
  }

  @Test("image-rendering is a keyword of SVG 1.1 or CSS Images, which is inherited and is auto initially")
  func imageRendering() throws {
    #expect(ImageRenderingProperty.parse("optimizeSpeed", origin: .attribute) == .optimizeSpeed)
    #expect(ImageRenderingProperty.parse("crisp-edges", origin: .attribute) == .crispEdges)
    #expect(ImageRenderingProperty.parse("optimizespeed", origin: .attribute) == nil)
    #expect(ImageRenderingProperty.parse("crispEdges", origin: .attribute) == nil)
    let declared = try #require(declared(ImageRenderingProperty.self, css: "Pixelated"))
    let parent = style([PropertyDeclaration(ImageRenderingProperty.self, declared)])
    #expect(parent.imageRendering == .pixelated)
    #expect(style([], parent: parent).imageRendering == .pixelated)
    #expect(ComputedStyle.initial.imageRendering == .auto)
    #expect(
      ImageRendering.allCases.filter { !$0.interpolates } == [.optimizeSpeed, .crispEdges, .pixelated])
  }

  @Test("image-orientation is from-image or none, which is inherited, from-image initially, and not an attribute")
  func imageOrientation() throws {
    #expect(ImageOrientationProperty.parse("none", origin: .css) == ImageOrientation.none)
    #expect(ImageOrientationProperty.parse("from-image", origin: .css) == .fromImage)
    for legacy in ["90deg", "0deg", "flip", "90deg flip"] {
      #expect(ImageOrientationProperty.parse(legacy, origin: .css) == nil, "\(legacy)")
    }
    let declared = try #require(declared(ImageOrientationProperty.self, css: "NONE"))
    let parent = style([PropertyDeclaration(ImageOrientationProperty.self, declared)])
    #expect(parent.imageOrientation == ImageOrientation.none)
    #expect(style([], parent: parent).imageOrientation == ImageOrientation.none)
    #expect(ComputedStyle.initial.imageOrientation == .fromImage)
    #expect(!ImageOrientationProperty.accepts(attributeOn: .image))
  }

  @Test("pointer-events is a keyword of SVG 2, case-sensitive in attributes, which is inherited and is auto initially")
  func pointerEvents() throws {
    #expect(PointerEventsProperty.parse("visibleFill", origin: .attribute) == .visibleFill)
    #expect(PointerEventsProperty.parse("bounding-box", origin: .attribute) == .boundingBox)
    #expect(PointerEventsProperty.parse("visiblefill", origin: .attribute) == nil)
    #expect(PointerEventsProperty.parse("invalid", origin: .attribute) == nil)
    let declared = try #require(declared(PointerEventsProperty.self, css: "NONE"))
    let parent = style([PropertyDeclaration(PointerEventsProperty.self, declared)])
    #expect(parent.pointerEvents == PointerEvents.none)
    #expect(style([], parent: parent).pointerEvents == PointerEvents.none)
    #expect(ComputedStyle.initial.pointerEvents == .auto)
    // The values that need the element to be visible, and that target its painted fill or stroke only.
    #expect(PointerEvents.allCases.filter(\.needsVisibility) == [.auto, .visiblePainted, .visibleFill, .visibleStroke, .visible])
    #expect(PointerEvents.allCases.filter { $0.targetsFill(painted: true) && !$0.targetsFill(painted: false) } == [.auto, .visiblePainted, .painted])
    #expect(PointerEvents.allCases.filter { $0.targetsStroke(painted: false) } == [.visibleStroke, .visible, .stroke, .all])
  }

  @Test("geometry properties read lengths and auto, and style sheets can't make radii and sizes negative")
  func geometryProperties() throws {
    #expect(RProperty.parse("5px", origin: .css) == .some(.pixel(5)))
    #expect(RXProperty.parse("auto", origin: .css) == .some(nil))
    #expect(RProperty.parse("-5px", origin: .css) == nil)
    #expect(WidthProperty.parse("-1px", origin: .css) == nil)
    // An attribute keeps a negative radius, which the element treats as an error.
    #expect(RProperty.parse("-5", origin: .attribute) == .some(.number(-5)))
    // A position can be negative.
    #expect(CXProperty.parse("-5px", origin: .css) == .some(.pixel(-5)))
    #expect(CXProperty.parse("red", origin: .css) == nil)
    #expect(CXProperty.accepts(attributeOn: .circle) && CXProperty.accepts(attributeOn: .ellipse))
    #expect(!CXProperty.accepts(attributeOn: .radialGradient) && !CXProperty.accepts(attributeOn: .rect))
    #expect(RProperty.accepts(attributeOn: .circle) && !RProperty.accepts(attributeOn: .ellipse))
    #expect(RXProperty.accepts(attributeOn: .ellipse) && RXProperty.accepts(attributeOn: .rect))
    #expect(ComputedStyle.initial.cx == .number(0) && ComputedStyle.initial.r == .number(0))
    #expect(ComputedStyle.initial.rx == nil)
    // The position and the size are properties of svg elements too, and not of symbols and use elements.
    for name in [SVGElementName.rect, .svg] {
      #expect(WidthProperty.accepts(attributeOn: name) && HeightProperty.accepts(attributeOn: name))
      #expect(XProperty.accepts(attributeOn: name) && YProperty.accepts(attributeOn: name))
    }
    #expect(!WidthProperty.accepts(attributeOn: .symbol) && !WidthProperty.accepts(attributeOn: .use))
  }

  /// Values of `mix-blend-mode`, and the modes that they declare, or `nil` for a value that isn't valid.
  private static let blendModes: [(String, MixBlendMode?)] = [
    ("multiply", .multiply), ("Color-Dodge", .colorDodge), ("soft-light", .softLight), ("luminosity", .luminosity),
    ("xor", nil), ("plus-lighter", nil),
  ]

  @Test("mix-blend-mode is one of the 16 blend modes, in any case", arguments: blendModes)
  func blendMode(text: String, mode: MixBlendMode?) {
    #expect(declared(MixBlendModeProperty.self, css: text)?.value == mode)
  }

  @Test("mix-blend-mode and isolation are keywords that aren't presentation attributes or inherited")
  func blending() throws {
    #expect(MixBlendMode.allCases.count == 16)
    let cascaded = CascadedValues(
      CascadedValues.presentationAttributes(
        of: .rect, attributes: ["mix-blend-mode": "multiply", "isolation": "isolate"]))
    #expect(cascaded[MixBlendModeProperty.self] == nil)
    #expect(cascaded[IsolationProperty.self] == nil)
    let declaredMode = try #require(declared(MixBlendModeProperty.self, css: "screen"))
    let declaredIsolation = try #require(declared(IsolationProperty.self, css: "isolate"))
    let parent = style([
      PropertyDeclaration(MixBlendModeProperty.self, declaredMode),
      PropertyDeclaration(IsolationProperty.self, declaredIsolation),
    ])
    #expect(parent.mixBlendMode == .screen)
    #expect(parent.isolation == .isolate)
    let child = style([], parent: parent)
    #expect(child.mixBlendMode == .normal)
    #expect(child.isolation == .auto)
    #expect(ComputedStyle.initial.mixBlendMode == .normal)
    #expect(ComputedStyle.initial.isolation == .auto)
  }

  @Test("transform-box of the box of CSS layout is the box of the SVG element")
  func transformBox() throws {
    let boxes: [(String, TransformBox)] = [
      ("Fill-Box", .fillBox), ("content-box", .fillBox), ("border-box", .strokeBox), ("view-box", .viewBox),
    ]
    for (text, box) in boxes {
      let declared = try #require(declared(TransformBoxProperty.self, css: text))
      #expect(style([PropertyDeclaration(TransformBoxProperty.self, declared)]).transformBox == box)
    }
    #expect(ComputedStyle.initial.transformBox == .viewBox)
    #expect(ComputedStyle.initial.transformOrigin == .zero)
  }

  /// Values of `paint-order`, and the order that they paint in, or `nil` if they aren't valid.
  private static let paintOrders: [(String, [PaintOrder.Layer]?)] = [
    ("normal", [.fill, .stroke, .markers]),
    ("stroke", [.stroke, .fill, .markers]),
    ("markers", [.markers, .fill, .stroke]),
    (" markers  stroke ", [.markers, .stroke, .fill]),
    ("fill markers stroke", [.fill, .markers, .stroke]),
    ("invalid", nil),
    ("stroke invalid", nil),
    ("stroke stroke", nil),
    ("stroke markers fill qwe", nil),
    ("normal stroke", nil),
    ("Stroke", nil),
    ("", nil),
  ]

  @Test(
    "paint-order paints the layers that it names first, and the others after them in their normal order",
    arguments: paintOrders)
  func paintOrder(text: String, layers: [PaintOrder.Layer]?) {
    #expect(PaintOrderProperty.parse(text, origin: .attribute)?.layers == layers)
  }

  @Test("paint-order is inherited, and is normal initially")
  func paintOrderInheritance() throws {
    let declared = try #require(declared(PaintOrderProperty.self, css: "STROKE"))
    let parent = style([PropertyDeclaration(PaintOrderProperty.self, declared)])
    #expect(parent.paintOrder.strokesFirst)
    #expect(style([], parent: parent).paintOrder == parent.paintOrder)
    #expect(ComputedStyle.initial.paintOrder == .normal)
    #expect(!PaintOrder.normal.strokesFirst)
  }

  @Test("inherited properties take the value of the parent, and others the initial value")
  func inheritance() {
    let parent = style([
      PropertyDeclaration(FillOpacityProperty.self, .value(0.5)),
      PropertyDeclaration(OpacityProperty.self, .value(0.5)),
    ])
    let child = style([], parent: parent)
    #expect(child.fillOpacity == 0.5)
    #expect(child.opacity == 1)
  }

  @Test("inherit, initial and unset")
  func keywords() {
    let parent = style([
      PropertyDeclaration(FillOpacityProperty.self, .value(0.5)),
      PropertyDeclaration(OpacityProperty.self, .value(0.5)),
    ])
    let inherit = style(
      [
        PropertyDeclaration(FillOpacityProperty.self, .value(0.2)),
        PropertyDeclaration(OpacityProperty.self, .inherit),
      ], parent: parent)
    #expect(inherit.opacity == 0.5)
    let initial = style([PropertyDeclaration(FillOpacityProperty.self, .initial)], parent: parent)
    #expect(initial.fillOpacity == 1)
    let unset = style(
      [
        PropertyDeclaration(FillOpacityProperty.self, .unset),
        PropertyDeclaration(OpacityProperty.self, .unset),
      ], parent: parent)
    #expect(unset.fillOpacity == 0.5)
    #expect(unset.opacity == 1)
  }

  @Test("color: currentColor is the color of the parent, and fill: currentColor stays a keyword")
  func currentColor() throws {
    let parent = style([PropertyDeclaration(ColorProperty.self, .value(.color(.named(.init(name: "red")))))])
    let child = style(
      [
        PropertyDeclaration(ColorProperty.self, .value(.currentColor)),
        PropertyDeclaration(FillProperty.self, .value(.currentColor)),
      ], parent: parent)
    #expect(child.color.description == "red")
    try #require(child.fill == .currentColor, "fill isn't currentColor")
    // A descendant with its own color paints with it.
    let grandchild = style([PropertyDeclaration(ColorProperty.self, .value(.color(.named(.init(name: "blue")))))], parent: child)
    let color = try #require(grandchild.resolved(grandchild.fill).color, "currentColor isn't resolved")
    #expect(color.description == "blue")
  }

  @Test("font-size relative to the parent")
  func relativeFontSizes() {
    let parent = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(20))))])
    func size(_ value: SVGUIFont.Size) -> CGFloat? {
      pixels(style([PropertyDeclaration(FontSizeProperty.self, .value(value))], parent: parent).fontSize)
    }
    #expect(size(.length(.ems(2))) == 40)
    #expect(size(.length(.percent(50))) == 10)
    #expect(size(.smaller) == 20 / 1.2)
    #expect(size(.larger) == 20 * 1.2)
    #expect(size(.length(.points(12))) == 16)
    // With no parent, sizes are relative to the initial size, medium.
    #expect(pixels(style([PropertyDeclaration(FontSizeProperty.self, .value(.smaller))]).fontSize) == 16 / 1.2)
  }

  @Test("font-size in rem is relative to the root")
  func rootRelativeFontSize() {
    let root = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(10))))])
    let parent = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(20))))], parent: root, root: root)
    let child = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.rems(3))))], parent: parent, root: root)
    #expect(pixels(child.fontSize) == 30)
  }

  @Test("font-size in viewport units stays in its unit")
  func viewportFontSize() {
    let parent = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.vw(2))))])
    let child = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.ems(1.5))))], parent: parent)
    #expect(child.fontSize == .length(.vw(3)))
  }

  @Test("a font-size keyword stays a keyword, which monospace resolves to a smaller size")
  func fontSizeKeyword() throws {
    let parent = style([PropertyDeclaration(FontSizeProperty.self, .value(.medium))])
    let child = style([PropertyDeclaration(FontFamilyProperty.self, .value("monospace"))], parent: parent)
    try #require(child.fontSize == .medium, "font-size isn't medium")
    #expect(child.font.sizeValue(context: SVGLengthContextStub()) == 13)
    #expect(parent.font.sizeValue(context: SVGLengthContextStub()) == 16)
  }

  @Test("lengths in em are relative to the element's own font-size")
  func emLengths() {
    let parent = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(10))))])
    let child = style(
      [
        PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(20)))),
        PropertyDeclaration(StrokeWidthProperty.self, .value(.ems(0.5))),
      ], parent: parent)
    #expect(child.strokeWidth == .pixel(10))
    // The computed value is inherited, not the em.
    let grandchild = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(40))))], parent: child)
    #expect(grandchild.strokeWidth == .pixel(10))
  }

  @Test(
    "lighter and bolder follow the table of CSS Fonts for the weight of the parent",
    arguments: [
      ("bold", "lighter", 400.0), ("normal", "lighter", 100), ("normal", "bolder", 700), ("bold", "bolder", 900),
      ("50", "lighter", 50), ("50", "bolder", 400), ("549", "lighter", 100), ("549", "bolder", 700),
      ("749", "lighter", 400), ("899", "lighter", 700), ("950", "lighter", 700), ("950", "bolder", 950),
    ])
  func relativeFontWeight(parent: String, child: String, weight: Double) throws {
    let parent = style([PropertyDeclaration(FontWeightProperty.self, .value(try #require(.init(rawValue: parent))))])
    let child = style(
      [PropertyDeclaration(FontWeightProperty.self, .value(try #require(.init(rawValue: child))))], parent: parent)
    #expect(child.fontWeight.value == FontSelectionValue(weight))
  }

  @Test("d is a presentation attribute only of path, and is read up to its first error there")
  func pathDataAttribute() {
    let path = CascadedValues(CascadedValues.presentationAttributes(of: .path, attributes: ["d": "M0 0L10 10 20"]))
    let rect = CascadedValues(CascadedValues.presentationAttributes(of: .rect, attributes: ["d": "M0 0L10 10"]))
    #expect(path.declared(DProperty.self) == PathData("M0 0L10 10"))
    #expect(rect[DProperty.self] == nil)
  }

  /// Values of `d` in a style sheet, and their path data, or `nil` for the ones that are invalid.
  private static let pathData: [(String, PathData?)] = [
    (#"path("M0 0 L10 10")"#, PathData("M0 0L10 10")),
    (#"PATH('m0 0 h10')"#, PathData("m0 0h10")),
    (#"path("")"#, PathData.none),
    ("none", PathData.none),
    (#"path("M0 0 L10")"#, nil),
    (#"path("M0 0 L")"#, nil),
    (#"path("L0 0")"#, nil),
    (#"path("M0 0 X")"#, nil),
    (#"path(evenodd, "M0 0")"#, nil),
    ("path()", nil),
    (#""M0 0""#, nil),
    (#"path("M0 0") none"#, nil),
  ]

  @Test("d in a style sheet is none or path() with path data that has no error", arguments: pathData)
  func cssPathData(text: String, data: PathData?) throws {
    guard let data else {
      #expect(declared(DProperty.self, css: text) == nil)
      return
    }
    let value = try #require(declared(DProperty.self, css: text)?.value, "d isn't parsed")
    #expect(value == data)
  }

  @Test("presentation attributes of geometry are taken by the elements whose geometry properties they are")
  func geometryAttributes() {
    func cascaded(_ name: SVGElementName) -> CascadedValues {
      CascadedValues(
        CascadedValues.presentationAttributes(
          of: name, attributes: ["x": "10", "y": "10", "width": "10", "height": "10", "fill": "red"]))
    }
    for name in [SVGElementName.rect, .image] {
      #expect(cascaded(name)[XProperty.self] != nil)
      #expect(cascaded(name)[WidthProperty.self] != nil)
    }
    // The width and the height of a use element are attributes, and not properties.
    let use = cascaded(.use)
    #expect(use[XProperty.self] != nil)
    #expect(use[YProperty.self] != nil)
    #expect(use[WidthProperty.self] == nil)
    #expect(use[HeightProperty.self] == nil)
    let circle = cascaded(.circle)
    #expect(circle[XProperty.self] == nil)
    #expect(circle[FillProperty.self] != nil)
  }

  /// Values of `white-space`, text, and the text as SVG draws it.
  private static let whiteSpaces: [(CSSWhiteSpace, String, String)] = [
    (.normal, "\n    Text\n  ", "Text"),
    (.normal, "A\t\tB  \n C", "A B C"),
    (.normal, " \n\t ", ""),
    (.nowrap, "  A  B  ", "A B"),
    (.preLine, "A\n\nB", "A B"),
    (.pre, "  A\tB\n  ", "  A B   "),
    (.preWrap, "A  B", "A  B"),
    (.breakSpaces, "\nA ", " A "),
  ]

  @Test(
    "white-space turns line breaks and tabs into spaces, and collapses spaces unless it preserves them",
    arguments: whiteSpaces)
  func whiteSpace(value: CSSWhiteSpace, text: String, processed: String) {
    #expect(value.processed(text) == processed)
  }

  /// Values of `text-decoration`, and the lines that they declare, or `nil` for a value that isn't valid.
  private static let textDecorations: [(String, TextDecorationLines?)] = [
    ("underline", .underline),
    ("overline", .overline),
    ("line-through", .lineThrough),
    (" underline  overline line-through ", [.underline, .overline, .lineThrough]),
    ("none", []),
    ("underline,overline", nil),
    ("underlineoverline", nil),
    ("underline underline", nil),
    ("", nil),
    ("underline wavy", .underline),
    ("wavy underline", .underline),
    ("underline red", .underline),
    ("underline rgb(255, 0, 0) dotted", .underline),
    ("#f00 underline overline", [.underline, .overline]),
    ("underline 2px", .underline),
    ("from-font overline auto", nil),
    ("from-font overline", .overline),
    ("10% double line-through blue", .lineThrough),
    ("underline blink", .underline),
    ("blink", []),
    ("wavy", []),
    ("none red", []),
    ("none underline", nil),
    ("underline wavy wavy", nil),
    ("red blue underline", nil),
    ("underline red overline", nil),
    ("underline 2px 3px", nil),
    ("underline notacolor", nil),
    ("blink blink", nil),
  ]

  @Test(
    "text-decoration has the line, the thickness, the style and the color in any order, each at most once",
    arguments: textDecorations)
  func textDecoration(text: String, lines: TextDecorationLines?) {
    #expect(TextDecoration(text, origin: .attribute)?.lines == lines)
  }

  @Test("the keywords of text-decoration are case-insensitive only in CSS")
  func textDecorationCase() {
    #expect(TextDecoration("UNDERLINE Wavy", origin: .css)?.lines == .underline)
    #expect(TextDecoration("UNDERLINE Wavy", origin: .css)?.style == .wavy)
    #expect(TextDecoration("UNDERLINE Wavy", origin: .attribute) == nil)
  }

  @Test("text-decoration keeps the style, the thickness and the color, and leaves out the initial values")
  func textDecorationValues() throws {
    let value = try #require(TextDecoration("10% double line-through blue", origin: .attribute))
    #expect(value.lines == .lineThrough)
    #expect(value.style == .double)
    #expect(value.thickness == .length(.percent(10)))
    #expect(value.color == ColorValue("blue"))
    let initial = try #require(TextDecoration("underline", origin: .css))
    #expect(initial.style == .solid)
    #expect(initial.thickness == .auto)
    #expect(initial.color == .currentColor)
    #expect(TextDecoration("from-font wavy", origin: .css)?.thickness == .fromFont)
    #expect(TextDecoration("from-font wavy", origin: .css)?.lines == [])
    // A number is a length in user units only in the attribute.
    #expect(TextDecoration("underline 2", origin: .attribute)?.thickness == .length(.number(2)))
    #expect(TextDecoration("underline 2", origin: .css) == nil)
  }

  @Test("the longhands of text-decoration take only their own values")
  func textDecorationLonghands() {
    #expect(TextDecorationLineProperty.parse(" underline overline ", origin: .css) == [.underline, .overline])
    #expect(TextDecorationLineProperty.parse("none", origin: .css) == [])
    #expect(TextDecorationLineProperty.parse("blink", origin: .css) == [])
    #expect(TextDecorationLineProperty.parse("underline wavy", origin: .css) == nil)
    #expect(TextDecorationLineProperty.parse("none underline", origin: .css) == nil)
    #expect(TextDecorationStyleProperty.parse("Wavy", origin: .css) == .wavy)
    #expect(TextDecorationStyleProperty.parse("underline", origin: .css) == nil)
    #expect(TextDecorationColorProperty.parse("red", origin: .css) == ColorValue("red"))
    #expect(TextDecorationThicknessProperty.parse("From-Font", origin: .css) == .fromFont)
    #expect(TextDecorationThicknessProperty.parse("auto", origin: .css) == .auto)
    #expect(TextDecorationThicknessProperty.parse(" 2px ", origin: .css) == .length(.pixel(2)))
    #expect(TextDecorationThicknessProperty.parse("25%", origin: .css) == .length(.percent(25)))
    #expect(TextDecorationThicknessProperty.parse("2px 3px", origin: .css) == nil)
    #expect(TextDecorationThicknessProperty.parse("wavy", origin: .css) == nil)
    #expect(TextUnderlineOffsetProperty.parse("auto", origin: .css) == .auto)
    #expect(TextUnderlineOffsetProperty.parse("-3px", origin: .css) == .length(.pixel(-3)))
    #expect(TextUnderlineOffsetProperty.parse("from-font", origin: .css) == nil)
  }

  @Test("the attribute text-decoration sets the longhands, which aren't presentation attributes")
  func textDecorationAttribute() {
    let declarations = CascadedValues.presentationAttributes(
      of: .text,
      attributes: [
        "text-decoration": "underline wavy 2 red", "text-decoration-style": "dotted",
        "text-decoration-line": "overline", "text-decoration-thickness": "5", "text-underline-offset": "3",
      ])
    let text = style(declarations)
    #expect(text.textDecorationLine == .underline)
    #expect(text.textDecorationStyle == .wavy)
    #expect(text.textDecorationThickness == .length(.number(2)))
    #expect(text.textDecorationColor == ColorValue("red"))
    #expect(text.textUnderlineOffset == .auto)
    let inherited = style(
      CascadedValues.presentationAttributes(of: .tspan, attributes: ["text-decoration": "inherit"]), parent: text)
    #expect(inherited.textDecorationStyle == .wavy)
    #expect(inherited.textDecorationThickness == .length(.number(2)))
  }

  @Test("the shorthand text-decoration in CSS sets the longhands, and a longhand after it overrides it")
  func textDecorationShorthand() throws {
    func declarations(_ name: String, _ text: String) throws -> [PropertyDeclaration] {
      var input = _CSSParser.Parser(input: ParserInput(input: text))
      return try #require(CSSDeclarationParser.propertyDeclarations(name, input: &input))
    }
    let parent = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(10))))])
    let text = style(
      try declarations("text-decoration", "overline dotted 0.5em") + declarations("text-decoration-style", "dashed")
        + declarations("text-underline-offset", "1em"),
      parent: parent)
    #expect(text.textDecorationLine == .overline)
    #expect(text.textDecorationStyle == .dashed)
    #expect(text.textDecorationThickness == .length(.pixel(5)))
    #expect(text.textDecorationColor == .currentColor)
    #expect(text.textUnderlineOffset == .length(.pixel(10)))
    // The offset is inherited, and the style and the thickness aren't.
    let child = style([], parent: text)
    #expect(child.textUnderlineOffset == .length(.pixel(10)))
    #expect(child.textDecorationStyle == .solid)
    #expect(child.textDecorationThickness == .auto)
    let reset = style(try declarations("text-decoration", "initial"), parent: text)
    #expect(reset.textDecorationStyle == .solid)
    var variable = _CSSParser.Parser(input: ParserInput(input: "underline var(--a)"))
    #expect(CSSDeclarationParser.unparsedDeclarations("text-decoration", input: &variable)?.count == 4)
  }

  @Test("the lines of text-decoration add up with the lines of the ancestors, and the computed value has the own ones")
  func textDecorationOfAncestors() {
    let parent = style([PropertyDeclaration(TextDecorationLineProperty.self, .value(.underline))])
    let child = style([PropertyDeclaration(TextDecorationLineProperty.self, .value(.lineThrough))], parent: parent)
    let grandchild = style([], parent: child)
    // The lines aren't inherited, as browsers give them, but they're propagated to the descendants.
    #expect(child.textDecorationLine == .lineThrough)
    #expect(grandchild.textDecorationLine == [])
    #expect(parent.textDecorationsInEffect == .underline)
    #expect(child.textDecorationsInEffect == [.underline, .lineThrough])
    #expect(grandchild.textDecorationsInEffect == [.underline, .lineThrough])
    // A descendant can't remove them.
    let none = style([PropertyDeclaration(TextDecorationLineProperty.self, .value([]))], parent: child)
    #expect(none.textDecorationsInEffect == [.underline, .lineThrough])
    let initial = style([PropertyDeclaration(TextDecorationLineProperty.self, .initial)], parent: child)
    #expect(initial.textDecorationLine == [])
    #expect(initial.textDecorationsInEffect == [.underline, .lineThrough])
    let inherit = style([PropertyDeclaration(TextDecorationLineProperty.self, .inherit)], parent: child)
    #expect(inherit.textDecorationLine == .lineThrough)
    #expect(style([]).textDecorationsInEffect == [])
  }

  /// Values of `letter-spacing` and `word-spacing`, and their lengths, or `nil` for a value that isn't valid.
  private static let spacings: [(String, SVGLength?)] = [
    ("normal", .number(0)),
    (" 3 ", .number(3)),
    ("-2", .number(-2)),
    ("5%", .percent(5)),
    ("1mm", .millimeters(1)),
    ("wide", nil),
  ]

  @Test("letter-spacing and word-spacing are normal, which is 0, or a length", arguments: spacings)
  func spacing(text: String, length: SVGLength?) {
    #expect(LetterSpacingProperty.parse(text, origin: .attribute) == length)
    #expect(WordSpacingProperty.parse(text, origin: .attribute) == length)
  }

  @Test("letter-spacing and word-spacing are inherited")
  func spacingInheritance() {
    let parent = style([
      PropertyDeclaration(LetterSpacingProperty.self, .value(.number(2))),
      PropertyDeclaration(WordSpacingProperty.self, .value(.number(5))),
    ])
    let child = style([], parent: parent)
    #expect(child.letterSpacing == .number(2))
    #expect(child.wordSpacing == .number(5))
  }

  /// Values of `baseline-shift`, and their shifts, or `nil` for a value that isn't valid.
  private static let baselineShifts: [(String, BaselineShift?)] = [
    ("baseline", .baseline),
    ("sub", .sub),
    ("super", .super),
    ("10", .length(.number(10))),
    ("-50%", .length(.percent(-50))),
    ("2mm", .length(.millimeters(2))),
    ("high", nil),
  ]

  @Test("baseline-shift is baseline, sub, super, a length or a percentage", arguments: baselineShifts)
  func baselineShift(text: String, shift: BaselineShift?) {
    #expect(BaselineShiftProperty.parse(text, origin: .attribute) == shift)
  }

  @Test("dominant-baseline and alignment-baseline read the baselines, and dominant-baseline is inherited")
  func baselines() {
    #expect(DominantBaselineProperty.parse("hanging", origin: .attribute)?.baseline == .hanging)
    #expect(DominantBaselineProperty.parse("use-script", origin: .attribute)?.baseline == .alphabetic)
    #expect(DominantBaselineProperty.parse("before-edge", origin: .attribute) == nil)
    #expect(AlignmentBaselineProperty.parse("before-edge", origin: .attribute)?.baseline == .textBeforeEdge)
    #expect(AlignmentBaselineProperty.parse("baseline", origin: .attribute)?.baseline == nil)
    let parent = style([
      PropertyDeclaration(DominantBaselineProperty.self, .value(.central)),
      PropertyDeclaration(AlignmentBaselineProperty.self, .value(.hanging)),
      PropertyDeclaration(BaselineShiftProperty.self, .value(.super)),
    ])
    let child = style([], parent: parent)
    #expect(child.dominantBaseline == .central)
    let unchanged = style([PropertyDeclaration(DominantBaselineProperty.self, .value(.noChange))], parent: parent)
    #expect(unchanged.dominantBaseline == .central)
    #expect(child.alignmentBaseline == .auto)
    #expect(child.baselineShift == .baseline)
  }

  @Test("stroke-miterlimit is a number of at least 1 without a unit")
  func miterLimit() {
    #expect(StrokeMiterlimitProperty.parse("5", origin: .attribute) == 5)
    #expect(StrokeMiterlimitProperty.parse(" 1 ", origin: .attribute) == 1)
  }

  @Test("stroke-miterlimit with a unit or less than 1 isn't valid", arguments: ["5mm", "20%", "0.5"])
  func invalidMiterLimit(text: String) {
    #expect(StrokeMiterlimitProperty.parse(text, origin: .attribute) == nil)
  }

  @Test("stroke-dasharray and stroke-dashoffset are lengths with units, and em is resolved with the font size")
  func dashLengths() {
    #expect(StrokeDasharrayProperty.parse("15%,5%,30%", origin: .attribute) == [.percent(15), .percent(5), .percent(30)])
    #expect(StrokeDasharrayProperty.parse("1mm, 2mm", origin: .attribute) == [.millimeters(1), .millimeters(2)])
    #expect(StrokeDasharrayProperty.parse("none", origin: .attribute) == [])
    #expect(StrokeDasharrayProperty.parse("10 -5", origin: .attribute) == nil)
    #expect(StrokeDasharrayProperty.parse("10 foo", origin: .attribute) == nil)
    #expect(StrokeDashoffsetProperty.parse("1.5mm", origin: .attribute) == .millimeters(1.5))
    let parent = style([PropertyDeclaration(FontSizeProperty.self, .value(.length(.pixel(20))))])
    let dashed = style(
      [
        PropertyDeclaration(StrokeDasharrayProperty.self, .value([.ems(1), .ems(0.5)])),
        PropertyDeclaration(StrokeDashoffsetProperty.self, .value(.ems(1.5))),
      ], parent: parent)
    #expect(dashed.strokeDasharray == [.pixel(20), .pixel(10)])
    #expect(dashed.strokeDashoffset == .pixel(30))
  }

  @Test("marker-start, marker-mid and marker-end are inherited, and the marker shorthand of CSS sets all of them")
  func markers() {
    #expect(MarkerStartProperty.parse("url(#m)", origin: .attribute) == .url("m"))
    #expect(MarkerMidProperty.parse("none", origin: .attribute) == SVGMarkerReference.none)
    #expect(MarkerEndProperty.parse("m", origin: .attribute) == nil)
    let parent = style([PropertyDeclaration(MarkerEndProperty.self, .value(.url("m")))])
    #expect(style([], parent: parent).markerEnd == .url("m"))
    let shorthand = CascadedValues(SVGUIInlineStyle(description: "marker: url(#m)").declarations.map(\.declaration))
    #expect(shorthand.declared(MarkerStartProperty.self) == .url("m"))
    #expect(shorthand.declared(MarkerMidProperty.self) == .url("m"))
    #expect(shorthand.declared(MarkerEndProperty.self) == .url("m"))
    let attribute = CascadedValues(
      CascadedValues.presentationAttributes(of: .path, attributes: ["marker": "url(#m)", "marker-mid": "url(#n)"]))
    #expect(attribute.declared(MarkerStartProperty.self) == nil)
    #expect(attribute.declared(MarkerMidProperty.self) == .url("n"))
  }

  @Test("xml:space declares white-space before the white-space attribute, which overrides it")
  func xmlSpace() {
    func whiteSpace(_ attributes: [String: String]) -> CSSWhiteSpace? {
      let cascaded = CascadedValues(CascadedValues.presentationAttributes(of: .text, attributes: attributes))
      return cascaded.declared(WhiteSpaceProperty.self)
    }
    #expect(whiteSpace(["xml:space": "preserve"]) == .pre)
    #expect(whiteSpace(["xml:space": "default"]) == .normal)
    #expect(whiteSpace(["xml:space": "other"]) == nil)
    #expect(whiteSpace(["xml:space": "preserve", "white-space": "nowrap"]) == .nowrap)
  }
}

private struct SVGLengthContextStub: SVGLengthContext {
  var viewBoxSize: CGSize { .zero }
  var font: SVGUIFont? { nil }
  var textScale: Double { 1 }
  var rootFont: SVGUIFont? { nil }
  var viewPort: CGRect { .zero }
  var writingMode: WritingMode? { nil }
}
