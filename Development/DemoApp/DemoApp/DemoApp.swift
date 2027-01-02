import SwiftUI

@main
struct DemoApp: App {
  var body: some Scene {
    WindowGroup {
      ContentView()
    }
    // The pictures of the demonstrations are taller than they are wide. The size is for a window on a Mac.
    .defaultSize(width: 560, height: 800)
  }
}
