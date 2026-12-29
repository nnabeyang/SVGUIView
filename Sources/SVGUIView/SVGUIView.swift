import SVGCore
import SVGRenderCG
import SVGRenderLayer
public import UIKit
import os

/// A view that displays a single SVG image.
///
/// The view parses SVG data and renders it in a background task. Assign new data
/// to ``data`` to change the displayed image. The view renders again when its
/// size or its `contentMode` changes, and a new rendering stops the one in
/// progress. A change of ``document`` doesn't stop it: the view renders the
/// change after it. Releasing the view stops its rendering too.
///
/// With a ``SVGUIViewConfiguration/animation`` other than
/// ``SVGUIViewConfiguration/AnimationMode/none``, the view plays the animations
/// of its document, and ``play()``, ``pause()`` and ``seek(to:)`` control
/// them. The animations don't advance while the view isn't in a window, is
/// hidden or has no size, or while the app is in the background, and they stop
/// after the time at which the document doesn't change any more. While its
/// animations play, the view shows its document in layers of its layer,
/// instead of in one image. It does the same while an app changes the document
/// continuously, such as while a finger drags a shape. Otherwise, such as when
/// the animations are paused or have ended, it shows the image that
/// ``takeSnapshot(rect:at:scale:)`` renders for the time.
public class SVGUIView: UIView {
  /// How far the view has shown its document, which it shares with the document, or has a copy of while another view
  /// shows the document.
  private var presentation: DocumentPresentation
  /// The context of the document, with the values that the view finds in it.
  private var loaded: LoadedDocument {
    get { presentation.loaded }
    set {
      presentation.loaded = newValue
      contextDidChange()
    }
  }
  private(set) var baseContext: SVGBaseContext {
    get { loaded.context }
    set { loaded = LoadedDocument(context: newValue) }
  }
  /// The document that the view displays, which an app reads and changes.
  ///
  /// The view shows the changes at its next rendering. Assigning new ``data``
  /// replaces the document.
  ///
  /// Assign a document that your app keeps, such as one that it creates with
  /// ``SVGDocument/init(data:baseURL:)``, to show it without parsing it again:
  ///
  /// ```swift
  /// let document = await SVGDocument.load(data)
  /// svgView.document = document
  /// ```
  ///
  /// One view shows a document at a time. Another view that displayed the
  /// document keeps its last image, and this view goes on from there, with the
  /// changes and at the time of the animations. A view that isn't in a window
  /// doesn't take the document from one that is until it enters a window. When
  /// this view leaves its window or displays another document, a view that
  /// displayed the document before and is still in a window shows it again.
  public var document: SVGDocument {
    get { storedDocument }
    set {
      // A document replaces the data that `setData(_:)` is parsing.
      loadGeneration += 1
      guard newValue !== storedDocument || !holdsDocument && canTake(newValue) else { return }
      if newValue !== storedDocument { storedData = nil }
      show(newValue)
    }
  }
  private var storedDocument: SVGDocument
  /// Whether the view is the one that shows its document, and no other view has taken it.
  var holdsDocument: Bool { storedDocument.host === self }
  /// The elements whose transform or opacity can change, which get layers of their own.
  private var promoted: Set<ElementID> { loaded.promoted }
  /// The elements whose painting changes in other ways, which tells the layers that frames paint again.
  private var painting: Set<ElementID> { loaded.painting }
  /// The CSS animations whose ends tasks wait for, which ``SVGDocument/Animation/finished()`` adds, with the tokens
  /// that the cancellations of the tasks find them by.
  private(set) var finishWaiters = [(token: Int, id: CSSAnimationID, continuation: CheckedContinuation<Void, Never>)]()
  /// The token of the next task that waits for a CSS animation.
  private var nextFinishWaiterToken = 0
  /// The tasks that wait until the view shows the changes of its document, which ``waitUntilDisplayed()`` and
  /// ``SVGDocument/waitUntilDisplayed()`` add.
  private(set) var displayWaiters = [DisplayWaiter]()
  /// The token of the next task that waits until the view shows the changes of its document.
  private var nextDisplayWaiterToken = 0
  /// The count of the context that the latest rendering that finished rendered, which the view shows, or keeps the
  /// image before if the rendering failed.
  private var shownContextGeneration = 0
  /// Whether the changes of the document are applied soon for the tasks that wait for the CSS animations.
  private var appliesChangesForWaiters = false
  /// The time in seconds after which the document doesn't change, where the animations stop advancing, which is
  /// infinite for animations that don't end.
  private var animationEnd: Double {
    animatedImages.isEmpty ? loaded.animationEnd : max(loaded.animationEnd, animatedImages.end)
  }
  /// Counts the data that the view loads, so that the data that ``setData(_:)`` parses isn't shown if newer data was
  /// given meanwhile.
  private var loadGeneration = 0
  /// The rendering in progress, which a new rendering and the release of the view cancel.
  private(set) var renderingTask: Task<Void, Never>?
  /// The settings that control background rendering and the animations.
  ///
  /// Changing the ``SVGUIViewConfiguration/animation`` mode plays or pauses
  /// the animations. Changing it to ``SVGUIViewConfiguration/AnimationMode/none``
  /// also moves them back to time zero.
  public var configuration: SVGUIViewConfiguration = .init() {
    didSet {
      if configuration.animation != oldValue.animation {
        switch configuration.animation {
        case .none:
          isPlaying = false
          currentTime = .zero
        case .play:
          isPlaying = true
        case .paused:
          isPlaying = false
        }
      }
      if configuration.externalResources != oldValue.externalResources {
        // The style sheets in other files are read again from the files that the view reads now.
        if baseContext.hasExternalStyleSheets {
          baseContext = baseContext.unresolvingExternalStyleSheets(at: displayedTime.seconds)
        }
        presentation.externalResources = configuration.externalResources
        setNeedsDisplay()
      }
      updatePlayback()
    }
  }
  static let logger = Logger(subsystem: "com.github.nnabeyang.SVGUIView", category: "main")
  /// Records each rendering as a "Render" interval, and each frame that a slower rendering skips as a "Skipped frame"
  /// event, which Instruments and the metrics of XCTest measure. A rendering records its stages as "Style", "Build"
  /// and "Paint" intervals in it, and one into layers a "Plan" interval too, after a "Changes" interval that finds
  /// what changes of the document since the layers that the view shows make again.
  nonisolated static let signposter = OSSignposter(subsystem: "com.github.nnabeyang.SVGUIView", category: "Rendering")
  /// The size that the view last rendered at, so that it renders again when its size changes.
  private var renderedSize: CGSize?
  /// The size of the view at its last layout, which the text that is edited was placed for.
  private var laidOutSize: CGSize?
  /// Whether the view was marked for display since its last display. The layer can still need display after a display
  /// that shows nothing at once, so it doesn't tell this.
  private var awaitsDisplay = false
  /// Counts the renderings that the view starts, so that one that finishes after a newer one is not shown.
  private(set) var renderingGeneration = 0
  /// Whether the latest rendering hasn't finished yet.
  private(set) var isRendering = false
  /// The count of the latest rendering that the view showed, which benchmarks follow.
  private(set) var shownRenderingGeneration = 0
  /// Whether a frame of the animations waits for the rendering in progress, which shows the latest time when it
  /// starts, so that frames that come while rendering is slower are skipped.
  private var needsFrame = false
  /// Whether the document changed after the rendering in progress started, so that it's rendered again when that
  /// rendering ends.
  private var needsRendering = false
  /// Counts the contexts of the document, which the changes of the document and of its animations make, so that a
  /// rendering that started before the latest one is followed by one that shows it.
  private var contextGeneration = 0
  /// The render tree for hit testing, with what it's built for, which the hit tests share until the document, the
  /// view or the time changes.
  private var hitTesting: (key: HitTestingKey, tree: Task<RenderTree?, Never>, context: SVGBaseContext)?
  /// Counts the render trees that hit testing builds, which tests follow.
  private(set) var hitTestingTreeCount = 0
  /// How many times the view has taken in changes of the document, which tests read.
  private(set) var documentChangeCount = 0
  /// The nodes of the latest render tree for hit testing, with what it was built for and the context that it was built
  /// from, which the next tree reuses where the changes of the document since leave them as they are.
  private var hitTestingNodes: (inputs: HitTestingInputs, context: SVGBaseContext, nodes: RenderNodeCache)?
  /// The elements that the changes of the document made again since the context of the latest render tree for hit
  /// testing.
  private var hitTestingChanges = ChangedElements()
  /// Counts the render trees for hit testing that reuse the nodes of the tree before, which tests follow.
  private(set) var reusingHitTestingTreeCount = 0
  /// The context that the latest rendering that started shows.
  private var renderedContextGeneration = 0
  /// What the latest rendering that started depends on besides the context of the document.
  private var renderedInputs: RenderingInputs?
  /// What the layers that the view shows depend on besides the context of the document, or `nil` if it shows no
  /// layers.
  private var shownInputs: RenderingInputs?
  /// The context of the document that the layers that the view shows were rendered from, and its count.
  private var shownContext: (generation: Int, context: SVGBaseContext)?
  /// The elements that the changes of the document made again since the context of the latest rendering that
  /// finished, by the counts of the contexts that the changes made, which tell the next rendering what it can't
  /// reuse of the layers that the view shows.
  private var changeLog = [(generation: Int, elements: ChangedElements)]()
  /// Whether the document changes at every frame, as while an app drags a shape, where the view shows it in layers,
  /// so that it only paints the layers of the changed elements again, and only moves the layers of the elements whose
  /// transforms change.
  private(set) var isChangingContinuously = false
  /// The elements that changed while the document changes continuously, which get layers of their own.
  private var changingElements = Set<ElementID>()
  /// How many elements the changes of the tree add to `changingElements` at most, so that inserting a new element at
  /// every frame, as drawing does, doesn't make layers without end.
  static let maximumRestructuringElements = 64
  /// How many elements in `changingElements` the changes of the tree added.
  private var restructuringElementCount = 0
  /// The time of the latest change of the document.
  private var lastChange: ContinuousClock.Instant?
  /// Ends the continuous changes when the document doesn't change for a while.
  private var continuousChangesEnd: Task<Void, Never>?
  /// How long after a change another one makes the changes continuous, and how long after the last one they end,
  /// which tests shorten.
  var continuousChangeInterval: Duration = .milliseconds(300)
  /// The time of the animations that the latest rendering shows.
  private var renderedTime: Duration?
  /// Whether the latest rendering that started renders into layers, or `nil` before the first one.
  private var renderedInLayers: Bool?
  /// The layer that shows the layers of the document while the view can play animations.
  private let layerTreeHost: CALayer = {
    let layer = CALayer()
    layer.anchorPoint = .zero
    return layer
  }()
  /// The layers in the host, which the frames reuse.
  private lazy var layerTree = LayerTree(host: layerTreeHost)
  /// The layers that the view shows, whose contents the next frame shows where they don't change.
  private var shownLayers: RenderedContainer?
  /// The render nodes of the elements that make the same nodes at every time, of the frame that the view shows,
  /// which the next frame reuses.
  private(set) var shownNodes = RenderNodeCache()
  /// The document at the time of the frame that the view shows, which the next frame compares its animated values
  /// with, so that it isn't rendered if they're the same.
  private var shownStyled: SVGBaseContext?
  /// Counts the frames that weren't rendered since their animated values were the same as the frame before.
  private(set) var unchangedFrameCount = 0

  /// The time of the animations.
  ///
  /// The time starts at zero when the document is loaded, and advances while
  /// the view plays its animations. Assigning new ``data`` moves it back to
  /// zero, and a ``document`` that another view displayed goes on from the
  /// time in that view. It's zero in a view that plays no animations.
  public private(set) var currentTime: Duration {
    get { configuration.animation == .none ? .zero : presentation.time }
    set { presentation.time = newValue }
  }
  /// Whether the animations advance when the view can be seen, which ``play()`` and ``pause()`` change.
  private var isPlaying = false
  /// Whether the app is in the background, where the animations don't advance, and the GPU can't be used.
  private var isInBackground = false
  /// Whether the layers run the filters of the elements that are painted into layers of their own on the GPU, where it
  /// gives the same results as the CPU, which tests turn off to compare them.
  var runsFiltersOnGPU = true
  /// Whether every element with a filter is painted into a layer of its own, as if what it paints changed, which
  /// tests turn on to run all the filters of a document on the GPU.
  var paintsFiltersIntoOwnLayers = false
  /// Whether the view shows its document in layers while its animations don't play too, which tests and benchmarks
  /// turn on to render frames of a view that holds its animations in layers.
  var showsStillFramesInLayers = false
  /// How many layers that the view shows ran their filters on the GPU.
  var layersFilteredOnGPU: Int {
    shownLayers?.paintedContents.count(where: \.filteredOnGPU) ?? 0
  }
  /// The clock that advances the animations, which tests replace.
  var clock: any AnimationClock = DisplayLinkClock() {
    didSet {
      oldValue.isRunning = false
      oldValue.onFrame = nil
      startObservingClock()
      updatePlayback()
    }
  }
  /// Whether Reduce Motion is on, which tests replace.
  var isReduceMotionEnabled: () -> Bool = { UIAccessibility.isReduceMotionEnabled } {
    didSet { updatePlayback() }
  }
  /// The languages of the words that Replace… of the edit menu offers, first that of the keyboard, which tests
  /// replace.
  var spellingLanguages: () -> [String] = { [] }

  /// Creates a view that displays the SVG file at the given URL.
  ///
  /// The view's frame is sized to its ``intrinsicContentSize``.
  /// The URL becomes the view's ``baseURL``, so that the document reads the
  /// files that it refers to, such as the images beside it, as the
  /// configuration's ``SVGUIViewConfiguration/externalResources`` allows.
  ///
  /// - Parameter url: The URL of an SVG file. The file is read synchronously.
  /// - Returns: `nil` if the file cannot be read.
  public convenience init?(contentsOf url: URL) {
    guard let data = try? Data(contentsOf: url) else { return nil }
    self.init(data: data, baseURL: url)
  }

  init(frame: CGRect, baseContext: SVGBaseContext, data: Data = Data(), baseURL: URL? = nil) {
    storedData = data
    storedDocument = SVGDocument(loaded: LoadedDocument(context: baseContext), baseURL: baseURL)
    presentation = storedDocument.presentation
    super.init(frame: frame)
    // The default configuration plays the animations, which a change of the configuration doesn't start.
    isPlaying = configuration.animation == .play
    backgroundColor = .clear
    startObservingClock()
    observeNotifications()
    // A screen of another gamut shows colors outside sRGB in another way, and one of another scale has other pixels.
    registerForTraitChanges([UITraitDisplayGamut.self, UITraitDisplayScale.self]) { (view: SVGUIView, _) in
      view.setNeedsDisplay()
    }
    // The tint that colors the line under the marked characters is another color in another appearance.
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
      (view: SVGUIView, _) in
      view.textEditing.map(view.updateMarkColor(of:))
    }
    presentation.externalResources = configuration.externalResources
    storedDocument.host = self
    storedDocument.addViewer(self)
    linkTaps.attach(to: self)
    setNeedsDisplay()
  }

  /// Creates a view with the given frame that displays the given SVG data.
  ///
  /// - Parameters:
  ///   - frame: The frame rectangle for the view.
  ///   - data: The SVG data to display. Pass `nil` to create an empty view.
  ///   - baseURL: The URL that the document's relative URLs are relative to,
  ///     which is usually the URL of the file that the data was read from, or
  ///     `nil` if the document reads no other files.
  public convenience init(frame: CGRect, data: Data? = nil, baseURL: URL? = nil) {
    let data = data ?? Data()
    let baseContext = Self.parse(data)
    self.init(frame: frame, baseContext: baseContext, data: data, baseURL: baseURL)
  }

  /// Creates a view that displays the given SVG data.
  ///
  /// The view's frame is sized to its ``intrinsicContentSize``.
  ///
  /// - Parameter data: The SVG data to display.
  public convenience init(data: Data = Data()) {
    self.init(data: data, baseURL: nil)
  }

  /// Creates a view that displays the given SVG data, which refers to other
  /// files relative to a URL.
  ///
  /// The view's frame is sized to its ``intrinsicContentSize``.
  ///
  /// - Parameters:
  ///   - data: The SVG data to display.
  ///   - baseURL: The URL that the document's relative URLs are relative to,
  ///     which is usually the URL of the file that the data was read from, or
  ///     `nil` if the document reads no other files.
  public convenience init(data: Data, baseURL: URL?) {
    let baseContext = Self.parse(data)
    let size = baseContext.root?.size ?? .zero
    self.init(frame: .init(origin: .zero, size: size), baseContext: baseContext, data: data, baseURL: baseURL)
  }

  /// Parses SVG data, with the fonts of text styles that only UIKit provides.
  static func parse(_ data: Data) -> SVGBaseContext {
    _ = installTextStyleFonts
    return SVGParser.parse(data: data)
  }

  /// Parses SVG data off the main actor, with the values that the view finds in the document. The fonts of text
  /// styles are installed on the main actor before.
  @concurrent
  nonisolated static func load(_ data: Data) async -> LoadedDocument {
    await parseObserver?()
    return LoadedDocument(context: SVGParser.parse(data: data))
  }

  /// Called off the main actor where ``setData(_:)`` parses its data, which tests check, and hold to give other data
  /// meanwhile.
  @TaskLocal nonisolated static var parseObserver: (@Sendable () async -> Void)?

  /// The SVG data that the view displays, or `nil` if the app gave it a document.
  private var storedData: Data?

  /// The URL that the relative URLs of the document are relative to, or
  /// `nil` if the document reads no other files.
  ///
  /// It's the URL that ``init(contentsOf:)`` reads the document from, or the
  /// one given with the data to ``init(data:baseURL:)`` or
  /// ``setData(_:baseURL:)``, or the one of the ``document`` that the app
  /// gives the view. Setting ``data`` sets it to `nil`. The
  /// configuration's ``SVGUIViewConfiguration/externalResources`` decides which
  /// of the files that the document refers to the view reads.
  public var baseURL: URL? { presentation.baseURL }
  /// The text element that a person types into, and where the caret is, or `nil` if no text is edited.
  var textEditing: TextEditingSession?
  /// Called when a person taps a link of the document, or `nil`, the
  /// default, to do nothing.
  ///
  /// The view never opens a link itself, since a document can link to
  /// anything. Check the link in the handler, and open it if your app should:
  ///
  /// ```swift
  /// view.onLinkTap = { link in
  ///   guard let url = link.url, url.scheme == "https" else { return }
  ///   UIApplication.shared.open(url)
  /// }
  /// ```
  ///
  /// The handler isn't called for a link to an animation of the document,
  /// such as `<a href="#fade">` for an `<animate id="fade">`. A tap on it
  /// plays the animation, with or without a handler. See
  /// <doc:RespondingToLinks>.
  public var onLinkTap: ((Link) -> Void)?
  /// The gesture that finds the taps on links and on what begins and ends animations.
  let linkTaps = LinkTapRecognition()
  /// The object that the view tells when the editing of text begins, changes the text and ends.
  public weak var textEditingDelegate: (any SVGUIViewTextEditingDelegate)?
  /// The state of the editing of text that a SwiftUI app observes, or `nil`. Changing it ends the editing.
  package var textEditingState: SVGTextEditing? {
    didSet {
      if textEditingState !== oldValue { endTextEditing() }
    }
  }
  /// Called after the text that is edited changed, as the ``textEditingDelegate`` is.
  package var onTextChange: ((SVGTextChange) -> Void)?
  /// Called after the editing of an element ended, if it had begun.
  package var onTextEditingEnd: ((SVGDocument.Element) -> Void)?
  /// Whether a person can change the attributes of the text that is edited with the edit menu and the keyboard, such
  /// as bold with ⌘B, as `allowsEditingTextAttributes` lets them in a text view. It's `false` by default, and an app
  /// can always change them with ``setTextAttribute(_:to:in:)``.
  public var allowsEditingTextAttributes = false
  /// The SVG images of the document whose animations change them.
  private var animatedImages: AnimatedImages {
    get { presentation.animatedImages }
    set { presentation.animatedImages = newValue }
  }
  /// The time of the frame in layers that the view shows, or `nil` if it shows an image.
  private var shownFrameTime: Duration?
  /// Counts the documents that the view shows, so that the style sheets that a rendering read for a document aren't
  /// given to another one.
  private var documentGeneration = 0
  /// Reads the files for the renderings that start in a task instead of the file system, which tests use to hold
  /// reading.
  @TaskLocal nonisolated static var resourceFetch: ExternalResourceLoader.Fetch?

  /// The SVG data that the view displays.
  ///
  /// Setting this property parses the new data on the main actor, which takes
  /// longer for a larger document, and redraws the view asynchronously. A
  /// rendering in progress stops, so that the view renders only the latest
  /// data. The new data also replaces ``document`` at once. Setting the data
  /// that the view already displays does nothing.
  ///
  /// The data has no ``baseURL``, so the document reads no other files. To
  /// give the data with a base URL, use ``setData(_:baseURL:)``. To parse a
  /// larger document without blocking the main actor, use ``setData(_:)``.
  ///
  /// The data is empty for a view that displays a ``document`` that the app
  /// gave it. ``SVGDocument/svgData(options:)`` writes the document as data.
  public var data: Data {
    get { storedData ?? Data() }
    set {
      // A newer data replaces the data that `setData(_:)` is parsing.
      loadGeneration += 1
      // SVGView sets its data on every update of the SwiftUI view.
      guard newValue != storedData || baseURL != nil else { return }
      show(newValue, baseURL: nil, loaded: LoadedDocument(context: Self.parse(newValue)))
    }
  }

  /// Parses SVG data off the main actor and shows it.
  ///
  /// The view keeps showing its current document while the data is parsed,
  /// and then replaces ``data`` and ``document`` and redraws, as setting
  /// ``data`` does. Parsing a larger document this way doesn't block the main
  /// actor, which setting ``data`` does.
  ///
  /// If newer data is given to the view before the parsing ends, by this
  /// method or by setting ``data``, or if the task is canceled, the parsed data
  /// isn't shown. Giving the data that the view already displays does nothing.
  ///
  /// ```swift
  /// Task {
  ///     let data = try await loadData()
  ///     await svgView.setData(data)
  /// }
  /// ```
  ///
  /// - Parameter data: The SVG data to display.
  public func setData(_ data: Data) async {
    await setData(data, baseURL: nil)
  }

  /// Parses SVG data off the main actor and shows it, with the URL that its
  /// relative URLs are relative to.
  ///
  /// It parses and shows the data as ``setData(_:)`` does, and sets
  /// ``baseURL`` when it shows it. Giving the data and the base URL that the
  /// view already displays does nothing.
  ///
  /// - Parameters:
  ///   - data: The SVG data to display.
  ///   - baseURL: The URL that the document's relative URLs are relative to,
  ///     which is usually the URL of the file that the data was read from, or
  ///     `nil` if the document reads no other files.
  public func setData(_ data: Data, baseURL: URL?) async {
    loadGeneration += 1
    let generation = loadGeneration
    guard data != storedData || baseURL != self.baseURL else { return }
    _ = Self.installTextStyleFonts
    let loaded = await Self.load(data)
    guard generation == loadGeneration, !Task.isCancelled else { return }
    show(data, baseURL: baseURL, loaded: loaded)
  }

  /// Shows new data with its document at time zero.
  private func show(_ data: Data, baseURL: URL?, loaded: LoadedDocument) {
    storedData = data
    show(SVGDocument(loaded: loaded, baseURL: baseURL))
  }

  /// Shows a document from where the view that showed it before stopped, or shows the view's document again after
  /// another view took it.
  private func show(_ document: SVGDocument) {
    // The text that is edited is of the document that the view no longer shows.
    endTextEditing()
    let previous = storedDocument
    let takes = canTake(document)
    if takes, let other = document.host as? SVGUIView, other !== self {
      other.loseDocument()
    }
    // The renderings and the layers of another document aren't shown or reused, and neither are the ones of this
    // document before another view changed it.
    documentGeneration += 1
    shownFrameTime = nil
    storedDocument = document
    // A view that can't take the document shows it as it is until it can.
    if !takes { (document.host as? SVGUIView)?.applyDocumentChanges() }
    presentation = takes ? document.presentation : document.presentation.copy()
    document.addViewer(self)
    if takes { document.host = self }
    if previous !== document {
      previous.removeViewer(self)
      if previous.host === self {
        previous.host = nil
        previous.showInLatestViewer()
      }
    }
    contextDidChange()
    // The animations of the document that the view no longer shows don't finish, and its changes aren't shown.
    resumeWaiters { _ in true }
    resumeDisplayWaiters(all: true)
    if let resources = presentation.externalResources, resources != configuration.externalResources,
      baseContext.hasExternalStyleSheets
    {
      baseContext = baseContext.unresolvingExternalStyleSheets(at: displayedTime.seconds)
    }
    presentation.externalResources = configuration.externalResources
    // The values that changed while no view showed the document are where they start, so they have no transitions.
    applyDocumentChanges(startsTransitions: false)
    updatePlayback()
    setNeedsDisplay()
    // The size of the document can be another one.
    invalidateIntrinsicContentSize()
  }

  /// Whether the view can show a document that another view shows: a view that isn't in a window doesn't take it from
  /// one that is.
  private func canTake(_ document: SVGDocument) -> Bool {
    guard let host = document.host as? SVGUIView, host !== self else { return true }
    return window != nil || host.window == nil
  }

  /// Keeps the last that the view shows of its document, which another view takes.
  private func loseDocument() {
    endTextEditing()
    applyDocumentChanges()
    presentation = presentation.copy()
    storedDocument.host = nil
    resumeWaiters { _ in true }
    // The other view shows the changes that the tasks wait for.
    resumeDisplayWaiters(all: true)
    // The view renders the changes made so far, and then nothing more.
    updatePlayback()
  }

  /// Shows the document of the view again, which another view stopped showing.
  func showDocumentAgain() {
    show(storedDocument)
  }

  /// Notes that the context of the document is another one.
  private func contextDidChange() {
    // The values of another context aren't compared with the frame that the view shows.
    shownStyled = nil
    contextGeneration += 1
  }

  override public var contentMode: UIView.ContentMode {
    didSet {
      if contentMode != oldValue {
        refreshTextEditingTransform()
        setNeedsDisplay()
      }
    }
  }

  override public func layoutSubviews() {
    super.layoutSubviews()
    // Otherwise UIKit only scales the image rendered for the old size, margins and all.
    if bounds.size != renderedSize {
      setNeedsDisplay()
    }
    // The text that is edited moves with the document, such as when the keyboard makes the view smaller. A rendering
    // that follows another one can have started with the size already, before the layout.
    if bounds.size != laidOutSize {
      laidOutSize = bounds.size
      refreshTextEditingTransform()
    }
    updatePlayback()
  }

  override public func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil {
      // The view that entered a window last shows the document.
      storedDocument.addViewer(self)
      if !holdsDocument { show(storedDocument) }
    } else if holdsDocument {
      // A view under this one, such as one that a sheet covered, shows the document again.
      storedDocument.showInLatestViewer()
      // Without a window, the view may never render the changes that the tasks of the document wait for.
      let waiting = displayWaiters.filter(\.needsWindow)
      displayWaiters.removeAll(where: \.needsWindow)
      for waiter in waiting {
        waiter.continuation.resume()
      }
    }
    updatePlayback()
  }

  override public var isHidden: Bool {
    didSet { updatePlayback() }
  }

  // UIKit marks the layer for display only for a view that implements `draw(_:)`. This view renders in
  // `display(_:)` instead, so it marks the layer itself.
  override public func setNeedsDisplay() {
    super.setNeedsDisplay()
    awaitsDisplay = true
    layer.setNeedsDisplay()
  }

  override public func setNeedsDisplay(_ rect: CGRect) {
    super.setNeedsDisplay(rect)
    awaitsDisplay = true
    layer.setNeedsDisplay()
  }

  /// Starts rendering the document for the layer's display, and stops the rendering in progress for another size,
  /// other data or another content mode.
  ///
  /// The view renders in the background and keeps showing its current image until the new one is ready,
  /// so that it does not blink. Implementing `draw(_:)` instead would make UIKit replace the image with an
  /// empty one before drawing.
  ///
  /// Changes of the document don't stop the rendering in progress, whose result the view can still show. The view
  /// renders the latest document after it, so that it shows renderings while an app changes the document at every
  /// frame, even when rendering takes longer than a frame.
  override public func display(_: CALayer) {
    awaitsDisplay = false
    applyDocumentChanges()
    if isRendering, renderedInputs == renderingInputs {
      if renderedContextGeneration != contextGeneration {
        needsRendering = true
      }
      return
    }
    renderingTask?.cancel()
    needsFrame = false
    needsRendering = false
    // The layers that the view shows are reused where the changes since them leave them as they are.
    startRendering(reusesLayers: true)
  }

  /// What a rendering depends on besides the changes of the document, where a rendering in progress for other ones
  /// isn't worth showing.
  private struct RenderingInputs: Equatable, Sendable {
    let size: CGSize
    let scale: CGFloat
    let wideGamut: Bool
    let contentMode: UIView.ContentMode
    let document: Int
    let externalResources: ExternalResources
    let inLayers: Bool
  }

  /// What a rendering that starts now depends on besides the changes of the document.
  private var renderingInputs: RenderingInputs {
    RenderingInputs(
      size: bounds.size, scale: displayScale, wideGamut: displaysWideGamut, contentMode: contentMode,
      document: documentGeneration, externalResources: configuration.externalResources, inLayers: rendersLayers)
  }

  /// Makes the context of the document with the changes that the view hasn't rendered yet.
  ///
  /// - Parameter startsTransitions: Whether the changes start CSS transitions, or `nil` for whether the view plays
  ///   animations.
  func applyDocumentChanges(startsTransitions: Bool? = nil) {
    // The changes are for the view that shows the document.
    guard holdsDocument else { return }
    let (tree, changes) = storedDocument.takeChanges()
    guard !changes.isEmpty else { return }
    // The CSS animations and the transitions that the changes start start at the time that the view displays. A view
    // that doesn't play animations, or that Reduce Motion holds, shows the new values at once.
    baseContext = baseContext.changing(
      to: tree, changes: changes, at: displayedTime.seconds,
      startsTransitions: startsTransitions ?? changesStartTransitions)
    // A rendering in progress can show layers of a context before the changes, which the next rendering reuses.
    let changedElements = baseContext.changedElements(by: changes)
    changeLog.append((contextGeneration, changedElements))
    // The changes are kept for the next render tree for hit testing only after a hit test has built one.
    if hitTesting != nil {
      hitTestingChanges.formUnion(changedElements)
    }
    noteChange(changes)
    // Changes can make the animations last longer, after the clock stopped at their end.
    updatePlayback()
    resumeFinishedWaiters()
    // The size of the document can change with the attributes of its root element.
    invalidateIntrinsicContentSize()
  }

  /// Notes a change of the document: a change soon after another one makes the changes continuous, until the
  /// document doesn't change for a while.
  ///
  /// A single change is rendered into one image, as a still view shows. Continuous changes are shown in layers, as
  /// playing animations are, and the view shows one image again when they end.
  private func noteChange(_ changes: DocumentChanges) {
    documentChangeCount += 1
    let now = ContinuousClock.now
    defer { lastChange = now }
    if let lastChange, now - lastChange < continuousChangeInterval {
      isChangingContinuously = true
    }
    guard isChangingContinuously else { return }
    changingElements.formUnion(changes.attributes.union(changes.texts))
    // An inserted or moved element gets a layer of its own, and so do the parent that it changes, which keeps its
    // layer when the element leaves, and the element that followed it where it was, which divides the layers of the
    // elements around it there. The layers of those elements then stay the same, wherever the element is.
    let restructuring = changes.inserted.union(changes.restructured).union(changes.followingRemoved)
      .subtracting(changingElements)
    if restructuringElementCount + restructuring.count <= Self.maximumRestructuringElements {
      changingElements.formUnion(restructuring)
      restructuringElementCount += restructuring.count
    }
    continuousChangesEnd?.cancel()
    continuousChangesEnd = Task { @MainActor [weak self, continuousChangeInterval] in
      try? await Task.sleep(for: continuousChangeInterval)
      guard !Task.isCancelled, let self else { return }
      isChangingContinuously = false
      changingElements = []
      restructuringElementCount = 0
      updatePlayback()
    }
  }

  /// Starts rendering the document at the time that the view displays.
  ///
  /// - Parameter reusesLayers: Whether the rendering shows the contents of the layers that the view shows where they
  ///   don't change, which a frame does. A new size, new data or a new content mode paints everything again.
  private func startRendering(reusesLayers: Bool = false) {
    let rect = bounds
    renderedSize = rect.size
    let inputs = renderingInputs
    renderedInputs = inputs
    renderedContextGeneration = contextGeneration
    let generation = nextRenderingGeneration()
    let scale = displayScale
    let wideGamut = displaysWideGamut
    let capturedBase = baseContext
    let time = displayedTime
    renderedTime = time
    let fit = ContentFit(contentMode)
    let timeoutDuration = configuration.timeoutDuration
    let resources = resourceLoader
    let document = documentGeneration
    // The animations play in layers. A still frame is rendered into one image, as `takeSnapshot(rect:at:scale:)` renders it,
    // so that the view shows what a snapshot of the frame shows.
    let promoted = rendersLayers ? promoted.union(changingElements) : nil
    renderedInLayers = promoted != nil
    let images = presentation.imageDocuments
    let animated = animatedImages
    // The SVG images that animate make the frame differ from the one that the view shows, unless both are after the
    // images stop changing.
    let imagesChange =
      !animated.isEmpty && shownFrameTime != time && min(shownFrameTime?.seconds ?? -1, time.seconds) < animated.end
    let painting =
      paintsFiltersIntoOwnLayers || animated.requiresFullRepaint && imagesChange
      ? nil : imagesChange ? painting.union(animated.hosts) : painting
    let usesGPU = runsFiltersOnGPU && !isInBackground
    // The layers that the view shows are reused for the same size, data and content mode, where the changes of the
    // document since them leave them as they are.
    let reuses = reusesLayers && shownInputs == inputs
    let previous = reuses ? shownLayers : nil
    let previousNodes = reuses ? shownNodes : RenderNodeCache()
    // Only a frame of the same context can look the same, and a rendering that finished after a change shows the
    // context before it.
    let previousStyled = reuses && shownContext?.generation == contextGeneration ? shownStyled : nil
    let changes: DocumentChangesSinceShown? = shownContext.flatMap { shown in
      guard reuses else { return nil }
      let entries = changeLog.filter { $0.generation > shown.generation }
      guard !entries.isEmpty else { return nil }
      var elements = ChangedElements()
      for entry in entries { elements.formUnion(entry.elements) }
      return DocumentChangesSinceShown(context: shown.context, elements: elements)
    }
    let renderedContext = (generation: contextGeneration, context: capturedBase)
    isRendering = true
    let signpost = Self.signposter.beginInterval(
      "Render", id: Self.signposter.makeSignpostID(),
      "\(time.seconds, format: .fixed(precision: 3)) s into \(promoted == nil ? "an image" : "layers")")
    // The task starts off the main actor, so that the rendering doesn't wait for the other work of the app there, and
    // only the result is shown on it.
    let target = RenderingTarget(view: self)
    renderingTask = Task(priority: configuration.taskPriority) { @concurrent in
      if let promoted {
        let rendered = await SVGUIView.makeLayers(
          rect: rect, scale: scale, wideGamut: wideGamut, base: capturedBase, promoted: promoted, painting: painting,
          usesGPU: usesGPU,
          previous: previous, previousNodes: previousNodes, previousStyled: previousStyled, changes: changes,
          time: time, fit: fit, resources: resources, imageDocuments: images, animatedImages: animated,
          imagesChange: imagesChange, timeoutDuration: timeoutDuration)
        let result: Result<RenderedContainer, SVGRenderingError>
        switch rendered {
        case .success(.unchanged):
          // The view keeps showing the frame that looks the same.
          Self.signposter.endInterval("Render", signpost, "unchanged")
          await target.finishRendering(ofRendering: generation) { $0.unchangedFrameCount += 1 }
          return
        case .success(.changed(let layers, _, _, _, _)):
          result = .success(layers)
        case .failure(let error):
          result = .failure(error)
        }
        switch result {
        case .success(let layers) where Self.signposter.isEnabled:
          // Counting the layers that were painted takes time, so it's done only while the intervals are recorded.
          let painted = layers.paintedCount(since: previous)
          let filtered = layers.paintedContents.count(where: \.filteredOnGPU)
          Self.signposter.endInterval(
            "Render", signpost,
            "painted \(painted) of \(layers.paintedContents.count) layers, \(filtered) filtered on the GPU")
        case .success:
          Self.signposter.endInterval("Render", signpost)
        case .failure(let error):
          Self.signposter.endInterval("Render", signpost, "\(String(describing: error))")
        }
        await target.finishRendering(ofRendering: generation) { view in
          view.showLayers(result)
          if case .success(.changed(_, let nodes, let styled, let resolved, let found)) = rendered {
            view.adoptStyleSheets(of: resolved, ofDocument: document)
            view.shownNodes = nodes
            view.shownStyled = styled
            view.shownInputs = inputs
            view.shownContext = renderedContext
            view.shownFrameTime = time
            view.adoptAnimatedImages(found, ofDocument: document)
            view.changeLog.removeAll { $0.generation <= renderedContext.generation }
          }
        }
      } else {
        let result = await SVGUIView.makeImage(
          rect: rect, scale: scale, wideGamut: wideGamut, base: capturedBase, time: time,
          fit: fit, resources: resources, imageDocuments: images, timeoutDuration: timeoutDuration
        )
        switch result {
        case .success: Self.signposter.endInterval("Render", signpost, "painted")
        case .failure(let error): Self.signposter.endInterval("Render", signpost, "\(String(describing: error))")
        }
        await target.finishRendering(ofRendering: generation) { view in
          if case .success(let rendered) = result {
            view.adoptStyleSheets(of: rendered.resolved, ofDocument: document)
            view.shownFrameTime = nil
            view.adoptAnimatedImages(rendered.animatedImages, ofDocument: document)
          }
          view.show(result.map(\.image))
          view.changeLog.removeAll { $0.generation <= renderedContext.generation }
        }
      }
    }
  }

  /// Shows the result of a rendering, unless a newer rendering has started since, and starts the frame that waits
  /// for it. A rendering for an old size or old data that finished before it was cancelled doesn't replace a newer
  /// image.
  private func finishRendering(ofRendering generation: Int, show: @MainActor (SVGUIView) -> Void) {
    guard generation == renderingGeneration else { return }
    isRendering = false
    // The context of the latest rendering that started is the one of this rendering.
    let context = renderedContextGeneration
    show(self)
    // Core Animation forgets that a layer needs display when it gets contents, and then the view wouldn't show a change
    // that was made since the last display.
    if awaitsDisplay { setNeedsDisplay() }
    shownRenderingGeneration = generation
    shownContextGeneration = max(shownContextGeneration, context)
    if needsRendering {
      needsRendering = false
      needsFrame = false
      startRendering(reusesLayers: true)
    } else if needsFrame {
      needsFrame = false
      startRendering(reusesLayers: true)
    }
    resumeDisplayWaiters()
  }

  /// Renders the frame at the time that the view displays, after the rendering in progress if there is one.
  ///
  /// A frame doesn't stop the rendering in progress, unlike a new size or new data, so that the view shows
  /// frames even when rendering one takes longer than the display shows it.
  private func renderFrame() {
    if isRendering {
      if needsFrame {
        Self.signposter.emitEvent("Skipped frame")
      }
      needsFrame = true
    } else {
      startRendering(reusesLayers: true)
    }
  }

  deinit {
    // The rendering holds the view weakly, so without this it would go on until the timeout.
    renderingTask?.cancel()
    for waiter in finishWaiters {
      waiter.continuation.resume()
    }
    for waiter in displayWaiters {
      waiter.continuation.resume()
    }
  }

  /// Plays the animations of the document from the current time.
  ///
  /// This does nothing when the configuration's
  /// ``SVGUIViewConfiguration/animation`` is
  /// ``SVGUIViewConfiguration/AnimationMode/none``.
  public func play() {
    guard configuration.animation != .none else { return }
    isPlaying = true
    updatePlayback()
  }

  /// Holds the animations of the document at the current time.
  public func pause() {
    isPlaying = false
    updatePlayback()
  }

  /// Moves the animations of the document to a time, and displays it.
  ///
  /// This does nothing when the configuration's
  /// ``SVGUIViewConfiguration/animation`` is
  /// ``SVGUIViewConfiguration/AnimationMode/none``.
  ///
  /// - Parameter time: The time to move to. A negative time moves to zero.
  public func seek(to time: Duration) {
    guard configuration.animation != .none else { return }
    currentTime = max(time, .zero)
    updatePlayback()
    resumeFinishedWaiters()
  }

  /// Whether Reduce Motion holds the animations at time zero.
  var isHeldByReduceMotion: Bool {
    configuration.animation != .none && !configuration.playsWithReduceMotion && isReduceMotionEnabled()
  }

  /// The time of the animations that the view displays.
  var displayedTime: Duration {
    configuration.animation == .none || isHeldByReduceMotion ? .zero : currentTime
  }

  /// Whether the animations play: the view shows its document and plays them, they haven't ended, and Reduce Motion doesn't hold them.
  private var playsAnimations: Bool {
    holdsDocument && configuration.animation != .none && isPlaying && currentTime.seconds < animationEnd && !isHeldByReduceMotion
  }

  /// Whether the view shows its document in layers, which it does while its animations play, whether it can be seen
  /// or not, so that it doesn't render again when it's seen again.
  private var rendersLayers: Bool {
    playsAnimations || isChangingContinuously || showsStillFramesInLayers && configuration.animation != .none
  }

  /// Whether the animations advance: they play, and the view can be seen.
  private var advances: Bool {
    playsAnimations && window != nil && !isHidden && bounds.width > 0 && bounds.height > 0 && !isInBackground
  }

  /// Starts or stops the clock, and renders the displayed time if it changed, or the frame in the other way if the
  /// animations start or stop playing.
  private func updatePlayback() {
    clock.isRunning = advances
    if let renderedTime, renderedTime != displayedTime || renderedInLayers != rendersLayers {
      renderFrame()
    }
  }

  private func startObservingClock() {
    clock.onFrame = { [weak self] elapsed in
      guard let self else { return }
      currentTime += elapsed
      renderFrame()
      resumeFinishedWaiters()
      // The clock stops after the frame that passes the end of the animations.
      updatePlayback()
    }
  }

  /// Observes the app moving to the background and back, and changes of Reduce Motion. The notification center
  /// stops sending notifications to the view when it's released.
  private func observeNotifications() {
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(willEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(reduceMotionStatusDidChange),
      name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
  }

  @objc private func didEnterBackground() {
    isInBackground = true
    updatePlayback()
  }

  @objc private func willEnterForeground() {
    isInBackground = false
    updatePlayback()
  }

  @objc private func reduceMotionStatusDidChange() {
    updatePlayback()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private var svg: SVGSVGElement? {
    baseContext.root
  }

  /// The size of the document, as browsers size an SVG image in an `<img>`
  /// element without a size.
  ///
  /// It's the `width` and `height` of the root element where they're absolute
  /// lengths. A missing one takes the other one and the ratio of the view box.
  /// Without them, the document fits the ratio of its view box in 300 × 150
  /// points, or is 300 × 150 points without a view box. Percentages and
  /// viewport units aren't sizes, since they're relative to the view. The size
  /// is zero without a document.
  /// The view takes the input of the keyboard while it edits text.
  override public var canBecomeFirstResponder: Bool {
    textEditing != nil
  }

  override public var intrinsicContentSize: CGSize {
    svg?.size ?? .zero
  }

  /// Counts a rendering that starts, and returns the number to pass to `finishRendering(ofRendering:show:)`.
  private func nextRenderingGeneration() -> Int {
    renderingGeneration += 1
    return renderingGeneration
  }

  /// Shows the result of a rendering.
  ///
  /// A rendering that timed out or couldn't allocate its image keeps the image that the view shows, so that a
  /// slow rendering or a temporary shortage of memory does not blank the view.
  func show(_ result: Result<CGImage, SVGRenderingError>) {
    switch result {
    case .success(let image):
      layerTreeHost.removeFromSuperlayer()
      layerTree.clear()
      forgetShownLayers()
      layer.contents = image
    case .failure(let error):
      show(error)
    }
  }

  /// Forgets the layers that the view showed, which the next rendering doesn't reuse.
  private func forgetShownLayers() {
    shownLayers = nil
    shownNodes = RenderNodeCache()
    shownStyled = nil
    shownInputs = nil
    shownContext = nil
  }

  /// Shows the result of a rendering into layers, in the layer that hosts them.
  ///
  /// The host is below the other sublayers of the view's layer, as the image of a rendering is, so that the layers of
  /// the subviews and the layers that an app adds stay above the document, such as the caret of the text that is
  /// edited.
  func showLayers(_ result: Result<RenderedContainer, SVGRenderingError>) {
    switch result {
    case .success(let layers):
      layer.contents = nil
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      if layerTreeHost.superlayer !== layer {
        layer.insertSublayer(layerTreeHost, at: 0)
      }
      layerTreeHost.bounds = layer.bounds
      layerTreeHost.position = layer.bounds.origin
      CATransaction.commit()
      layerTree.show(layers)
      shownLayers = layers
    case .failure(let error):
      show(error)
    }
  }

  /// Shows that a rendering failed. A rendering that timed out or couldn't allocate its image keeps what the view
  /// shows.
  private func show(_ error: SVGRenderingError) {
    switch error {
    case .missingRootElement, .zeroSizedRect:
      layer.contents = nil
      layerTree.clear()
      forgetShownLayers()
    case .cancelled:
      // A newer rendering cancels the one before it, so this is not worth a warning.
      break
    case .timedOut:
      Self.logger.warning("Rendering took longer than the timeout and was cancelled. The view keeps its current image.")
    case .allocationFailed:
      Self.logger.warning("The memory for the image to render into couldn't be allocated. The view keeps its current image.")
    }
  }

  /// Renders the current SVG document into an image, as it is at a time of its
  /// animations.
  ///
  /// The image includes every change made to ``document`` so far, even the
  /// ones that the view hasn't rendered yet.
  ///
  /// The image is rendered with the view's current `contentMode`, and the
  /// view's displayed contents do not change. Its width and height in pixels
  /// are those of the rectangle times the scale, which is the scale of the
  /// view's screen by default, or of the main screen for a view that isn't on
  /// one. The image itself has a scale of 1, so its size in
  /// points is its size in pixels.
  ///
  /// A view doesn't have to be on the screen to render: pass the rectangle to
  /// render into. Without one, the view renders into its frame, which is empty
  /// for a view that has no frame, and the method throws
  /// ``SVGRenderingError/zeroSizedRect``.
  ///
  /// The image is in sRGB, as the view shows it. On a screen of a wide gamut,
  /// such as the screen of the view, or the main screen for a view that isn't
  /// on one, a document that paints colors outside sRGB, such as
  /// `color(display-p3 1 0 0)`, or images of a wide gamut, renders into an
  /// image in Display P3 instead, which shows those colors.
  ///
  /// The time starts at zero when the document is loaded. A view that doesn't
  /// play its animations displays time zero, and a view that plays them
  /// displays ``currentTime``. A document without animations looks the same at
  /// any time, and ``SVGDocument/animationEnd`` is the time after which a
  /// document looks the same.
  ///
  /// - Parameters:
  ///   - rect: The rectangle to render into. Pass `nil` to use the view's
  ///     frame.
  ///   - time: The time of the document's animations.
  ///   - scale: The number of pixels in a point of the image. Pass `nil` to use
  ///     the scale of the view's screen, or of the main screen for a view that
  ///     isn't on one.
  /// - Returns: The rendered image.
  /// - Throws: ``SVGRenderingError/missingRootElement`` if the document has no
  ///   root `svg` element, ``SVGRenderingError/zeroSizedRect`` if the rectangle
  ///   has no width or no height in pixels at the scale,
  ///   ``SVGRenderingError/timedOut`` if rendering takes longer than
  ///   ``SVGUIViewConfiguration/timeoutDuration``, or
  ///   ``SVGRenderingError/cancelled`` if the task that calls this method is
  ///   cancelled before rendering finishes, or
  ///   ``SVGRenderingError/allocationFailed`` if the memory for the image
  ///   couldn't be allocated.
  public func takeSnapshot(
    rect: CGRect? = nil, at time: Duration = .zero, scale: CGFloat? = nil
  ) async throws(SVGRenderingError) -> UIImage {
    UIImage(cgImage: try await snapshot(rect: rect, at: time, scale: scale))
  }

  /// Renders the current SVG document into a Core Graphics image, as it is at
  /// a time of its animations.
  ///
  /// This renders the image that ``takeSnapshot(rect:at:scale:)`` does, without
  /// a `UIImage` around it, such as for the frames of a video, whose pixel
  /// buffers are made from Core Graphics images:
  ///
  /// ```swift
  /// let rect = CGRect(x: 0, y: 0, width: 320, height: 320)
  /// let frame = try await svgView.takeCGImageSnapshot(
  ///   rect: rect, at: .milliseconds(500), scale: 2)
  /// // frame.width and frame.height are 640.
  /// ```
  ///
  /// - Parameters:
  ///   - rect: The rectangle to render into. Pass `nil` to use the view's
  ///     frame.
  ///   - time: The time of the document's animations.
  ///   - scale: The number of pixels in a point of the image. Pass `nil` to use
  ///     the scale of the view's screen, or of the main screen for a view that
  ///     isn't on one.
  /// - Returns: The rendered image, whose width and height in pixels are those
  ///   of the rectangle times the scale.
  /// - Throws: The errors that ``takeSnapshot(rect:at:scale:)`` throws.
  public func takeCGImageSnapshot(
    rect: CGRect? = nil, at time: Duration = .zero, scale: CGFloat? = nil
  ) async throws(SVGRenderingError) -> CGImage {
    try await snapshot(rect: rect, at: time, scale: scale)
  }

  /// Waits until the view shows the changes made to its document so far.
  ///
  /// The view renders the changes of its ``document`` off the main actor,
  /// and shows the rendering a frame or more after a change. This returns
  /// when the view has put a rendering of every change made before the call
  /// into its layer, so that an app can replace a layer of its own with what
  /// the view shows, such as a stand-in that a finger dragged ahead of the
  /// document, in the same Core Animation transaction:
  ///
  /// ```swift
  /// shape.removeAttribute("visibility")
  /// await svgView.waitUntilDisplayed()
  /// standIn.removeFromSuperlayer()
  /// ```
  ///
  /// It returns at once if the view already shows the changes. It also
  /// returns, without the changes shown, if rendering them fails, such as when
  /// it takes longer than ``SVGUIViewConfiguration/timeoutDuration`` and the
  /// view keeps the image before, if new ``data`` replaces the document, if
  /// another view takes the document, if the view is released, or if the task
  /// is cancelled. A view only renders while it's displayed, so for a view
  /// that isn't in a window, this waits until it is.
  /// ``SVGDocument/waitUntilDisplayed()`` doesn't wait for a window.
  public func waitUntilDisplayed() async {
    guard let (token, target) = displayWaiterToken() else { return }
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        // A task that is cancelled before it waits doesn't wait.
        guard !Task.isCancelled else { return continuation.resume() }
        displayWaiters.append(
          DisplayWaiter(token: token, generation: target, needsWindow: false, continuation: continuation))
      }
    } onCancel: { [weak self] in
      // The handler can run on any thread, and runs before the task waits if it's cancelled already, so the waiter is
      // resumed on the main actor, after it's added.
      Task { @MainActor in self?.resumeDisplayWaiter(token) }
    }
  }

  /// A task that waits until the view shows the changes of its document.
  struct DisplayWaiter {
    /// What the cancellation of the task finds it by.
    let token: Int
    /// The count of the context that the task waits for.
    let generation: Int
    /// Whether the task stops waiting when the view leaves its window.
    let needsWindow: Bool
    let continuation: CheckedContinuation<Void, Never>
  }

  /// The token of a new task that waits until the view shows the changes made so far, and the count of the context
  /// with them, or `nil` if the view shows them or renders nothing more.
  private func displayWaiterToken() -> (token: Int, generation: Int)? {
    applyDocumentChanges()
    guard shownContextGeneration < contextGeneration, hasRenderingToShow else { return nil }
    defer { nextDisplayWaiterToken += 1 }
    return (nextDisplayWaiterToken, contextGeneration)
  }

  func addDisplayWaiter(_ continuation: CheckedContinuation<Void, Never>) -> Int? {
    guard window != nil, let (token, generation) = displayWaiterToken() else { return nil }
    displayWaiters.append(
      DisplayWaiter(token: token, generation: generation, needsWindow: true, continuation: continuation))
    return token
  }

  /// Whether a rendering is in progress, or the layer is to be displayed, which starts one.
  private var hasRenderingToShow: Bool {
    isRendering || layer.needsDisplay()
  }

  /// Lets the task go on that waits until the view shows the changes with a token, if it still waits.
  func resumeDisplayWaiter(_ token: Int) {
    guard let index = displayWaiters.firstIndex(where: { $0.token == token }) else { return }
    displayWaiters.remove(at: index).continuation.resume()
  }

  /// Lets the tasks go on that wait for contexts that the view shows, or all of them if the view renders nothing more,
  /// such as when a change that a task waits for makes no rendering, or `all` is `true`.
  private func resumeDisplayWaiters(all: Bool = false) {
    guard !displayWaiters.isEmpty else { return }
    let all = all || !hasRenderingToShow
    var waiting = [DisplayWaiter]()
    for waiter in displayWaiters {
      if all || waiter.generation <= shownContextGeneration {
        waiter.continuation.resume()
      } else {
        waiting.append(waiter)
      }
    }
    displayWaiters = waiting
  }

  /// Renders the document with every change into an image of the rectangle at the scale, for the snapshots.
  ///
  /// - Parameter wideGamut: Whether the image shows colors outside sRGB, or `nil` to show them as the screen of the
  ///   view does.
  func snapshot(
    rect: CGRect?, at time: Duration, scale: CGFloat?, wideGamut: Bool? = nil
  ) async throws(SVGRenderingError) -> CGImage {
    let rect = rect ?? frame
    let scale = scale ?? displayScale
    let wideGamut = wideGamut ?? displaysWideGamut
    // A document that another view shows has the changes made in that view. One that no view shows any more is shown in
    // this one again.
    if storedDocument.host == nil { show(storedDocument) }
    (storedDocument.host as? SVGUIView)?.applyDocumentChanges()
    let shared = storedDocument.presentation
    var capturedBase = shared.loaded.context
    if shared.externalResources != configuration.externalResources, capturedBase.hasExternalStyleSheets {
      // The other view can read files that this one doesn't.
      capturedBase = capturedBase.unresolvingExternalStyleSheets(at: time.seconds)
    }
    let fit = ContentFit(contentMode)
    let timeoutDuration = configuration.timeoutDuration
    let document = documentGeneration
    let rendered = try await SVGUIView.makeImage(
      rect: rect, scale: scale, wideGamut: wideGamut, base: capturedBase, time: time,
      fit: fit, resources: resourceLoader, imageDocuments: presentation.imageDocuments, timeoutDuration: timeoutDuration
    ).get()
    adoptStyleSheets(of: rendered.resolved, ofDocument: document)
    return rendered.image
  }

  /// Keeps the SVG images whose animations change them that a rendering of the document found, and plays the
  /// animations until they end, unless the view shows another document since.
  private func adoptAnimatedImages(_ found: AnimatedImages, ofDocument document: Int) {
    guard document == documentGeneration, found != animatedImages else { return }
    animatedImages = found
    updatePlayback()
  }

  /// Keeps the context that a rendering made with the style sheets in other files that it read, so that the next
  /// renderings don't read them again, unless the view shows another document since.
  ///
  /// The document API can have changed the document while the style sheets were read, so the context of the view
  /// takes the style sheets of that context.
  private func adoptStyleSheets(of resolved: SVGBaseContext?, ofDocument generation: Int) {
    guard let resolved, generation == documentGeneration, baseContext.needsExternalStyleSheets else { return }
    baseContext =
      baseContext.hasSameDocument(as: resolved)
      ? resolved : baseContext.adoptingStyleSheets(of: resolved, at: displayedTime.seconds)
    // The style sheets can set the size of the root element.
    invalidateIntrinsicContentSize()
  }

  /// Reads the files that the document refers to for a rendering, as the configuration allows.
  private var resourceLoader: ExternalResourceLoader {
    let resources = configuration.externalResources
    // A document without a base URL reads no files, and only the network by absolute URLs.
    guard baseURL != nil || resources.network else { return .none }
    return ExternalResourceLoader(
      baseURL: baseURL, folder: baseURL.flatMap(resources.folder(forDocumentAt:)), allowsNetwork: resources.network,
      cache: presentation.resourceCache, fetch: Self.resourceFetch ?? ExternalResourceLoader.defaultFetch)
  }

  /// The number of pixels in a point of the screen of the view, or of the traits of the app for a view that isn't on
  /// a screen, or of the main screen if neither has one.
  private var displayScale: CGFloat {
    if traitCollection.displayScale > 0 { return traitCollection.displayScale }
    if UITraitCollection.current.displayScale > 0 { return UITraitCollection.current.displayScale }
    return UIScreen.main.scale
  }

  /// Whether the screen of the view shows colors outside sRGB, or the main screen, for a view that isn't on one.
  private var displaysWideGamut: Bool {
    let gamut = traitCollection.displayGamut
    return (gamut == .unspecified ? UIScreen.main.traitCollection.displayGamut : gamut) == .P3
  }

  /// Renders the document into an image.
  ///
  /// - Parameter wideGamut: Whether the image shows colors outside sRGB, in Display P3, where the document paints
  ///   them. An image of a document in sRGB is in sRGB anyway.
  @concurrent
  private static func makeImage(
    rect: CGRect,
    scale: CGFloat,
    wideGamut: Bool,
    base: SVGBaseContext,
    time: Duration,
    fit: ContentFit,
    resources: ExternalResourceLoader,
    imageDocuments: SVGImageDocuments,
    timeoutDuration: Duration
  ) async -> Result<RenderedImage, SVGRenderingError> {
    guard base.root != nil else { return .failure(.missingRootElement) }

    // `CGContext` cannot make a bitmap without a pixel.
    guard (rect.width * scale).rounded(.up) > 0, (rect.height * scale).rounded(.up) > 0 else {
      return .failure(.zeroSizedRect)
    }

    let rendered = await withRenderingTimeout(timeoutDuration) { () async -> Result<RenderedImage, SVGRenderingError>? in
      // The style sheets in other files and the computed values at the time are found in the task, so that the
      // timeout stops them too.
      let resolved =
        base.needsExternalStyleSheets
        ? await base.resolvingExternalStyleSheets(loader: resources, at: time.seconds) : base
      guard !Task.isCancelled else { return nil }
      let signposter = Self.signposter
      let base = signposter.withIntervalSignpost("Style") { resolved.at(time: time.seconds) }
      let buildInterval = signposter.beginInterval("Build")
      let builder = RenderTreeBuilder(
        base: base, viewPort: rect, scale: scale, resources: resources, time: time.seconds,
        imageDocuments: imageDocuments)
      let built = await builder.build(fit: fit)
      signposter.endInterval("Build", buildInterval)
      guard let tree = built else { return nil }
      // The tree tells which colors the bitmap shows.
      let space = CGColorSpace.rendering(wideGamut: wideGamut && tree.usesWideGamut)
      guard let graphics = CGContext.bitmap(size: rect.size, scale: scale, space: space) else {
        return .failure(.allocationFailed)
      }
      graphics.concatenate(CGAffineTransform(scale, 0, 0, -scale, 0, CGFloat(graphics.height)))
      let paintInterval = signposter.beginInterval("Paint")
      await CGPainter(scale: scale).paint(tree, into: graphics)
      signposter.endInterval("Paint", paintInterval)
      guard !Task.isCancelled else { return nil }
      // Making the image copies the bitmap, which can fail as allocating it can.
      guard let image = graphics.makeImage() else { return .failure(.allocationFailed) }
      return .success(
        RenderedImage(
          image: image, resolved: base.needsExternalStyleSheets ? resolved : nil, animatedImages: tree.animatedImages))
    }
    return rendered.flatMap { $0 }
  }

  /// Renders an element and its descendants into an image of what they paint, in the coordinates of a rectangle of a
  /// size at its origin, or `nil` for an element that the document doesn't render or that paints nothing.
  @concurrent
  private static func makeElementImage(
    of element: ElementID, size: CGSize, scale: CGFloat, wideGamut: Bool, base: SVGBaseContext, time: Duration,
    fit: ContentFit, resources: ExternalResourceLoader, imageDocuments: SVGImageDocuments, timeoutDuration: Duration
  ) async -> Result<(snapshot: SVGDocument.ElementSnapshot?, resolved: SVGBaseContext?), SVGRenderingError> {
    guard base.root != nil else { return .failure(.missingRootElement) }
    guard (size.width * scale).rounded(.up) > 0, (size.height * scale).rounded(.up) > 0 else {
      return .failure(.zeroSizedRect)
    }
    let rendered = await withRenderingTimeout(timeoutDuration) {
      () async -> Result<(snapshot: SVGDocument.ElementSnapshot?, resolved: SVGBaseContext?), SVGRenderingError>? in
      // The style sheets and the computed values are found as `makeImage` finds them. Doing it in a function that both
      // call adds a few percent to the instructions of rendering a small document into an image. Only the nodes of
      // the element and of its ancestors are made, so that the time doesn't grow with the rest of the document.
      let rect = CGRect(origin: .zero, size: size)
      let styleSheets =
        base.needsExternalStyleSheets
        ? await base.resolvingExternalStyleSheets(loader: resources, at: time.seconds) : base
      guard !Task.isCancelled else { return nil }
      let builder = RenderTreeBuilder(
        base: styleSheets.at(time: time.seconds), viewPort: rect, scale: scale, resources: resources,
        time: time.seconds, imageDocuments: imageDocuments)
      guard let tree = await builder.build(along: element, fit: fit) else { return nil }
      let resolved = base.needsExternalStyleSheets ? styleSheets : nil
      guard let (node, transform) = tree.subtree(of: element) else { return .success((nil, resolved)) }
      // A huge filter region is painted only where the view shows it, as the rendering of the view limits it. The
      // shapes aren't limited, since the image is for moving the element, which can bring them into the view.
      let view = transform.isInvertible ? rect.applying(transform.inverted()) : nil
      let painted = node.paintedBounds(filtersWithin: view).applying(transform)
      guard !painted.isNull, !painted.isEmpty, painted.width.isFinite, painted.height.isFinite else {
        return .success((nil, resolved))
      }
      // The image covers whole pixels of the view, with a margin for the antialiased edges.
      let margin: CGFloat = 2
      let minX = (painted.minX * scale).rounded(.down) - margin
      let minY = (painted.minY * scale).rounded(.down) - margin
      let pixelRect = CGRect(
        x: minX, y: minY, width: (painted.maxX * scale).rounded(.up) + margin - minX,
        height: (painted.maxY * scale).rounded(.up) + margin - minY)
      let space = CGColorSpace.rendering(wideGamut: wideGamut && node.usesWideGamut)
      // The bitmap is made in pixels, so that its size is the one of the rectangle, without rounding.
      guard let graphics = CGContext.bitmap(size: pixelRect.size, scale: 1, space: space) else {
        return .failure(.allocationFailed)
      }
      graphics.concatenate(CGAffineTransform(1, 0, 0, -1, 0, CGFloat(graphics.height)))
      graphics.translateBy(x: -pixelRect.minX, y: -pixelRect.minY)
      graphics.scaleBy(x: scale, y: scale)
      graphics.concatenate(transform)
      await CGPainter(scale: scale).paint([node], into: graphics)
      guard !Task.isCancelled else { return nil }
      guard let image = graphics.makeImage() else { return .failure(.allocationFailed) }
      let frame = CGRect(
        x: pixelRect.minX / scale, y: pixelRect.minY / scale, width: pixelRect.width / scale,
        height: pixelRect.height / scale)
      return .success((SVGDocument.ElementSnapshot(image: image, frame: frame), resolved))
    }
    return rendered.flatMap { $0 }
  }

  /// The image of a rendering, and the context with the style sheets in other files that it read, or `nil` if it
  /// read none.
  private struct RenderedImage: Sendable {
    let image: CGImage
    let resolved: SVGBaseContext?
    /// The SVG images whose animations change them.
    let animatedImages: AnimatedImages
  }

  /// Renders the document at a time into layers: the layers of the elements whose transform or opacity changes, and
  /// the contents of the layers between them, which show the contents of the previous layers where they don't
  /// change, and the render nodes that the next frame can reuse. A frame whose animated values are the same as those
  /// of the frame that the view shows isn't rendered.
  ///
  /// - Parameters:
  ///   - painting: The elements whose painting changes in other ways than their compositing, or `nil` if any painting
  ///     can change.
  ///   - wideGamut: Whether the layers show colors outside sRGB, in Display P3, where the frame paints them.
  ///   - usesGPU: Whether the filters of the elements that are painted into layers of their own run on the GPU.
  ///   - previousStyled: The document at the time of the frame that the view shows, from the same context, or `nil`
  ///     to render the frame anyway.
  @concurrent
  private static func makeLayers(
    rect: CGRect,
    scale: CGFloat,
    wideGamut: Bool,
    base: SVGBaseContext,
    promoted: Set<ElementID>,
    painting: Set<ElementID>?,
    usesGPU: Bool,
    previous: RenderedContainer?,
    previousNodes: RenderNodeCache,
    previousStyled: SVGBaseContext?,
    changes: DocumentChangesSinceShown?,
    time: Duration,
    fit: ContentFit,
    resources: ExternalResourceLoader,
    imageDocuments: SVGImageDocuments,
    animatedImages: AnimatedImages,
    imagesChange: Bool,
    timeoutDuration: Duration
  ) async -> Result<LayerFrame, SVGRenderingError> {
    guard base.root != nil else { return .failure(.missingRootElement) }
    guard (rect.width * scale).rounded(.up) > 0, (rect.height * scale).rounded(.up) > 0 else {
      return .failure(.zeroSizedRect)
    }
    return await withRenderingTimeout(timeoutDuration) {
      let signposter = Self.signposter
      // Reading the style sheets is skipped where there are none, as nearly every frame does.
      let readsStyleSheets = base.needsExternalStyleSheets
      let resolved =
        readsStyleSheets ? await base.resolvingExternalStyleSheets(loader: resources, at: time.seconds) : base
      guard !Task.isCancelled else { return nil }
      let base = signposter.withIntervalSignpost("Style") { resolved.at(time: time.seconds) }
      // A frame whose animated values are the same as the frame that the view shows looks the same.
      if let previousStyled, !imagesChange, base.hasSameAnimatedValues(as: previousStyled) {
        return LayerFrame.unchanged
      }
      // The nodes and the painting of the elements that the changes of the document since the layers that the view
      // shows make again can differ from them, and every one can where the changes make every element again.
      let changed = changes.map { changes in
        signposter.withIntervalSignpost("Changes") { base.changedNodes(since: changes.context, by: changes.elements) }
      }
      // The nodes of the elements that show SVG images that animate are made again, and every node is where an image
      // is drawn where no node shows it.
      let reusesNodes = (changed.map { $0 != nil } ?? true) && !(imagesChange && animatedImages.requiresFullRepaint)
      let changedNodes =
        imagesChange
        ? (changed??.nodes ?? []).union(animatedImages.hosts).union(animatedImages.ancestors) : changed??.nodes ?? []
      let buildInterval = signposter.beginInterval("Build")
      // The tree keeps the nodes that the next frame can reuse even where the document hasn't changed since the
      // layers that the view shows, as in the first frame of continuous changes, after one image.
      let tree = await RenderTreeBuilder(
        base: base, viewPort: rect, scale: scale, reusing: reusesNodes ? previousNodes : RenderNodeCache(),
        changed: changedNodes, resources: resources, time: time.seconds, imageDocuments: imageDocuments
      ).build(fit: fit)
      signposter.endInterval("Build", buildInterval)
      guard let tree else { return nil }
      let plan = signposter.withIntervalSignpost("Plan") {
        LayerPlanner(
          promoted: promoted,
          painting: changed.map { changed in changed.flatMap { changed in painting?.union(changed.painting) } }
            ?? painting,
          reordered: changed??.reordered ?? [],
          scale: scale
        ).plan(tree, in: rect)
      }
      let paintInterval = signposter.beginInterval("Paint")
      defer { signposter.endInterval("Paint", paintInterval) }
      let wideGamut = wideGamut && tree.usesWideGamut
      guard
        let layers = await plan.painted(
          scale: scale, wideGamut: wideGamut, reusing: reusesNodes ? previous : nil, runsFiltersOnGPU: usesGPU)
      else { return nil }
      return LayerFrame.changed(
        layers: layers, nodes: tree.reusableNodes, styled: base,
        resolved: readsStyleSheets ? resolved : nil, animatedImages: tree.animatedImages)
    }
  }

  /// The changes of the document since the context of the layers that the view shows, which a rendering doesn't reuse
  /// the layers and the nodes of.
  private struct DocumentChangesSinceShown: Sendable {
    /// The context of the layers that the view shows.
    let context: SVGBaseContext
    /// The elements that the changes made again.
    let elements: ChangedElements
  }

  /// The view of a rendering, which the rendering holds weakly, and only holds on the main actor while it shows its
  /// result, so that the view is never released off the main thread.
  private struct RenderingTarget: Sendable {
    weak var view: SVGUIView?

    /// Shows the result of the rendering in the view, unless the view has been released.
    @MainActor
    func finishRendering(ofRendering generation: Int, show: @MainActor (SVGUIView) -> Void) {
      view?.finishRendering(ofRendering: generation, show: show)
    }
  }

  /// The layers of a frame, with the render nodes that the next frame can reuse and the document at its time, or
  /// none for a frame that looks the same as the one that the view shows.
  private enum LayerFrame: Sendable {
    /// A frame, with the context with the style sheets in other files that the rendering read, or `nil`.
    case changed(
      layers: RenderedContainer, nodes: RenderNodeCache, styled: SVGBaseContext, resolved: SVGBaseContext?,
      animatedImages: AnimatedImages)
    case unchanged
  }
}

extension SVGUIView: DocumentHost {
  func documentDidChange() {
    // The layer is displayed once for the changes made until then.
    setNeedsDisplay()
    documentDidChangeWhileEditing()
    // The tasks that wait for the animations go on after the changes, also in a view whose layer isn't displayed, such
    // as one that isn't on screen. The changes made until then are applied together.
    guard !finishWaiters.isEmpty, !appliesChangesForWaiters else { return }
    appliesChangesForWaiters = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      appliesChangesForWaiters = false
      applyDocumentChanges()
    }
  }

  func cssAnimations() -> [CSSAnimationID] {
    applyDocumentChanges()
    return baseContext.cssAnimations()
  }

  func documentAnimationEnd() -> Double {
    applyDocumentChanges()
    return animationEnd
  }

  func playback(of id: CSSAnimationID) -> (playback: AnimationPlayback, time: Double)? {
    applyDocumentChanges()
    return baseContext.playback(of: id).map { ($0, displayedTime.seconds) }
  }

  func changePlayback(of id: CSSAnimationID, _ change: (inout AnimationPlayback, Double) -> Void) {
    applyDocumentChanges()
    guard var playback = baseContext.playback(of: id) else { return }
    let previous = playback
    change(&playback, displayedTime.seconds)
    guard playback != previous else { return }
    animationsDidChange(baseContext.settingPlayback(playback, of: id))
  }

  func beginSMILAnimation(_ element: ElementID) {
    beginSMILAnimation(element, at: displayedTime)
  }

  /// Begins the SMIL animation of an animation element at a time of the timeline.
  func beginSMILAnimation(_ element: ElementID, at time: Duration) {
    applyDocumentChanges()
    guard let context = baseContext.beginningSMILAnimation(element, at: time.seconds) else { return }
    animationsDidChange(context)
  }

  /// Begins and ends the SMIL animations that a click on elements does at a time of the timeline.
  func click(_ elements: Set<ElementID>, at time: Duration) {
    guard let context = baseContext.clicking(elements, at: time.seconds) else { return }
    animationsDidChange(context)
  }

  func endSMILAnimation(_ element: ElementID) {
    applyDocumentChanges()
    guard let context = baseContext.endingSMILAnimation(element, at: displayedTime.seconds) else { return }
    animationsDidChange(context)
  }

  func computedValue(of property: String, for element: ElementID) -> String? {
    applyDocumentChanges()
    return baseContext.at(time: displayedTime.seconds).computedValue(of: property, for: element)
  }

  func pathMeasure(of element: ElementID) -> PathMeasure? {
    measuringBuilder().pathMeasure(of: element)
  }

  func textPath(of element: ElementID) -> (measure: PathMeasure, startOffset: Double)? {
    measuringBuilder().textPath(of: element)
  }

  func textShapes() -> [ElementID: TextShape] {
    applyDocumentChanges()
    func shapes(in size: CGSize) -> [ElementID: TextShape] {
      RenderTreeBuilder(
        base: baseContext, viewPort: CGRect(origin: .zero, size: size), scale: displayScale,
        resources: resourceLoader
      ).textShapes()
    }
    guard bounds.isEmpty else { return shapes(in: bounds.size) }
    // Only the shapes that are the same in views of different sizes are known before the view has a size.
    let others = shapes(in: CGSize(width: 200, height: 300))
    return shapes(in: CGSize(width: 100, height: 70)).filter { others[$0.key] == $0.value }
  }

  /// The builder that measures the document with its changes at the time that the view displays.
  private func measuringBuilder() -> RenderTreeBuilder {
    applyDocumentChanges()
    return RenderTreeBuilder(
      base: baseContext.at(time: displayedTime.seconds), viewPort: CGRect(origin: .zero, size: bounds.size),
      scale: displayScale, resources: resourceLoader)
  }

  func hits(at point: CGPoint, tolerance: CGFloat) async -> [ElementID] {
    // The document is rendered into the bounds of the view.
    let origin = bounds.origin
    guard let tree = await sharedHitTestingTree() else { return [] }
    return await Self.hits(in: tree, at: CGPoint(x: point.x - origin.x, y: point.y - origin.y), tolerance: tolerance)
  }

  /// The frontmost shape at a point of the view, with the `<use>` elements that show it, or `nil` if there is none.
  func frontmostHit(at point: CGPoint) async -> RenderID? {
    let origin = bounds.origin
    guard let tree = await sharedHitTestingTree() else { return nil }
    return await Self.frontmostHit(in: tree, at: CGPoint(x: point.x - origin.x, y: point.y - origin.y))
  }

  /// The render tree for hit testing of the document with its changes, at the time that the view displays, or `nil`
  /// if building it is cancelled.
  private func sharedHitTestingTree() async -> RenderTree? {
    applyDocumentChanges()
    let rect = bounds
    let inputs = HitTestingInputs(
      document: documentGeneration, size: rect.size, scale: displayScale, contentMode: contentMode,
      externalResources: configuration.externalResources)
    let key = HitTestingKey(inputs: inputs, context: contextGeneration, time: displayedTime)
    let task: Task<RenderTree?, Never>
    if let hitTesting, hitTesting.key == key {
      task = hitTesting.tree
    } else {
      hitTestingTreeCount += 1
      let base = baseContext
      let scale = displayScale
      let time = displayedTime
      let fit = ContentFit(contentMode)
      let resources = resourceLoader
      // The tree reuses the nodes of the tree before for the same view and document, where the changes since leave
      // them as they are.
      let previous = hitTestingNodes.flatMap { $0.inputs == inputs ? $0 : nil }
      let reused = previous.map { (context: $0.context, nodes: $0.nodes, changes: hitTestingChanges) }
      if reused != nil { reusingHitTestingTreeCount += 1 }
      hitTestingChanges = ChangedElements()
      hitTestingNodes = nil
      task = Task {
        await Self.hitTestingTree(
          base: base, size: rect.size, scale: scale, time: time, fit: fit, resources: resources, reusing: reused)
      }
      hitTesting = (key, task, base)
    }
    guard let tree = await task.value else {
      // A tree that wasn't built is built again for the next hit test.
      if hitTesting?.key == key { hitTesting = nil }
      return nil
    }
    // The nodes are kept once the tree is built, unless a newer tree started meanwhile.
    if let hitTesting, hitTesting.key == key {
      hitTestingNodes = (inputs, hitTesting.context, tree.reusableNodes)
    }
    return tree
  }

  /// What the render trees for hit testing are built for besides the document and the time, whose trees can reuse
  /// the nodes of one another.
  private struct HitTestingInputs: Equatable {
    let document: Int
    let size: CGSize
    let scale: CGFloat
    let contentMode: UIView.ContentMode
    let externalResources: ExternalResources
  }

  /// What a render tree for hit testing is built for.
  private struct HitTestingKey: Equatable {
    let inputs: HitTestingInputs
    let context: Int
    let time: Duration
  }

  /// The render tree of a document at a time for hit testing, in a rectangle of a size at its origin, built off the
  /// main actor as a rendering is, or `nil` if building it is cancelled.
  ///
  /// - Parameter reused: The context of the tree before, its nodes, and the elements that the changes of the document
  ///   made again since, or `nil` to build every node.
  @concurrent
  private static func hitTestingTree(
    base: SVGBaseContext, size: CGSize, scale: CGFloat, time: Duration, fit: ContentFit,
    resources: ExternalResourceLoader,
    reusing reused: (context: SVGBaseContext, nodes: RenderNodeCache, changes: ChangedElements)?
  ) async -> RenderTree? {
    let resolved =
      base.needsExternalStyleSheets ? await base.resolvingExternalStyleSheets(loader: resources, at: time.seconds) : base
    guard !Task.isCancelled else { return nil }
    let styled = resolved.at(time: time.seconds)
    // The nodes that the changes can make differently are made again, and every one where they can make every one.
    let changed = reused.flatMap { styled.changedNodes(since: $0.context, by: $0.changes) }
    // The tree keeps its nodes for the next one, so a tree that reuses none is built with no changed nodes.
    var builder = RenderTreeBuilder(
      base: styled, viewPort: CGRect(origin: .zero, size: size), scale: scale,
      reusing: changed != nil ? reused?.nodes ?? RenderNodeCache() : RenderNodeCache(), changed: changed?.nodes ?? [],
      resources: resources)
    builder.collectsHitAreas = true
    return await builder.build(fit: fit)
  }

  /// The elements at a point of a render tree for hit testing, found off the main actor.
  @concurrent
  private static func hits(in tree: RenderTree, at point: CGPoint, tolerance: CGFloat) async -> [ElementID] {
    tree.hits(at: point, tolerance: tolerance)
  }

  /// The frontmost shape at a point of a render tree for hit testing, found off the main actor.
  @concurrent
  private static func frontmostHit(in tree: RenderTree, at point: CGPoint) async -> RenderID? {
    tree.frontmostHit(at: point)
  }

  func snapshot(size: CGSize?, at time: Duration?, scale: CGFloat?) async throws(SVGRenderingError) -> CGImage {
    // The changes can change the size of the document.
    applyDocumentChanges()
    // A view that hasn't been laid out has no size yet.
    let size = size ?? (bounds.isEmpty ? intrinsicContentSize : bounds.size)
    return try await snapshot(rect: CGRect(origin: .zero, size: size), at: time ?? displayedTime, scale: scale)
  }

  func snapshot(of element: ElementID, scale: CGFloat?) async throws(SVGRenderingError) -> SVGDocument.ElementSnapshot? {
    applyDocumentChanges()
    let rect = bounds
    let document = documentGeneration
    let rendered = try await Self.makeElementImage(
      of: element, size: rect.size, scale: scale ?? displayScale, wideGamut: displaysWideGamut, base: baseContext,
      time: displayedTime, fit: ContentFit(contentMode), resources: resourceLoader, imageDocuments: presentation.imageDocuments,
      timeoutDuration: configuration.timeoutDuration
    ).get()
    adoptStyleSheets(of: rendered.resolved, ofDocument: document)
    // The document is rendered into the bounds of the view.
    return rendered.snapshot.map {
      SVGDocument.ElementSnapshot(image: $0.image, frame: $0.frame.offsetBy(dx: rect.minX, dy: rect.minY))
    }
  }

  func geometry(of element: ElementID, includesStroke: Bool, includesPath: Bool) async -> ElementGeometry? {
    applyDocumentChanges()
    let rect = bounds
    let document = documentGeneration
    let found = await Self.geometry(
      of: element, base: baseContext, size: rect.size, scale: displayScale, time: displayedTime,
      fit: ContentFit(contentMode), resources: resourceLoader, includesStroke: includesStroke,
      includesPath: includesPath)
    adoptStyleSheets(of: found.resolved, ofDocument: document)
    // The document is rendered into the bounds of the view.
    return found.geometry?.concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
  }

  /// The geometry of an element of a document at a time, in a rectangle of a size at its origin, found off the main
  /// actor as a rendering is, with the context that has the style sheets in other files that it read, if it read
  /// any.
  @concurrent
  private static func geometry(
    of element: ElementID, base: SVGBaseContext, size: CGSize, scale: CGFloat, time: Duration, fit: ContentFit,
    resources: ExternalResourceLoader, includesStroke: Bool, includesPath: Bool
  ) async -> (geometry: ElementGeometry?, resolved: SVGBaseContext?) {
    let resolved =
      base.needsExternalStyleSheets ? await base.resolvingExternalStyleSheets(loader: resources, at: time.seconds) : base
    guard !Task.isCancelled else { return (nil, nil) }
    let builder = RenderTreeBuilder(
      base: resolved.at(time: time.seconds), viewPort: CGRect(origin: .zero, size: size), scale: scale,
      resources: resources)
    let geometry = await builder.geometry(
      of: element, fit: fit, includesStroke: includesStroke, includesPath: includesPath)
    return (geometry, base.needsExternalStyleSheets ? resolved : nil)
  }

  /// Whether changes of the document start CSS transitions: not in a view that doesn't play animations, or that Reduce
  /// Motion holds, which shows the new values at once.
  private var changesStartTransitions: Bool {
    configuration.animation != .none && !isHeldByReduceMotion
  }

  /// The characters that text or a span of text renders, and where they are in the user space of the text, if the
  /// document were a scratch copy of it, at the time that the view displays. The view doesn't take in the changes of
  /// the copy, so measuring text written into it doesn't change what the view shows or note a change.
  func characterGeometry(of element: ElementID, writtenIn scratch: SVGDocument)
    -> (text: [Character], characters: [CharacterGeometry?])?
  {
    let (tree, changes) = scratch.takeChanges()
    let base = baseContext.changing(
      to: tree, changes: changes, at: displayedTime.seconds, startsTransitions: changesStartTransitions)
    let builder = RenderTreeBuilder(
      base: base.at(time: displayedTime.seconds), viewPort: CGRect(origin: .zero, size: bounds.size),
      scale: displayScale, resources: resourceLoader)
    return builder.characterGeometry(of: element)
  }

  /// The characters that text or a span of text of the document with its changes renders, and where they are in the
  /// user space of the text, at the time that the view displays, found on the main actor for the text that is edited.
  func editedCharacterGeometry(of element: ElementID) -> (text: [Character], characters: [CharacterGeometry?])? {
    applyDocumentChanges()
    let builder = RenderTreeBuilder(
      base: baseContext.at(time: displayedTime.seconds), viewPort: CGRect(origin: .zero, size: bounds.size),
      scale: displayScale, resources: resourceLoader)
    return builder.characterGeometry(of: element)
  }

  func characterGeometry(of element: ElementID) async -> (text: [Character], characters: [CharacterGeometry?])? {
    applyDocumentChanges()
    let document = documentGeneration
    let found = await Self.characterGeometry(
      of: element, base: baseContext, size: bounds.size, scale: displayScale, time: displayedTime,
      resources: resourceLoader)
    adoptStyleSheets(of: found.resolved, ofDocument: document)
    return found.geometry
  }

  /// The characters of text of a document at a time and where they are, found off the main actor as a rendering is,
  /// with the context that has the style sheets in other files that it read, if it read any.
  @concurrent
  private static func characterGeometry(
    of element: ElementID, base: SVGBaseContext, size: CGSize, scale: CGFloat, time: Duration,
    resources: ExternalResourceLoader
  ) async -> (geometry: (text: [Character], characters: [CharacterGeometry?])?, resolved: SVGBaseContext?) {
    let resolved =
      base.needsExternalStyleSheets ? await base.resolvingExternalStyleSheets(loader: resources, at: time.seconds) : base
    guard !Task.isCancelled else { return (nil, nil) }
    let builder = RenderTreeBuilder(
      base: resolved.at(time: time.seconds), viewPort: CGRect(origin: .zero, size: size), scale: scale,
      resources: resources)
    let geometry = builder.characterGeometry(of: element)
    guard !Task.isCancelled else { return (nil, nil) }
    return (geometry, base.needsExternalStyleSheets ? resolved : nil)
  }

  /// Shows the document with animations that play in another way, and runs the clock while they change.
  private func animationsDidChange(_ context: SVGBaseContext) {
    baseContext = context
    // Only the values of the animated elements change, so a frame shows the layers that don't change as they are.
    if configuration.animation == .none {
      setNeedsDisplay()
    } else {
      renderFrame()
    }
    updatePlayback()
    resumeFinishedWaiters()
  }

  func waitUntilFinished(_ id: CSSAnimationID) async {
    applyDocumentChanges()
    guard !baseContext.isFinished(id, at: displayedTime.seconds) else { return }
    let token = nextFinishWaiterToken
    nextFinishWaiterToken += 1
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        // A task that is cancelled before it waits doesn't wait.
        guard !Task.isCancelled else { return continuation.resume() }
        finishWaiters.append((token, id, continuation))
      }
    } onCancel: { [weak self] in
      // The handler can run on any thread, and runs before the task waits if it's cancelled already, so the waiter is
      // resumed on the main actor, after it's added.
      Task { @MainActor in self?.resumeFinishWaiter(token) }
    }
  }

  /// Lets the task go on that waits with a token, if it still waits.
  private func resumeFinishWaiter(_ token: Int) {
    guard let index = finishWaiters.firstIndex(where: { $0.token == token }) else { return }
    finishWaiters.remove(at: index).continuation.resume()
  }

  /// Lets the tasks go on that wait for the animations that have finished at the time that the view displays, or
  /// that no element runs.
  fileprivate func resumeFinishedWaiters() {
    guard !finishWaiters.isEmpty else { return }
    let time = displayedTime.seconds
    resumeWaiters { baseContext.isFinished($0, at: time) }
  }

  /// Lets the tasks go on that wait for the animations that pass a check.
  fileprivate func resumeWaiters(where finished: (CSSAnimationID) -> Bool) {
    var waiting = [(token: Int, id: CSSAnimationID, continuation: CheckedContinuation<Void, Never>)]()
    for waiter in finishWaiters {
      if finished(waiter.id) {
        waiter.continuation.resume()
      } else {
        waiting.append(waiter)
      }
    }
    finishWaiters = waiting
  }
}

extension Duration {
  /// The duration in seconds.
  var seconds: Double {
    let (seconds, attoseconds) = components
    return Double(seconds) + Double(attoseconds) / 1e18
  }

  /// The duration as a dispatch time interval, which counts whole nanoseconds.
  var dispatchTimeInterval: DispatchTimeInterval {
    let (seconds, attoseconds) = components
    let (nanoseconds, overflow) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
    return overflow ? .never : .nanoseconds(Int(nanoseconds + attoseconds / 1_000_000_000))
  }
}

extension ContentFit {
  /// How the view fits its document in its bounds with a content mode.
  init(_ contentMode: UIView.ContentMode) {
    switch contentMode {
    case .scaleToFill:
      self.init(preserveAspectRatio: .none)
    case .scaleAspectFit:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .mid, yAlign: .mid, option: .meet))
    case .scaleAspectFill:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .mid, yAlign: .mid, option: .slice))
    case .redraw:
      // The document is stretched to the bounds, as with `scaleToFill`.
      self.init(preserveAspectRatio: .none)
    case .center:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .mid, yAlign: .mid))
    case .top:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .mid, yAlign: .min))
    case .bottom:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .mid, yAlign: .max))
    case .left:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .min, yAlign: .mid))
    case .right:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .max, yAlign: .mid))
    case .topLeft:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .min, yAlign: .min))
    case .topRight:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .max, yAlign: .min))
    case .bottomLeft:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .min, yAlign: .max))
    case .bottomRight:
      self.init(preserveAspectRatio: PreserveAspectRatio(xAlign: .max, yAlign: .max))
    @unknown default:
      self.init(preserveAspectRatio: .none)
    }
  }
}
