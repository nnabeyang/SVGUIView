public import SVGUIView
public import SwiftUI

#if canImport(UIKit)
/// The protocol of SwiftUI for a view of UIKit, or of AppKit on a Mac.
public typealias _PlatformViewRepresentable = UIViewRepresentable
#else
/// The protocol of SwiftUI for a view of AppKit, or of UIKit on the other platforms.
public typealias _PlatformViewRepresentable = NSViewRepresentable
#endif

/// A SwiftUI view that displays a single SVG image.
///
/// The view parses its SVG data off the main actor, so that a larger document
/// doesn't block the main actor. It shows the image when the data is parsed,
/// and when the data changes, it keeps showing the previous image until the new
/// data is parsed.
///
/// An app that changes the document creates an `SVGDocument` that it keeps,
/// and gives it to the view with ``init(document:contentMode:)``.
///
/// The view takes its rendering settings from
/// ``SwiftUICore/EnvironmentValues/svgViewConfiguration``.
public struct SVGView: _PlatformViewRepresentable {
  /// The SVG data that the view displays, or the file that it's read from.
  enum Content: Equatable {
    /// SVG data, with the URL that its relative URLs are relative to.
    case data(Data, baseURL: URL?)
    case file(URL)
    /// A document that the app keeps.
    case document(SVGDocument)

    static func == (lhs: Content, rhs: Content) -> Bool {
      switch (lhs, rhs) {
      case (.data(let data, let baseURL), .data(let otherData, let otherBaseURL)):
        data == otherData && baseURL == otherBaseURL
      case (.file(let url), .file(let otherURL)): url == otherURL
      case (.document(let document), .document(let otherDocument)): document === otherDocument
      default: false
      }
    }
  }

  let content: Content
  let contentMode: SwiftUI.ContentMode

  /// Creates a view that displays the given SVG data.
  ///
  /// - Parameters:
  ///   - data: The SVG data to display.
  ///   - baseURL: The URL that the document's relative URLs are relative to,
  ///     which is usually the URL of the file that the data was read from, or
  ///     `nil` if the document reads no other files.
  ///   - contentMode: How the image fits into the view's bounds.
  public init(data: Data, baseURL: URL? = nil, contentMode: SwiftUI.ContentMode = .fit) {
    content = .data(data, baseURL: baseURL)
    self.contentMode = contentMode
  }

  /// Creates a view that displays the SVG file at the given URL.
  ///
  /// The view reads the file off the main actor when it's shown, and reads it
  /// again only when the URL changes, also if the file changes. The document
  /// reads the files that it refers to relative to the URL, such as the images
  /// beside it, as the configuration's `externalResources` allows.
  ///
  /// - Parameters:
  ///   - url: The URL of an SVG file. If it cannot be read, the view is empty.
  ///   - contentMode: How the image fits into the view's bounds.
  public init(contentsOf url: URL, contentMode: SwiftUI.ContentMode = .fit) {
    content = .file(url)
    self.contentMode = contentMode
  }

  /// Creates a view that displays a document that your app keeps, reads and
  /// changes.
  ///
  /// The view shows the changes of the document at its next rendering, and
  /// showing the view again doesn't parse the document again. Keep the
  /// document in the state of a view or in a model:
  ///
  /// ```swift
  /// struct BadgeView: View {
  ///   @State private var document = SVGDocument(data: badge)
  ///
  ///   var body: some View {
  ///     SVGView(document: document)
  ///     Button("Highlight") {
  ///       document.element(id: "star")?.setAttribute("fill", to: "gold")
  ///     }
  ///     Text(document.element(id: "star")?.attribute("fill") ?? "none")
  ///   }
  /// }
  /// ```
  ///
  /// `SVGDocument.load(_:baseURL:)` parses a larger document off the main
  /// actor. The document is `Observable`, so the text of the example changes
  /// with the document.
  ///
  /// The points and the rectangles of the document's elements are in the
  /// coordinates of the view, so the location of a gesture of the view finds
  /// the elements there:
  ///
  /// ```swift
  /// SVGView(document: document)
  ///   .onTapGesture { location in
  ///     Task { selected = await document.element(at: location, tolerance: 8) }
  ///   }
  /// ```
  ///
  /// One view shows a document at a time. When the document is in more than
  /// one view, the one that appeared last shows it, and the others keep the
  /// last image that they showed. When that view disappears, the one before
  /// it goes on.
  ///
  /// - Parameters:
  ///   - document: The document to display.
  ///   - contentMode: How the image fits into the view's bounds.
  public init(document: SVGDocument, contentMode: SwiftUI.ContentMode = .fit) {
    content = .document(document)
    self.contentMode = contentMode
  }

  public func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  #if canImport(UIKit)
  public func makeUIView(context _: Context) -> SVGUIView {
    SVGUIView()
  }

  public func updateUIView(_ uiView: SVGUIView, context: Context) {
    TextEditingEvents.updates += 1
    defer { TextEditingEvents.updates -= 1 }
    update(uiView, context: context)
  }

  public static func dismantleUIView(_ uiView: SVGUIView, coordinator: Coordinator) {
    TextEditingEvents.updates += 1
    defer { TextEditingEvents.updates -= 1 }
    uiView.endTextEditing()
    coordinator.cancel()
  }
  #else
  public func makeNSView(context _: Context) -> SVGUIView {
    SVGUIView()
  }

  public func updateNSView(_ nsView: SVGUIView, context: Context) {
    update(nsView, context: context)
  }

  public static func dismantleNSView(_: SVGUIView, coordinator: Coordinator) {
    coordinator.cancel()
  }
  #endif

  private func update(_ view: SVGUIView, context: Context) {
    view.contentMode = contentMode.asUIView()
    view.configuration = context.environment.svgViewConfiguration
    view.onLinkTap = context.environment.svgLinkTap
    #if canImport(UIKit)
    context.coordinator.updateTextEditing(of: view, in: context.environment)
    #endif
    // A document is shown at once, with the configuration.
    context.coordinator.load(content, into: view)
  }

  /// Loads the content of the view into its SVGUIView, off the main actor.
  @MainActor
  public final class Coordinator {
    /// The content that the coordinator loads or loaded last.
    private var content: Content?
    /// The loading in progress, which loading other content cancels.
    private(set) var task: Task<Void, Never>?
    #if canImport(UIKit)
    /// The actions for the editing of text.
    private let textEditingEvents = TextEditingEvents()

    /// Gives the view the state of the editing and the actions of the environment.
    func updateTextEditing(of uiView: SVGUIView, in environment: EnvironmentValues) {
      textEditingEvents.onChange = environment.svgTextChange
      textEditingEvents.onEnd = environment.svgTextEditingEnd
      // The view tells of the end of an editing that another state ends.
      if uiView.onTextChange == nil {
        uiView.onTextChange = { [textEditingEvents] in textEditingEvents.send(.change($0)) }
        uiView.onTextEditingEnd = { [textEditingEvents] in textEditingEvents.send(.end($0)) }
      }
      // Assigning the same state does nothing.
      uiView.textEditingState = environment.svgTextEditing
    }
    #endif

    /// Starts loading the content, unless it's the content that the coordinator already loads.
    func load(_ content: Content, into uiView: SVGUIView) {
      // The SwiftUI view is updated whenever its parent's body is, mostly with the same content.
      guard content != self.content else { return }
      self.content = content
      cancel()
      switch content {
      case .data(let data, let baseURL):
        task = Task { [weak uiView] in
          guard !Task.isCancelled else { return }
          await uiView?.setData(data, baseURL: baseURL)
        }
      case .file(let url):
        task = Task { [weak uiView] in
          let data = await Self.read(url)
          guard !Task.isCancelled else { return }
          await uiView?.setData(data, baseURL: url)
        }
      case .document(let document):
        uiView.document = document
      }
    }

    /// Stops the loading in progress.
    func cancel() {
      task?.cancel()
      task = nil
    }

    /// Reads a file off the main actor, or returns empty data if it can't be read.
    @concurrent
    nonisolated private static func read(_ url: URL) async -> Data {
      (try? Data(contentsOf: url)) ?? Data()
    }
  }

  #if canImport(UIKit)
  /// Takes the size that SwiftUI proposes, and the size of the document in a dimension without a proposal.
  ///
  /// Otherwise SwiftUI keeps the view at least as large as the document, whose size is the view's intrinsic
  /// content size, and the view doesn't fit in a smaller frame.
  public func sizeThatFits(_ proposal: ProposedViewSize, uiView: SVGUIView, context _: Context) -> CGSize? {
    size(of: uiView, for: proposal)
  }
  #else
  /// Takes the size that SwiftUI proposes, and the size of the document in a dimension without a proposal.
  ///
  /// Otherwise SwiftUI keeps the view at least as large as the document, whose size is the view's intrinsic
  /// content size, and the view doesn't fit in a smaller frame.
  public func sizeThatFits(_ proposal: ProposedViewSize, nsView: SVGUIView, context _: Context) -> CGSize? {
    size(of: nsView, for: proposal)
  }
  #endif

  private func size(of view: SVGUIView, for proposal: ProposedViewSize) -> CGSize {
    let documentSize = view.intrinsicContentSize
    return CGSize(
      width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? documentSize.width,
      height: proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? documentSize.height)
  }
}

#if canImport(UIKit)
/// Performs the actions of a view for the editing of text, after SwiftUI updated its views.
///
/// The editing can end while SwiftUI updates or removes a view, which commits the characters that the keyboard
/// composes. An action that changes the state of a view then would change it during the update.
@MainActor
final class TextEditingEvents {
  enum Event {
    case change(SVGTextChange)
    case end(SVGDocument.Element)
  }

  /// The number of the updates of the SVG views in progress. A view that is updated can take the document of another
  /// one, and end its editing.
  static var updates = 0
  var onChange: (@MainActor (SVGTextChange) -> Void)?
  var onEnd: (@MainActor (SVGDocument.Element) -> Void)?
  /// The events that wait for the end of the update, in their order.
  private var waiting = [Event]()

  func send(_ event: Event) {
    guard Self.updates > 0 || !waiting.isEmpty else {
      perform(event)
      return
    }
    waiting.append(event)
    guard waiting.count == 1 else { return }
    Task {
      while let event = waiting.first {
        // The event waits until its action returns, so that one that the action causes comes after the others.
        perform(event)
        waiting.removeFirst()
      }
    }
  }

  private func perform(_ event: Event) {
    switch event {
    case .change(let change): onChange?(change)
    case .end(let element): onEnd?(element)
    }
  }
}
#endif

extension SwiftUI.ContentMode {
  /// Returns the content mode of an SVGUIView that corresponds to this content mode.
  ///
  /// `fit` becomes `scaleAspectFit` and `fill` becomes `scaleAspectFill`.
  func asUIView() -> SVGUIView.ContentMode {
    switch self {
    case .fit:
      return .scaleAspectFit
    case .fill:
      return .scaleAspectFill
    }
  }
}

private struct SVGViewConfigurationKey: EnvironmentKey {
  static let defaultValue: SVGUIViewConfiguration = .init()
}

private struct SVGLinkTapKey: EnvironmentKey {
  static let defaultValue: (@MainActor (SVGUIView.Link) -> Void)? = nil
}

#if canImport(UIKit)
private struct SVGTextEditingKey: EnvironmentKey {
  static let defaultValue: SVGTextEditing? = nil
}

private struct SVGTextChangeKey: EnvironmentKey {
  static let defaultValue: (@MainActor (SVGTextChange) -> Void)? = nil
}

private struct SVGTextEditingEndKey: EnvironmentKey {
  static let defaultValue: (@MainActor (SVGDocument.Element) -> Void)? = nil
}
#endif

extension View {
  /// Adds an action to perform when a person taps a link in an
  /// ``SVGView/SVGView`` in this view.
  ///
  /// Without an action, tapping a link does nothing. The view never opens a
  /// link itself, since a document can link to anything. Check the link in
  /// the action, and open it if your app should:
  ///
  /// ```swift
  /// @Environment(\.openURL) private var openURL
  ///
  /// var body: some View {
  ///   SVGView(contentsOf: url)
  ///     .onSVGLinkTap { link in
  ///       guard let url = link.url, url.scheme == "https" else { return }
  ///       openURL(url)
  ///     }
  /// }
  /// ```
  ///
  /// The action isn't performed for a link to an animation of the document,
  /// which a tap begins.
  ///
  /// - Parameter action: The action, which receives the link.
  public func onSVGLinkTap(_ action: @escaping @MainActor (SVGUIView.Link) -> Void) -> some View {
    environment(\.svgLinkTap, action)
  }

  #if canImport(UIKit)
  /// Edits text in the ``SVGView/SVGView`` instances in this view with the
  /// state of an editing.
  ///
  /// `begin(_:selecting:)` of the state begins the editing of a `text` element
  /// of a document that one of the views shows. Without this modifier, it
  /// returns `false`. The views need a document that your app keeps, with
  /// ``SVGView/SVGView/init(document:contentMode:)``.
  ///
  /// ```swift
  /// @State private var editing = SVGTextEditing()
  ///
  /// var body: some View {
  ///   SVGView(document: document)
  ///     .svgTextEditing(editing)
  ///   Button("Edit the title") {
  ///     guard let title = document.element(id: "title") else { return }
  ///     Task { await editing.begin(title) }
  ///   }
  /// }
  /// ```
  ///
  /// - Parameter editing: The state of the editing, or `nil` to edit no text.
  ///   Another state ends the editing of the one before.
  public func svgTextEditing(_ editing: SVGTextEditing?) -> some View {
    environment(\.svgTextEditing, editing)
  }

  /// Adds an action to perform when the text that is edited in an
  /// ``SVGView/SVGView`` in this view changes, such as to undo the change.
  ///
  /// The action is performed once for each change that a person makes to the
  /// text, and for each change of the attributes of its characters. Characters
  /// that the keyboard marks while they're composed, such as Japanese before
  /// it's converted, change the text once, when they're committed. It isn't
  /// performed for the changes that your app makes to the element, such as
  /// undoing.
  ///
  /// ```swift
  /// SVGView(document: document)
  ///   .svgTextEditing(editing)
  ///   .onSVGTextChange { change in
  ///     undoManager?.registerUndo(withTarget: change.element.document) { _ in
  ///       change.element.setStyledText(change.oldText, selecting: change.oldSelection)
  ///     }
  ///   }
  /// ```
  ///
  /// - Parameter action: The action, which receives the change.
  public func onSVGTextChange(_ action: @escaping @MainActor (SVGTextChange) -> Void) -> some View {
    environment(\.svgTextChange, action)
  }

  /// Adds an action to perform when the editing of text in an
  /// ``SVGView/SVGView`` in this view ends, such as to remove a text that was
  /// left empty.
  ///
  /// The action is also performed after the view disappeared, when the actions
  /// of `onChange(of:)` no longer are, and after the action of
  /// ``onSVGTextChange(_:)`` for the characters that the end of the editing
  /// commits.
  ///
  /// ```swift
  /// SVGView(document: document)
  ///   .svgTextEditing(editing)
  ///   .onSVGTextEditingEnd { element in
  ///     if element.textContent.isEmpty { element.remove() }
  ///   }
  /// ```
  ///
  /// Removing the element from the document ends its editing too, and the action receives the element that was removed.
  ///
  /// - Parameter action: The action, which receives the `text` element.
  public func onSVGTextEditingEnd(_ action: @escaping @MainActor (SVGDocument.Element) -> Void) -> some View {
    environment(\.svgTextEditingEnd, action)
  }
  #endif
}

extension EnvironmentValues {
  /// The action to perform when a person taps a link in an SVG view.
  var svgLinkTap: (@MainActor (SVGUIView.Link) -> Void)? {
    get { self[SVGLinkTapKey.self] }
    set { self[SVGLinkTapKey.self] = newValue }
  }

  #if canImport(UIKit)
  /// The state of the editing of text in the SVG views.
  var svgTextEditing: SVGTextEditing? {
    get { self[SVGTextEditingKey.self] }
    set { self[SVGTextEditingKey.self] = newValue }
  }

  /// The action to perform when the text that is edited in an SVG view changes.
  var svgTextChange: (@MainActor (SVGTextChange) -> Void)? {
    get { self[SVGTextChangeKey.self] }
    set { self[SVGTextChangeKey.self] = newValue }
  }

  /// The action to perform when the editing of text in an SVG view ends.
  var svgTextEditingEnd: (@MainActor (SVGDocument.Element) -> Void)? {
    get { self[SVGTextEditingEndKey.self] }
    set { self[SVGTextEditingEndKey.self] = newValue }
  }
  #endif

  /// The rendering settings for ``SVGView/SVGView`` instances in this
  /// environment.
  public var svgViewConfiguration: SVGUIViewConfiguration {
    get { self[SVGViewConfigurationKey.self] }
    set { self[SVGViewConfigurationKey.self] = newValue }
  }
}
