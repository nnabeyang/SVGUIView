import SVGUIView
import SVGView
import SwiftUI
import UniformTypeIdentifiers

/// The demonstration of drawing on a document through the document API, and sharing the drawing as an SVG file, as
/// an app that edits shapes saves its work.
struct DrawDemo: Hashable {}

/// Draws a line where a finger drags, and puts a circle where it taps, by adding `path` and `circle` elements to a
/// document of 400 by 400 units. The share button writes the document as SVG with `svgData()`, which reads the
/// document, so that SwiftUI updates the button with every change. The Files app saves the file, and the viewer opens
/// it again with its file picker.
struct DrawDemoView: View {
  @State private var drawing = Drawing()
  /// The line that the finger draws, with its path data and where the finger went down.
  @State private var line: (element: SVGDocument.Element, data: String, start: CGPoint)?
  @State private var size = CGSize.zero

  var body: some View {
    VStack(spacing: 12) {
      Picker("Color", selection: $drawing.color) {
        ForEach(Drawing.colors, id: \.self) { color in
          Text(color.capitalized).tag(color)
        }
      }
      .pickerStyle(.segmented)
      .padding(.horizontal)

      // The view is square, as the document is, so that the white of the document fills it.
      SVGView(document: drawing.document)
        .gesture(
          DragGesture()
            .onChanged(draw)
            .onEnded { _ in line = nil }
            .exclusively(before: SpatialTapGesture().onEnded(putCircle))
        )
        .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
        .accessibilityElement()
        .accessibilityIdentifier("Picture")
        .modifier(Pane(title: "SVGView", size: 1, isVisible: true))
        .aspectRatio(1, contentMode: .fit)
        .padding(.horizontal)

      Text("Drag to draw a line, and tap to put a circle. Elements: \(drawing.elementCount)")
        .font(.footnote)
        .foregroundStyle(.secondary)

      Spacer(minLength: 0)
    }
    .padding(.vertical)
    .navigationTitle("Draw and Share")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button("Undo", systemImage: "arrow.uturn.backward") { drawing.undo() }
          .disabled(drawing.elementCount == 0)
        Button("Clear", systemImage: "trash") { drawing.clear() }
          .disabled(drawing.elementCount == 0)
        ShareLink(
          item: DrawingFile(data: drawing.document.svgData()),
          preview: SharePreview("Drawing.svg", image: Image(systemName: "scribble")))
      }
    }
  }

  /// Adds a line from where the finger went down, or makes the one that it draws longer.
  private func draw(_ drag: DragGesture.Value) {
    let coordinates = Self.coordinates(documentPoint(drag.location))
    // A line of a drag that was cancelled is another one.
    if var line, line.start == drag.startLocation {
      line.data += "L" + coordinates
      line.element.setAttribute("d", to: line.data)
      self.line = line
    } else {
      let data = "M" + Self.coordinates(documentPoint(drag.startLocation)) + "L" + coordinates
      line = drawing.add(
        "path",
        attributes: [
          ("d", data), ("fill", "none"), ("stroke", drawing.color), ("stroke-width", "4"),
          ("stroke-linecap", "round"), ("stroke-linejoin", "round"),
        ]
      ).map { ($0, data, drag.startLocation) }
    }
  }

  private func putCircle(_ tap: SpatialTapGesture.Value) {
    let point = documentPoint(tap.location)
    _ = drawing.add(
      "circle",
      attributes: [("cx", Self.number(point.x)), ("cy", Self.number(point.y)), ("r", "12"), ("fill", drawing.color)])
  }

  /// A point of the view in the coordinates of the document, which the view fits in its bounds.
  private func documentPoint(_ point: CGPoint) -> CGPoint {
    let scale = min(size.width, size.height) / 400
    guard scale > 0 else { return .zero }
    let origin = CGPoint(x: (size.width - 400 * scale) / 2, y: (size.height - 400 * scale) / 2)
    return CGPoint(x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale)
  }

  private static func coordinates(_ point: CGPoint) -> String {
    number(point.x) + " " + number(point.y)
  }

  /// A number of the path data, rounded to a tenth.
  private static func number(_ value: CGFloat) -> String {
    let rounded = (value * 10).rounded() / 10
    return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
  }
}

/// The document that the demonstration draws on, and the elements that it added, which undo removes.
@MainActor
@Observable
final class Drawing {
  /// The colors to draw with, as SVG color keywords.
  static let colors = ["black", "crimson", "royalblue"]

  /// The document of 400 by 400 units on white.
  let document = SVGDocument(
    data: Data(
      #"""
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400">
        <title>Drawing</title>
        <rect width="400" height="400" fill="white"/>
      </svg>
      """#.utf8))

  var color = colors[0]
  /// The elements that the drawing added, in the order that they were added.
  private var elements = [SVGDocument.Element]()
  /// How many elements the drawing has.
  var elementCount: Int { elements.count }

  /// Adds an element with the attributes to the document, and returns it, or `nil` if the document has no root.
  func add(_ name: String, attributes: [(String, String)]) -> SVGDocument.Element? {
    guard let root = document.rootElement else { return nil }
    let element = document.createElement(name)
    for (name, value) in attributes {
      element.setAttribute(name, to: value)
    }
    try? root.append(element)
    elements.append(element)
    return element
  }

  func undo() {
    elements.popLast()?.remove()
  }

  func clear() {
    for element in elements {
      element.remove()
    }
    elements.removeAll()
  }
}

/// An SVG file of a drawing, which the share sheet saves.
private struct DrawingFile: Transferable {
  let data: Data

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .svg) { $0.data }
      .suggestedFileName("Drawing.svg")
  }
}
