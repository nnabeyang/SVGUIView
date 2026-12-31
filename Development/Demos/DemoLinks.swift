import SwiftUI

/// The links to the demonstrations of the document API, which the demo app lists on its first screen. The UI tests open
/// a demonstration with the button of its label, such as `Type Text`, which macOS doesn't have, since SVGUIView edits
/// text only on iOS.
struct DemoLinks: View {
  var body: some View {
    Section("Demos") {
      NavigationLink(value: DragDemo()) {
        Label("Drag a Shape", systemImage: "hand.draw")
      }
      NavigationLink(value: HitTestDemo()) {
        Label("Hit Testing", systemImage: "hand.tap")
      }
      NavigationLink(value: LinkDemo()) {
        Label("Links", systemImage: "link")
      }
      NavigationLink(value: DrawDemo()) {
        Label("Draw and Share", systemImage: "scribble")
      }
      #if canImport(UIKit)
      NavigationLink(value: TextDemo()) {
        Label("Type Text", systemImage: "character.cursor.ibeam")
      }
      #endif
    }
  }
}

extension View {
  /// Shows the demonstrations that ``DemoLinks`` opens, in the navigation stack around the view.
  func demoDestinations() -> some View {
    let demonstrations =
      self
      .navigationDestination(for: DragDemo.self) { _ in DragDemoView() }
      .navigationDestination(for: HitTestDemo.self) { _ in HitTestDemoView() }
      .navigationDestination(for: LinkDemo.self) { _ in LinkDemoView() }
      .navigationDestination(for: DrawDemo.self) { _ in DrawDemoView() }
    #if canImport(UIKit)
    return demonstrations.navigationDestination(for: TextDemo.self) { _ in TextDemoView() }
    #else
    return demonstrations
    #endif
  }

  /// Shows the title of a demonstration in the bar of iOS, which leaves more space for the picture. A window of macOS
  /// has only one place for it.
  func inlineNavigationTitle() -> some View {
    #if canImport(UIKit)
    navigationBarTitleDisplayMode(.inline)
    #else
    self
    #endif
  }
}
