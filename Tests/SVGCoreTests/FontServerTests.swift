#if os(macOS)
import CoreGraphics
import Foundation
import Testing

@testable import SVGCore

@Suite("Font server")
struct FontServerTests {
  /// The first lookups of a process are the ones that can wait forever, so they are made in a process of their own.
  @Test("the first lookups of a process end, also when more of them start at once than the machine has cores")
  func firstLookups() async {
    await #expect(processExitsWith: .success) {
      // A lookup that never ends blocks every thread of the tasks, so a thread of its own ends the process.
      Thread {
        Thread.sleep(forTimeInterval: 20)
        exit(EXIT_FAILURE)
      }.start()
      let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
      let families = ["Missing", "Helvetica", "Times", "system-ui"]
      await withTaskGroup(of: Void.self) { group in
        for index in 0..<(ProcessInfo.processInfo.activeProcessorCount * 8) {
          group.addTask {
            // The names of fonts that aren't installed differ, so that each is looked up.
            let family = families[index % families.count] + (index % families.count == 0 ? "\(index)" : "")
            let svg = """
              <svg xmlns="http://www.w3.org/2000/svg" width="100" height="100">
                <text y="50" font-family="\(family)" font-size="\(10 + index)">a\u{6F22}\u{D55C}</text>
              </svg>
              """
            _ = await RenderTreeBuilder(base: SVGParser.parse(data: Data(svg.utf8)), viewPort: bounds, scale: 1).build(fit: ContentFit(preserveAspectRatio: PreserveAspectRatio(xAlign: .mid, yAlign: .mid, option: .meet)))
          }
        }
      }
    }
  }
}
#endif
