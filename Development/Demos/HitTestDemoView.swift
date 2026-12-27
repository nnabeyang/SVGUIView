import SVGUIView
import SVGView
import SwiftUI

/// The demonstration of finding the elements at a point of the view, as an app that edits shapes picks the shape
/// under a finger.
struct HitTestDemo: Hashable {}

/// Shows a document of the cases that hit testing tells apart, and outlines the frontmost element where a finger
/// touches, with the bounding box and the transform of the element, while the list under the view shows every
/// element there from the front.
///
/// The tolerance widens what a finger hits, in points of the view, so that it can pick the thin line, and a circle
/// around the touch shows it.
struct HitTestDemoView: View {
  @State private var document = SVGDocument(data: Data(Self.svg.utf8))
  @State private var tolerance = 0.0
  @State private var hits = [Hit]()
  @State private var hasTouched = false
  /// Where the finger last touched the view.
  @State private var touch: CGPoint?
  /// The bounding box of the frontmost element there, in the coordinates of the view.
  @State private var outline: Path?
  /// Hit-tests the last point, which a later touch cancels.
  @State private var hitTesting: Task<Void, Never>?

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Text("Tolerance")
        Slider(value: $tolerance, in: 0...20, step: 1)
        Text("\(Int(tolerance)) pt")
          .monospacedDigit()
          .frame(minWidth: 44, alignment: .trailing)
      }
      .padding(.horizontal)

      SVGView(document: document)
        .overlay { marks }
        .clipped()
        // The gesture begins when the finger touches, and follows it while it drags.
        .gesture(DragGesture(minimumDistance: 0).onChanged { hitTest(at: $0.location) })
        .onGeometryChange(for: CGSize.self, of: \.size) { _ in
          // At another size, the view places the document again, so the outline would be in the wrong place.
          hitTesting?.cancel()
          touch = nil
          outline = nil
        }
        .accessibilityElement()
        .accessibilityIdentifier("Picture")
        .modifier(Pane(title: "SVGView", size: 1, isVisible: true))
        .padding(.horizontal)

      List {
        Section("Elements at the point, from the front") {
          if hits.isEmpty {
            Text(hasTouched ? "None" : "Touch the view, or drag on it.")
              .foregroundStyle(.secondary)
          }
          ForEach(Array(hits.enumerated()), id: \.offset) { index, hit in
            VStack(alignment: .leading, spacing: 2) {
              Text(hit.name)
                .font(.body.monospaced())
                .fontWeight(index == 0 ? .bold : .regular)
              if let note = hit.note {
                Text(note)
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            }
          }
        }
      }
      .listStyle(.plain)
      .frame(height: 160)
    }
    .padding(.vertical)
    .navigationTitle("Hit Testing")
    .navigationBarTitleDisplayMode(.inline)
  }

  /// The outline of the frontmost element, and a circle of the tolerance around the touch, or a dot without a
  /// tolerance.
  private var marks: some View {
    ZStack {
      if let outline {
        outline.fill(.blue.opacity(0.12))
        outline.stroke(.blue, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
      }
      if let touch {
        let radius = max(tolerance, 3)
        let circle = Path(
          ellipseIn: CGRect(x: touch.x - radius, y: touch.y - radius, width: radius * 2, height: radius * 2))
        circle.fill(.pink.opacity(0.15))
        circle.stroke(.pink, lineWidth: 1)
      }
    }
    .allowsHitTesting(false)
  }

  private func hitTest(at point: CGPoint) {
    touch = point
    hitTesting?.cancel()
    hitTesting = Task {
      let elements = await document.elements(at: point, tolerance: tolerance)
      var hits = elements.map { Hit(name: Self.name(of: $0), note: nil) }
      var path: Path?
      if let front = elements.first, let outlined = await Self.outline(of: front) {
        path = outlined.path
        if outlined.element != front {
          hits[0] = Hit(name: hits[0].name, note: "Outlined: the box of \(Self.name(of: outlined.element))")
        }
      }
      guard !Task.isCancelled else { return }
      outline = path
      self.hits = hits
      hasTouched = true
    }
  }

  /// The bounding box of an element in the coordinates of the view, or of its nearest ancestor that has one, and the
  /// element that it's of.
  private static func outline(
    of element: SVGDocument.Element
  ) async -> (path: Path, element: SVGDocument.Element)? {
    var current: SVGDocument.Element? = element
    while let element = current {
      if let box = await element.boundingBox(), let transform = await element.transformToView() {
        return (Path(box).applying(transform), element)
      }
      current = element.parent
    }
    return nil
  }

  /// The tag name of an element with its `id`, or its classes if it has no `id`.
  private static func name(of element: SVGDocument.Element) -> String {
    if let id = element.attribute("id") { return "<\(element.localName)> #\(id)" }
    let classes = element.classList.names
    return classes.isEmpty ? "<\(element.localName)>" : "<\(element.localName)> .\(classes.joined(separator: "."))"
  }

  /// A document of 400 by 400 units in cells of 100 by 100, each with a case and its label.
  private static let svg = ##"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400" font-family="sans-serif">
      <style>
        .label { font-size: 9px; fill: #666; pointer-events: none }
        .cell { fill: none; stroke: #ddd }
      </style>
      <defs>
        <rect id="tile" width="40" height="40" rx="6" fill="slateblue"/>
        <marker id="dot" markerWidth="20" markerHeight="20" refX="10" refY="10" markerUnits="userSpaceOnUse">
          <circle cx="10" cy="10" r="9" fill="orange"/>
        </marker>
        <clipPath id="round"><circle cx="350" cy="50" r="30"/></clipPath>
        <mask id="clear"><rect width="400" height="400" fill="black"/></mask>
      </defs>
      <g id="grid" pointer-events="none">
        <path class="cell" d="M100 0V400M200 0V400M300 0V400M0 100H400M0 200H400M0 300H400"/>
      </g>

      <g id="overlap">
        <rect id="back" x="10" y="15" width="55" height="55" fill="seagreen"/>
        <rect id="front" x="35" y="35" width="55" height="45" fill="tomato"/>
      </g>
      <text class="label" x="5" y="95">overlap</text>

      <path id="ring" fill="teal" fill-rule="evenodd" d="M110 10h80v70h-80zM130 25h40v40h-40z"/>
      <text class="label" x="105" y="95">evenodd hole</text>

      <line id="dashed" x1="215" y1="30" x2="285" y2="30" stroke="navy" stroke-width="10"
        stroke-dasharray="12 10" stroke-linecap="round"/>
      <rect id="outline" x="215" y="50" width="70" height="30" fill="none" stroke="navy" stroke-width="4"/>
      <text class="label" x="205" y="95">dashes, fill none</text>

      <rect id="clipped" x="310" y="10" width="80" height="80" fill="purple" clip-path="url(#round)"/>
      <text class="label" x="305" y="95">clip path</text>

      <use id="tile-use" href="#tile" x="30" y="130"/>
      <text class="label" x="5" y="195">use</text>

      <path id="marked" d="M120 150H175" stroke="black" stroke-width="3" marker-end="url(#dot)"/>
      <text class="label" x="105" y="195">marker (not hit)</text>

      <text id="text" x="210" y="160" font-size="24" fill="black">Ab<tspan id="span" fill="crimson">Cd</tspan></text>
      <text class="label" x="205" y="195">text and tspan</text>

      <rect id="masked" x="315" y="115" width="70" height="60" fill="gold" mask="url(#clear)"/>
      <text class="label" x="305" y="195">mask (hit)</text>

      <rect id="transparent" x="15" y="215" width="70" height="60" fill="gray" opacity="0"/>
      <text class="label" x="5" y="295">opacity 0 (hit)</text>

      <rect id="hidden" x="115" y="215" width="70" height="60" fill="gray" visibility="hidden"/>
      <rect id="hidden-all" x="135" y="235" width="30" height="20" fill="gray" visibility="hidden"
        pointer-events="all"/>
      <text class="label" x="105" y="295">hidden, inner: all</text>

      <rect id="under" x="215" y="215" width="70" height="60" fill="lightsteelblue"/>
      <rect id="cover" x="215" y="215" width="70" height="30" fill="steelblue" fill-opacity="0.5"
        pointer-events="none"/>
      <text class="label" x="205" y="295">pointer-events none</text>

      <rect id="box-target" x="320" y="225" width="20" height="20" fill="none" stroke="darkgreen"
        stroke-width="2" pointer-events="bounding-box"/>
      <circle id="box-circle" cx="365" cy="255" r="20" fill="darkgreen" pointer-events="bounding-box"/>
      <text class="label" x="305" y="295">bounding-box</text>

      <line id="thin" x1="15" y1="350" x2="185" y2="350" stroke="black" stroke-width="0.5"/>
      <text class="label" x="5" y="395">thin line (tolerance)</text>

      <g id="turned" transform="rotate(20 300 350)">
        <rect id="rotated" x="250" y="330" width="100" height="40" fill="coral"/>
        <svg id="inner" x="330" y="330" width="40" height="40" viewBox="0 0 10 10">
          <circle id="nested" cx="5" cy="5" r="4" fill="indigo"/>
        </svg>
      </g>
      <text class="label" x="205" y="395">transforms, nested svg</text>
    </svg>
    """##
}

/// An element that a point hits.
private struct Hit {
  /// The tag name of the element with its `id` or its classes.
  let name: String
  /// What the outline shows of the element, if it isn't the element's own bounding box.
  let note: String?
}
