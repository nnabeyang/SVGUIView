public import SVGUIView
public import SwiftUI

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
public struct SVGView: UIViewRepresentable {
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

  public func makeUIView(context _: Context) -> SVGUIView {
    let uiView = SVGUIView()
    return uiView
  }

  public func updateUIView(_ uiView: SVGUIView, context: Context) {
    uiView.contentMode = contentMode.asUIView()
    uiView.configuration = context.environment.svgViewConfiguration
    uiView.onLinkTap = context.environment.svgLinkTap
    // A document is shown at once, with the configuration.
    context.coordinator.load(content, into: uiView)
  }

  public static func dismantleUIView(_ uiView: SVGUIView, coordinator: Coordinator) {
    uiView.endTextEditing()
    coordinator.cancel()
  }

  /// Loads the content of the view into its SVGUIView, off the main actor.
  @MainActor
  public final class Coordinator {
    /// The content that the coordinator loads or loaded last.
    private var content: Content?
    /// The loading in progress, which loading other content cancels.
    private(set) var task: Task<Void, Never>?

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

  /// Takes the size that SwiftUI proposes, and the size of the document in a dimension without a proposal.
  ///
  /// Otherwise SwiftUI keeps the view at least as large as the document, whose size is the view's intrinsic
  /// content size, and the view doesn't fit in a smaller frame.
  public func sizeThatFits(_ proposal: ProposedViewSize, uiView: SVGUIView, context _: Context) -> CGSize? {
    let documentSize = uiView.intrinsicContentSize
    return CGSize(
      width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? documentSize.width,
      height: proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? documentSize.height)
  }
}

extension SwiftUI.ContentMode {
  /// Returns the UIKit content mode that corresponds to this content mode.
  ///
  /// `fit` becomes `UIView.ContentMode.scaleAspectFit` and `fill` becomes
  /// `UIView.ContentMode.scaleAspectFill`.
  func asUIView() -> UIKit.UIView.ContentMode {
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
}

extension EnvironmentValues {
  /// The action to perform when a person taps a link in an SVG view.
  var svgLinkTap: (@MainActor (SVGUIView.Link) -> Void)? {
    get { self[SVGLinkTapKey.self] }
    set { self[SVGLinkTapKey.self] = newValue }
  }

  /// The rendering settings for ``SVGView/SVGView`` instances in this
  /// environment.
  public var svgViewConfiguration: SVGUIViewConfiguration {
    get { self[SVGViewConfigurationKey.self] }
    set { self[SVGViewConfigurationKey.self] = newValue }
  }
}
