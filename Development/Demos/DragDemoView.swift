import SVGUIView
import SVGView
import SwiftUI

/// The demonstration of dragging a shape of a document of many elements, as an app that edits shapes does.
struct DragDemo: Hashable {}

/// Moves a handle on top of a document of many shapes while a finger drags it, by changing the `transform` attribute
/// of the handle through the document API at every movement of the finger. A drag begins when the hit test of the
/// document, `element(at:tolerance:)`, finds the handle or an element in it where the finger touched.
///
/// A view shows a change of its document a frame or more after the app makes it, since the rendering returns to the
/// main thread before it's shown. So while the finger drags, the demonstration hides the handle of the document and
/// moves a stand-in instead, as apps that edit shapes do. The stand-in shows the image of the handle that
/// `takeSnapshot(scale:)` renders, with its gradient and its stroke, and goes when `waitUntilDisplayed()` tells that
/// the view shows the handle where the drag ended. Turning the stand-in off shows how the view follows the changes by
/// itself.
struct DragDemoView: View {
  /// The numbers of shapes to choose from.
  private static let counts = [500, 2000, 5000]
  @State private var count = 2000
  @State private var usesStandIn = true
  /// The document with its handle, or `nil` until it's loaded.
  @State private var handle: DraggedHandle?
  /// Whether a finger drags on the view, which also ends when the system cancels the drag.
  @GestureState private var isDragging = false

  var body: some View {
    VStack(spacing: 12) {
      Picker("Shapes", selection: $count) {
        ForEach(Self.counts, id: \.self) { Text("\($0) shapes") }
      }
      .pickerStyle(.segmented)
      .padding(.horizontal)

      Toggle("Move a stand-in while dragging", isOn: $usesStandIn)
        .padding(.horizontal)

      ZStack {
        if let handle {
          picture(of: handle)
        }
      }
      .modifier(Pane(title: "SVGView", size: 1, isVisible: true))
      .padding(.horizontal)

      HandleStatus(handle: handle)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal)
    }
    .padding(.vertical)
    .navigationTitle("Drag a Shape")
    .navigationBarTitleDisplayMode(.inline)
    .task(id: count) {
      handle = nil
      let document = await SVGDocument.load(Self.svg(count: count))
      guard !Task.isCancelled else { return }
      handle = DraggedHandle(document)
    }
  }

  private func picture(of handle: DraggedHandle) -> some View {
    SVGView(document: handle.document)
      .overlay { StandInView(handle: handle) }
      // The stand-in shows only the part of the handle that the view shows.
      .clipped()
      // The drag begins when the finger touches, so that the handle doesn't lag behind the finger by the distance that
      // begins a drag otherwise.
      .gesture(
        DragGesture(minimumDistance: 0)
          .updating($isDragging) { _, isDragging, _ in isDragging = true }
          .onChanged { handle.drag(from: $0.startLocation, to: $0.location, usesStandIn: usesStandIn) }
          .onEnded { _ in handle.endDrag() }
      )
      .onChange(of: isDragging) {
        // A drag that the system cancels ends without `onEnded`.
        if !isDragging { handle.endDrag() }
      }
      .onGeometryChange(for: CGSize.self, of: \.size) { _ in
        // At another size, the view places the document again, so the stand-in would be in the wrong place.
        handle.cancelDrag()
      }
      .accessibilityElement()
      .accessibilityIdentifier("Picture")
  }

  /// The columns of the shapes, each 20 units wide.
  private static let columns = 50

  /// A document of rectangles and curves in turn, in groups of 50, with a handle of a circle and a cross on top of
  /// them.
  private static func svg(count: Int) -> Data {
    let height = (count + columns - 1) / columns * 20
    var text = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 \#(height)">"#
    text += "<style>.a{stroke:#333;stroke-width:1}.b{fill:none;stroke:#c33}g>path{stroke-linecap:round}</style>"
    for index in 0..<count {
      if index % 50 == 0 { text += "<g>" }
      let x = index % columns * 20 + 4
      let y = index / columns * 20 + 2
      if index.isMultiple(of: 2) {
        text += #"<rect class="a" x="\#(x)" y="\#(y)" width="12" height="12" fill="teal"/>"#
      } else {
        text += #"<path class="b" d="M\#(x) \#(y + 8)C\#(x + 2) \#(y - 4) \#(x + 6) \#(y + 20) \#(x + 8) \#(y + 8)"/>"#
      }
      if index % 50 == 49 || index == count - 1 { text += "</g>" }
    }
    let y = height / 2
    text += ##"<radialGradient id="glow"><stop offset="0" stop-color="#ffd0d0"/><stop offset="1" stop-color="red"/>"##
    text += "</radialGradient>"
    text += #"<g id="handle" opacity="0.85"><circle cx="500" cy="\#(y)" r="57" fill="url(#glow)" stroke="darkred" "#
    text += #"stroke-width="6"/><path d="M475 \#(y)H525M500 \#(y - 25)V\#(y + 25)" stroke="white" stroke-width="8" "#
    text += #"stroke-linecap="round"/></g>"#
    text += "</svg>"
    return Data(text.utf8)
  }
}

/// The image that moves with the finger over the document. It reads the drag in a view of its own, so that a movement
/// of the finger updates only this.
private struct StandInView: View {
  let handle: DraggedHandle

  var body: some View {
    if let standIn = handle.standIn {
      Image(decorative: standIn.image, scale: 1)
        .resizable()
        .frame(width: standIn.frame.width, height: standIn.frame.height)
        .position(x: standIn.frame.midX, y: standIn.frame.midY)
        .allowsHitTesting(false)
    }
  }
}

/// Where the handle is in the document, and how often the document changed.
private struct HandleStatus: View {
  let handle: DraggedHandle?

  var body: some View {
    let offset = handle?.offset ?? .zero
    VStack {
      Text("Drag the red handle to move it.")
      // The text stays on one line, since the view of the document would get another size with another line.
      Text("Moved by \(Int(offset.x.rounded())), \(Int(offset.y.rounded())). Changes: \(handle?.changes ?? 0)")
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityIdentifier("Handle Status")
    }
  }
}

/// A document with a handle, which moves by the movement of the finger since it touched.
@MainActor
@Observable
private final class DraggedHandle {
  /// The image of the handle that moves with the finger, and where it is in the view.
  struct StandIn {
    let image: CGImage
    var frame: CGRect
  }

  /// A drag of a finger on the view.
  private struct Drag {
    /// Where the finger touched the view, and where it is.
    let touch: CGPoint
    var location: CGPoint
    /// Where the handle was when the finger touched.
    let start: CGPoint
    /// The points of the view in a unit of the document once the finger has the handle, or `nil` before the hit test
    /// tells, or if the finger touched something else.
    var scale: CGFloat?
  }

  let document: SVGDocument
  /// Where the handle is, from its place in the document, in the user units of the document.
  private(set) var offset = CGPoint.zero
  /// How often the document changed.
  private(set) var changes = 0
  /// What moves instead of the handle, or `nil` while the document shows the handle.
  private(set) var standIn: StandIn?

  @ObservationIgnored private let element: SVGDocument.Element?
  @ObservationIgnored private var drag: Drag?
  /// Finds whether the finger touched the handle.
  @ObservationIgnored private var grabbing: Task<Void, Never>?
  /// Makes the stand-in when a drag begins, or `nil` when that is done.
  @ObservationIgnored private var preparing: Task<Void, Never>?
  /// Removes the stand-in after the view shows the handle where the drag ended.
  @ObservationIgnored private var hiding: Task<Void, Never>?

  init(_ document: SVGDocument) {
    self.document = document
    element = document.element(id: "handle")
  }

  /// Follows a finger that touched a point of the view and is at another.
  func drag(from touch: CGPoint, to location: CGPoint, usesStandIn: Bool) {
    if drag == nil {
      drag = Drag(touch: touch, location: location, start: offset)
      grab(at: touch, usesStandIn: usesStandIn)
    } else {
      drag?.location = location
      follow()
    }
  }

  /// Leaves the handle where the finger was last. A drag that has ended doesn't end again.
  func endDrag() {
    guard let ended = drag else { return }
    grabbing?.cancel()
    drag = nil
    guard ended.scale != nil, preparing != nil || standIn != nil else { return }
    hiding = Task {
      // A short drag can end before the stand-in takes the place of the handle.
      await preparing?.value
      guard !Task.isCancelled else { return }
      showElement(true)
      // The stand-in goes when the view shows the handle.
      await document.waitUntilDisplayed()
      guard !Task.isCancelled else { return }
      standIn = nil
    }
  }

  /// Leaves the handle where it is and shows the one of the document at once. The finger moves nothing until it touches
  /// the view again.
  func cancelDrag() {
    grabbing?.cancel()
    drag?.scale = nil
    showDocumentHandle()
  }

  /// Begins to move the handle if the finger touched it. The document finds the element off the main thread, while the
  /// finger may move on. A finger on a thin edge of the handle picks it within the tolerance.
  private func grab(at touch: CGPoint, usesStandIn: Bool) {
    grabbing = Task {
      guard let element, let hit = await document.element(at: touch, tolerance: 8), isInHandle(hit),
        // The handle only moves, so its transform to the view has the scale of the document in the view.
        let scale = await element.transformToView()?.a, scale > 0, !Task.isCancelled
      else { return }
      drag?.scale = scale
      hiding?.cancel()
      if !usesStandIn {
        showDocumentHandle()
      } else if standIn != nil {
        // The stand-in of the drag before is still shown, which this drag moves on.
        showElement(false)
      } else if preparing == nil {
        // Until the stand-in is ready, the handle of the document follows the finger by itself.
        preparing = Task { await prepareStandIn(scale: scale) }
      }
      // The finger may have moved while the hit test ran.
      follow()
    }
  }

  /// Whether an element is the handle or in it.
  private func isInHandle(_ hit: SVGDocument.Element) -> Bool {
    sequence(first: hit, next: \.parent).contains { $0 == element }
  }

  /// Shows the handle of the document at once instead of the stand-in.
  private func showDocumentHandle() {
    preparing?.cancel()
    preparing = nil
    hiding?.cancel()
    standIn = nil
    showElement(true)
  }

  /// Renders the image of the handle for the stand-in, hides the handle of the document, which lags behind the
  /// stand-in while the finger drags, and shows the stand-in when the view shows the document without the handle.
  private func prepareStandIn(scale: CGFloat) async {
    // The image shows the handle with the changes until now, while the finger may move on.
    let rendered = offset
    let snapshot = try? await element?.takeSnapshot()
    guard !Task.isCancelled else { return }
    if let snapshot {
      showElement(false)
      await document.waitUntilDisplayed()
      guard !Task.isCancelled else { return }
      standIn = StandIn(
        image: snapshot.image,
        frame: snapshot.frame.offsetBy(dx: (offset.x - rendered.x) * scale, dy: (offset.y - rendered.y) * scale))
    }
    preparing = nil
  }

  /// Moves the handle of the document, and the stand-in, to where the finger is, once the finger has the handle.
  private func follow() {
    guard let drag, let scale = drag.scale else { return }
    let moved = CGPoint(
      x: drag.start.x + (drag.location.x - drag.touch.x) / scale,
      y: drag.start.y + (drag.location.y - drag.touch.y) / scale)
    standIn?.frame.origin.x += (moved.x - offset.x) * scale
    standIn?.frame.origin.y += (moved.y - offset.y) * scale
    offset = moved
    element?.setAttribute("transform", to: "translate(\(moved.x) \(moved.y))")
    changes += 1
  }

  /// Shows or hides the handle of the document, if it isn't already.
  private func showElement(_ shows: Bool) {
    guard let element, shows != (element.attribute("visibility") == nil) else { return }
    if shows {
      element.removeAttribute("visibility")
    } else {
      element.setAttribute("visibility", to: "hidden")
    }
    changes += 1
  }
}
