import CoreGraphics
import Foundation
import SVGCore
import Synchronization
import Testing

@testable import SVGUIView

// The renderings of several tests occupy the threads of the cooperative thread pool, which CI machines have few of,
// so run them one at a time.
@MainActor
@Suite("SVGUIView", .serialized, .endsAfterPatience)
struct SVGUIViewTests {
  /// A view that shows its document as a still image, in one image, whose renderings the tests check.
  private func makeView(_ svg: String, timeoutDuration: Duration = patience) -> SVGUIView {
    let view = SVGUIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20), data: Data(svg.utf8))
    view.configuration = SVGUIViewConfiguration(timeoutDuration: timeoutDuration, animation: .none)
    return view
  }

  /// A view of a large document, which is parsed off the main actor, so that the views of the tests that run at the
  /// same time can show their renderings meanwhile. Parsing one on the main actor took more than a minute on a slow
  /// CI machine. The documents have no text, which would need the fonts of text styles that the view installs.
  private func makeLargeView(_ svg: String, timeoutDuration: Duration = patience) async -> SVGUIView {
    let data = Data(svg.utf8)
    let view = SVGUIView(
      frame: CGRect(x: 0, y: 0, width: 20, height: 20), baseContext: await Self.parse(data), data: data)
    view.configuration = SVGUIViewConfiguration(timeoutDuration: timeoutDuration, animation: .none)
    return view
  }

  @concurrent
  private static func parse(_ data: Data) async -> SVGBaseContext {
    SVGParser.parse(data: data)
  }

  private func makeImage() throws -> CGImage {
    let context = try #require(
      CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    return try #require(context.makeImage())
  }

  private static let square =
    #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><rect width="20" height="20"/></svg>"#

  /// The width in pixels of the image that the view shows.
  private func shownWidth(_ view: SVGUIView) -> Int? {
    guard let contents = view.viewLayer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
    return (contents as! CGImage).width
  }

  /// Waits until the view shows an image of the given width in points, which a rendering in the background
  /// shows when it finishes.
  private func waitForImage(
    in view: SVGUIView, width: CGFloat, sourceLocation: SourceLocation = #_sourceLocation
  ) async throws {
    let pixels = Int((width * mainScreenScale).rounded(.up))
    try await waitUntil(
      "The view shows an image \(shownWidth(view).map(String.init) ?? "nil") pixels wide, not \(pixels)",
      sourceLocation: sourceLocation
    ) { shownWidth(view) == pixels }
  }

  /// Renders the view as UIKit does when it displays the view.
  private func render(_ view: SVGUIView) {
    view.layoutIfNeeded()
    view.viewLayer.displayIfNeeded()
  }

  @Test("a snapshot is the rendered document")
  func takeSnapshot() async throws {
    let view = makeView(
      #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><rect width="20" height="20"/></svg>"#)
    let image = try await view.takeSnapshot()
    // The image is rendered at the screen's scale.
    let pixels = Int(20 * mainScreenScale)
    #expect(image.cgImage?.width == pixels)
    #expect(image.cgImage?.height == pixels)
  }

  @Test("a snapshot of a document without a root svg element throws missingRootElement")
  func takeSnapshotWithoutRootElement() async {
    let view = makeView(#"<svg xmlns="http://www.example.org/notsvg"><rect width="20" height="20"/></svg>"#)
    await #expect(throws: SVGRenderingError.missingRootElement) {
      try await view.takeSnapshot()
    }
  }

  @Test(
    "a snapshot of a rectangle without a width or a height throws zeroSizedRect",
    arguments: [
      CGRect(x: 0, y: 0, width: 0, height: 20),
      CGRect(x: 0, y: 0, width: 20, height: 0),
    ])
  func takeSnapshotOfZeroSizedRect(rect: CGRect) async {
    let view = makeView(
      #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><rect width="20" height="20"/></svg>"#)
    await #expect(throws: SVGRenderingError.zeroSizedRect) {
      try await view.takeSnapshot(rect: rect)
    }
  }

  @Test("a snapshot of a view without a size throws zeroSizedRect")
  func takeSnapshotOfZeroSizedView() async {
    let view = makeView(
      #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><rect width="20" height="20"/></svg>"#)
    view.frame = .zero
    await #expect(throws: SVGRenderingError.zeroSizedRect) {
      try await view.takeSnapshot()
    }
  }

  @Test(
    "a snapshot of a rectangle too large to allocate throws allocationFailed",
    arguments: [
      // Core Graphics can't allocate the bitmap.
      CGRect(x: 0, y: 0, width: 1e15, height: 1e15),
      // The bytes of a row don't fit in `Int`.
      CGRect(x: 0, y: 0, width: 1e18, height: 20),
      // The number of pixels doesn't fit in `Int`.
      CGRect(x: 0, y: 0, width: 1e30, height: 20),
    ])
  func takeSnapshotOfHugeRect(rect: CGRect) async {
    let view = makeView(Self.square)
    await #expect(throws: SVGRenderingError.allocationFailed) {
      try await view.takeSnapshot(rect: rect)
    }
  }

  /// The red, green, blue and alpha components of a pixel of an image, from the top left.
  private func pixel(of image: PlatformImage, x: Int, y: Int) throws -> [UInt8] {
    let cgImage = try #require(image.cgImage)
    var components = [UInt8](repeating: 0, count: 4)
    let context = try #require(
      CGContext(
        data: &components, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(cgImage, in: CGRect(x: -x, y: y - cgImage.height + 1, width: cgImage.width, height: cgImage.height))
    return components
  }

  @Test("an element with a filter in a hugely reduced user space is drawn, as the bitmaps of the filter are as fine as the pixels need")
  func filterInHugelyReducedSpace() async throws {
    let view = makeView(
      #"""
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20">
        <!-- A filter region is limited to around the viewBox, which is huge in the user space of the inner svg. -->
        <filter id="huge">
          <feOffset dx="0" dy="0"/>
        </filter>
        <svg width="10" height="20" viewBox="0 0 1000000000000000000000 2000000000000000000000">
          <rect width="1000000000000000000000" height="2000000000000000000000" fill="red" filter="url(#huge)"/>
        </svg>
        <rect x="10" width="10" height="20" fill="lime"/>
      </svg>
      """#)
    let image = try await view.takeSnapshot()
    let scale = Int(mainScreenScale)
    let filtered = try pixel(of: image, x: 5 * scale, y: 10 * scale)
    let other = try pixel(of: image, x: 15 * scale, y: 10 * scale)
    #expect(filtered == [255, 0, 0, 255])
    #expect(other == [0, 255, 0, 255])
  }

  @Test("a group with a clip path is drawn when it contains a pattern or a mask")
  func clippedGroupWithPattern() async throws {
    let view = makeView(
      #"""
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20">
        <clipPath id="c"><rect width="10" height="20"/></clipPath>
        <g clip-path="url(#c)">
          <g><pattern id="p" width="2" height="2"/><mask id="m"/></g>
          <rect width="20" height="20" fill="lime"/>
        </g>
      </svg>
      """#)
    let image = try await view.takeSnapshot()
    let scale = Int(mainScreenScale)
    #expect(try pixel(of: image, x: 5 * scale, y: 10 * scale) == [0, 255, 0, 255])
    #expect(try pixel(of: image, x: 15 * scale, y: 10 * scale) == [0, 0, 0, 0])
  }

  @Test("a snapshot that takes longer than the timeout throws timedOut")
  func takeSnapshotTimesOut() async {
    // Rendering checks for cancellation between elements, so many groups make it stop soon after the timeout.
    let groups = String(repeating: #"<g><rect width="20" height="20"/></g>"#, count: 10_000)
    let view = await makeLargeView(
      #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20">\#(groups)</svg>"#, timeoutDuration: .zero)
    await #expect(throws: SVGRenderingError.timedOut) {
      try await view.takeSnapshot()
    }
  }

  /// A document with a filter of many blurs, which takes seconds to render, and checks for cancellation between
  /// them.
  private static let blurs = #"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20">
      <filter id="blur">\#(String(repeating: #"<feGaussianBlur stdDeviation="10"/>"#, count: blurCount))</filter>
      <rect width="20" height="20" filter="url(#blur)"/>
    </svg>
    """#
  private static let blurCount = 10_000

  /// Checks that a rendering that returned stopped in the middle of the filter, and paints nothing afterwards.
  ///
  /// The tests count the primitives instead of timing the renderings, since the time depends on how busy the
  /// machine is.
  private func expectStopped(_ counter: PrimitiveCounter, sourceLocation: SourceLocation = #_sourceLocation)
    async throws
  {
    let painted = counter.value
    #expect(painted < Self.blurCount, "The rendering painted all the primitives", sourceLocation: sourceLocation)
    // Nothing shows that a rendering painted nothing more, so the check waits for the time that painting a few
    // primitives takes.
    try await Task.sleep(for: .milliseconds(200))
    #expect(
      counter.value == painted, "The rendering painted primitives after it returned", sourceLocation: sourceLocation)
  }

  @Test("a rendering that times out stops in the middle of a filter", .endsAfterPatience)
  func timeoutStopsFilter() async throws {
    let view = await makeLargeView(Self.blurs, timeoutDuration: .milliseconds(200))
    view.frame.size = CGSize(width: 600, height: 600)
    let counter = PrimitiveCounter()
    let error = await RenderingProgress.$onFilterPrimitive.withValue({ counter.paint() }) {
      () async -> SVGRenderingError? in
      do throws(SVGRenderingError) {
        _ = try await view.takeSnapshot()
        return nil
      } catch {
        return error
      }
    }
    #expect(error == .timedOut)
    try await expectStopped(counter)
  }

  @Test("a cancelled rendering stops building a filter before its next primitive", .endsAfterPatience)
  func cancellationStopsBuildingFilter() async {
    let view = await makeLargeView(Self.blurs)
    let built = Mutex(0)
    let cancelledAt = 10
    // The filter is built in the task that the timeout cancels. Cancelling that task while it builds a primitive, as
    // the timeout can, makes the number of primitives that it builds not depend on the time.
    let image = await RenderingProgress.$onFilterPrimitiveBuilding.withValue({
      let count = built.withLock { count in
        count += 1
        return count
      }
      if count == cancelledAt { withUnsafeCurrentTask { $0?.cancel() } }
    }) {
      try? await view.takeSnapshot()
    }
    #expect(image == nil)
    #expect(built.withLock { $0 } == cancelledAt, "The rendering built primitives after it was cancelled")
  }

  /// Occupies a thread until the task is cancelled, and returns `nil` as a cancelled rendering does, or returns at the
  /// deadline.
  ///
  /// It's busy rather than asleep, since the system can run the handlers of dispatch queues on other threads in place
  /// of threads that sleep, and a timeout would fire there whatever its priority is.
  @concurrent
  private static func occupyThread(until deadline: ContinuousClock.Instant) async -> Bool? {
    while !Task.isCancelled {
      if ContinuousClock.now >= deadline { return true }
    }
    return nil
  }

  // The timeout has to run above the priority of the renderings, and they can have up to the high priority.
  @Test(
    "a timeout stops renderings that occupy every thread of the cooperative thread pool",
    arguments: [TaskPriority.medium, .high])
  func timeoutWhileRenderingsOccupyEveryThread(priority: TaskPriority) async {
    // The time that a timeout takes depends on how busy the machine is, so the test doesn't limit it. The deadline
    // only ends the renderings whose timeouts don't fire, which then return a value.
    let deadline = ContinuousClock.now + patience
    // Twice as many renderings as cores fill every thread of the pool, and the threads of dispatch queues of the
    // same quality of service.
    let renderings = (0..<ProcessInfo.processInfo.activeProcessorCount * 2).map { _ in
      Task(priority: priority) { @concurrent in
        await withRenderingTimeout(.milliseconds(100)) { await Self.occupyThread(until: deadline) }
      }
    }
    for rendering in renderings {
      #expect(await rendering.value == .failure(.timedOut))
    }
  }

  @Test("cancelling the task that waits for a snapshot stops the rendering in the middle", .endsAfterPatience)
  func cancellingSnapshotStopsRendering() async throws {
    let view = await makeLargeView(Self.blurs)
    view.frame.size = CGSize(width: 600, height: 600)
    let counter = PrimitiveCounter()
    // The rendering inherits the task-local value from the task that it renders for.
    let task = RenderingProgress.$onFilterPrimitive.withValue({ counter.paint() }) {
      Task { _ = try await view.takeSnapshot() }
    }
    await counter.waitUntilPainting()
    task.cancel()
    let result = await task.result
    #expect(throws: SVGRenderingError.cancelled) { try result.get() }
    try await expectStopped(counter)
  }

  @Test("releasing a view stops its rendering in the middle", .endsAfterPatience)
  func releasingViewStopsRendering() async throws {
    var view: SVGUIView? = await makeLargeView(Self.blurs)
    view?.frame.size = CGSize(width: 600, height: 600)
    let counter = PrimitiveCounter()
    try RenderingProgress.$onFilterPrimitive.withValue({ counter.paint() }) {
      render(try #require(view))
    }
    let task = try #require(view?.renderingTask)
    await counter.waitUntilPainting()
    weak let released = view
    view = nil
    #expect(released == nil)
    #expect(task.isCancelled)
    await task.value
    try await expectStopped(counter)
  }

  @Test("a view gives the fonts of text styles to the documents that it parses")
  func textStyleFonts() {
    _ = makeView(#"<svg xmlns="http://www.w3.org/2000/svg"/>"#)
    #expect(SystemFontDatabaseCoreText.textStyleDescriptor != nil)
  }

  @Test(
    "text whose family is a text style has the font of the system at its own size and weight",
    arguments: [
      "Headline", "Body", "Title0", "Title1", "Title2", "Title3", "Title4", "Subhead", "Footnote", "Caption1", "Caption2",
      "ShortHeadline", "ShortBody", "ShortSubhead", "ShortFootnote", "ShortCaption1", "TallBody",
    ])
  func textStyleFontIsDrawn(name: String) async throws {
    func image(_ family: String, weight: Int) async throws -> Data {
      let view = SVGUIView(
        frame: CGRect(x: 0, y: 0, width: 100, height: 30),
        data: Data(
          """
          <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 30">
            <text x="2" y="22" font-family="\(family)" font-weight="\(weight)" font-size="20">Styles</text>
          </svg>
          """.utf8))
      return try #require(try await view.takeSnapshot().pngData())
    }
    for weight in [400, 700] {
      let drawn = try await image("UICTFontTextStyle\(name)", weight: weight)
      #expect(drawn == (try await image("system-ui", weight: weight)))
      #expect(drawn != (try await image("No such font", weight: weight)))
    }
  }

  @Test("a rendering may take ten seconds by default")
  func defaultTimeout() {
    #expect(SVGUIViewConfiguration().timeoutDuration == .seconds(10))
  }

  @Test("a view plays the animations of its document by default, and Reduce Motion holds them")
  func defaultAnimation() {
    #expect(SVGUIViewConfiguration().animation == .play)
    #expect(!SVGUIViewConfiguration().playsWithReduceMotion)
    #expect(SVGUIView(frame: .zero).configuration.animation == .play)
  }

  @Test(
    "a rendering that timed out, was cancelled or couldn't allocate its image keeps the image that the view shows",
    arguments: [SVGRenderingError.timedOut, .cancelled, .allocationFailed])
  func showKeepsImage(error: SVGRenderingError) throws {
    let view = makeView(#"<svg xmlns="http://www.w3.org/2000/svg"/>"#)
    let image = try makeImage()
    view.show(.success(image))
    view.show(.failure(error))
    let contents = try #require(view.viewLayer.contents)
    #expect(contents as AnyObject === image)
  }

  @Test(
    "a rendering that has nothing to show clears the image that the view shows",
    arguments: [SVGRenderingError.missingRootElement, .zeroSizedRect])
  func showClearsImage(error: SVGRenderingError) throws {
    let view = makeView(#"<svg xmlns="http://www.w3.org/2000/svg"/>"#)
    view.show(.success(try makeImage()))
    view.show(.failure(error))
    #expect(view.viewLayer.contents == nil)
  }

  @Test("setting the data that a view displays does not render it again")
  func settingSameDataDoesNotRenderAgain() async throws {
    let view = makeView(Self.square)
    render(view)
    try await waitForImage(in: view, width: 20)
    // New data marks the layer for display as it's set.
    view.data = Data(Self.square.utf8)
    #expect(!view.viewLayer.needsDisplay())
    view.data = Data(Self.square.replacingOccurrences(of: "<rect", with: "<circle").utf8)
    #expect(view.viewLayer.needsDisplay(), "New data renders the view again")
  }

  @Test("a view renders again at its new size when its size changes")
  func rendersAgainWhenResized() async throws {
    let view = makeView(Self.square)
    render(view)
    try await waitForImage(in: view, width: 20)
    view.frame.size = CGSize(width: 40, height: 20)
    view.layoutIfNeeded()
    #expect(view.viewLayer.needsDisplay())
    render(view)
    try await waitForImage(in: view, width: 40)
  }

  @Test("a view keeps showing its image until it renders again at its new size")
  func keepsImageWhileRenderingAgain() async throws {
    let view = makeView(Self.square)
    render(view)
    try await waitForImage(in: view, width: 20)
    let image = try #require(view.viewLayer.contents)
    view.frame.size = CGSize(width: 40, height: 20)
    render(view)
    // The rendering for the new size has started but not finished, so that the view does not blink.
    let contents = try #require(view.viewLayer.contents)
    #expect(contents as AnyObject === image as AnyObject)
    try await waitForImage(in: view, width: 40)
  }

  @Test("a new rendering cancels the one in progress")
  func newRenderingCancelsOlderOne() async throws {
    let view = makeView(Self.square)
    render(view)
    let older = try #require(view.renderingTask)
    view.frame.size = CGSize(width: 40, height: 20)
    render(view)
    let newer = try #require(view.renderingTask)
    #expect(older.isCancelled)
    #expect(!newer.isCancelled)
    try await waitForImage(in: view, width: 40)
  }

  @Test("a view does not render again when only its position changes")
  func doesNotRenderAgainWhenMoved() async throws {
    let view = makeView(Self.square)
    render(view)
    try await waitForImage(in: view, width: 20)
    view.frame.origin = CGPoint(x: 10, y: 10)
    view.layoutIfNeeded()
    #expect(!view.viewLayer.needsDisplay())
  }

  @Test("a view renders again when its content mode changes to another one")
  func rendersAgainWhenContentModeChanges() async throws {
    let view = makeView(Self.square)
    view.contentMode = .scaleAspectFit
    render(view)
    try await waitForImage(in: view, width: 20)
    view.contentMode = .scaleAspectFit
    #expect(!view.viewLayer.needsDisplay())
    view.contentMode = .scaleAspectFill
    #expect(view.viewLayer.needsDisplay())
  }

  @Test("a rendering that finishes after a newer one does not replace its image")
  func olderRenderingDoesNotReplaceNewerOne() async throws {
    // Blurring a large bitmap takes much longer than blurring a small one.
    let view = makeView(
      #"""
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20">
        <filter id="blur"><feGaussianBlur stdDeviation="5"/></filter>
        <rect width="20" height="20" filter="url(#blur)"/>
      </svg>
      """#)
    view.frame.size = CGSize(width: 1000, height: 1000)
    render(view)
    let older = try #require(view.renderingTask)
    view.frame.size = CGSize(width: 10, height: 10)
    view.setNeedsDisplay()
    render(view)
    try await waitForImage(in: view, width: 10)
    await older.value
    #expect(shownWidth(view) == Int((10 * mainScreenScale).rounded(.up)))
  }

  /// The smallest growth of a measure of the process over rounds of renderings.
  ///
  /// The measures count the memory of the whole process, so the other tests that run at the same time make the growth
  /// larger in some rounds, while a rendering that keeps what it allocates makes it large in every round.
  private func smallestGrowth(
    of measure: () -> Int, rounds: Int = 3, renderings: Int, render: () async throws -> Void
  ) async throws -> Int {
    var smallest = Int.max
    for _ in 0..<rounds {
      let before = measure()
      for _ in 0..<renderings { try await render() }
      smallest = min(smallest, measure() - before)
    }
    return smallest
  }

  /// The bytes that malloc has handed out and that are not freed yet.
  private func mallocBytesInUse() -> Int {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return statistics.size_in_use
  }

  @Test(
    "rendering a filter again and again does not keep using more memory",
    arguments: [
      #"<feGaussianBlur stdDeviation="5"/>"#,
      #"<feFlood flood-color="red" result="flood"/><feGaussianBlur in="flood" stdDeviation="5"/>"#,
      #"<feFlood flood-color="red"/>"#,
      #"<feOffset dx="5" dy="5"/>"#,
      #"<feBlend in="SourceGraphic" in2="SourceGraphic" mode="multiply"/>"#,
      #"<feMerge><feMergeNode in="SourceGraphic"/><feMergeNode/></feMerge>"#,
    ])
  func filterDoesNotLeak(primitives: String) async throws {
    let view = makeView(
      #"""
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
        <filter id="filter">\#(primitives)</filter>
        <rect width="100" height="100" fill="green" filter="url(#filter)"/>
      </svg>
      """#)
    view.contentMode = .scaleAspectFit
    // The view is as large as the document, so that the filter runs at the scale of the snapshot. It's 3 on every
    // screen, because on a screen of the scale 1 the bitmaps are so small that the other tests can allocate as much as
    // a leak of them.
    let scale: CGFloat = 3
    view.frame.size = CGSize(width: 100, height: 100)
    for _ in 0..<2 { _ = try await view.takeSnapshot(scale: scale) }
    // The footprint of the process does not show the leak in the simulator, so count what malloc hands out.
    let renderings = 100
    let growth = try await smallestGrowth(of: mallocBytesInUse, renderings: renderings) {
      _ = try await view.takeSnapshot(scale: scale)
    }
    // A leak keeps at least one bitmap of the view, which is smaller than the filter region, per rendering, in every
    // round. The allocations of the other tests can make a round grow by more than a few bitmaps, but not every one.
    let pixels = 100 * scale
    let bitmap = Int(pixels * pixels) * 4
    #expect(
      growth < bitmap * renderings / 4,
      "Memory grew by \(growth / 1_048_576) MB over \(renderings) renderings; a bitmap is \(bitmap / 1_048_576) MB")
  }

  /// The bytes of virtual memory that the process has.
  private func virtualBytes() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return Int(info.virtual_size)
  }

  @Test("a snapshot does not keep its bitmap until the timeout")
  func snapshotReleasesBitmapBeforeTimeout() async throws {
    let view = makeView(Self.square, timeoutDuration: .seconds(60))
    view.frame.size = CGSize(width: 400, height: 400)
    for _ in 0..<2 { _ = try await view.takeSnapshot() }
    // The bitmaps that Core Graphics renders into are not allocated by malloc, so count the virtual memory,
    // which runs out on a device before the physical memory does.
    let renderings = 100
    let growth = try await smallestGrowth(of: virtualBytes, renderings: renderings) {
      _ = try await view.takeSnapshot()
    }
    // Keeping the bitmap of each rendering until the timeout keeps all of them, in every round. The allocations of
    // the other tests can make a round grow by more than a few bitmaps, but not every one.
    let pixels = (100 * mainScreenScale).rounded(.up)
    let bitmap = Int(pixels * pixels) * 4
    #expect(
      growth < bitmap * renderings / 4,
      "Virtual memory grew by \(growth / 1_048_576) MB over \(renderings) renderings; a bitmap is \(bitmap / 1_048_576) MB")
  }
}

/// Counts the filter primitives that renderings paint, and tells when they have painted a few.
private final class PrimitiveCounter: Sendable {
  private let count = Mutex(0)
  private let painting: AsyncStream<Void>
  private let continuation: AsyncStream<Void>.Continuation
  /// How many primitives make the renderings count as painting.
  private let threshold = 10

  init() {
    (painting, continuation) = AsyncStream.makeStream()
  }

  var value: Int { count.withLock { $0 } }

  /// Counts a primitive that a rendering painted.
  func paint() {
    if count.withLock({ count in
      count += 1
      return count
    }) == threshold {
      continuation.finish()
    }
  }

  /// Waits until the renderings have painted a few primitives.
  func waitUntilPainting() async {
    for await _ in painting {}
  }
}
