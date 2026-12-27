import SVGUIView
import Testing

extension SnapshotTests {
  /// The tests written for SVGUIView, for cases that the tests from other projects don't cover.
  @MainActor
  @Suite
  struct SVGUIViewCustomTests {
    @Test(arguments: SVGFile.all(root: "custom", in: "color"))
    func color(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "filters"))
    func filters(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "image"))
    func image(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "masking"))
    func masking(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "painting"))
    func painting(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "selectors"))
    func selectors(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    /// Documents rendered at the size that they give the view, so that the reference images have that size.
    @Test(arguments: SVGFile.all(root: "custom", in: "sizing"))
    func sizing(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file, atIntrinsicSize: true)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "structure"))
    func structure(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "text"))
    func text(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "transform"))
    func transform(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "values"))
    func values(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    @Test(arguments: SVGFile.all(root: "custom", in: "variables"))
    func variables(_ file: SVGFile) async throws {
      try await assertSVGSnapshot(of: file)
    }

    /// The times that documents with animations are rendered at, which the arguments of a test read from outside
    /// the main actor.
    nonisolated private static let times: [Duration] = [
      .zero, .milliseconds(500), .seconds(1), .milliseconds(1500), .milliseconds(2500),
    ]

    @Test(arguments: SVGFile.all(root: "custom", in: "animation"), times)
    func animation(_ file: SVGFile, at time: Duration) async throws {
      try await assertSVGSnapshot(of: file, at: time)
    }

    /// Documents whose animations begin and end with taps, after each tap.
    @Test(arguments: SVGFile.tapped(root: "custom", in: "interaction"))
    func interaction(_ file: SVGFile, tapping taps: [LinkTap]) async throws {
      try await assertSVGSnapshots(of: file, tapping: taps)
    }

    /// Documents whose root element gets the class `changed`, which starts transitions, rendered at the times of the
    /// transitions.
    @Test(arguments: SVGFile.all(root: "custom", in: "transition"), times)
    func transition(_ file: SVGFile, at time: Duration) async throws {
      try await assertSVGSnapshot(of: file, at: time) { $0.rootElement?.classList.add("changed") }
    }
  }
}
