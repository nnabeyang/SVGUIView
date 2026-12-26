import Foundation
import SVGCore

/// A document or an element of it as it was when an app asked to write it, which is written to a file in the
/// background while the document changes.
struct SVGFileWriter: Sendable {
  /// Called before the file is written, which tests change the document and cancel the task in.
  @TaskLocal static var observer: (@Sendable () async -> Void)?

  /// The tree that the document or the element is in, or `nil` for an element that no longer exists.
  let tree: DocumentTree?
  /// The element to write, or `nil` for the document.
  let element: ElementID?
  let textShapes: [ElementID: TextShape]

  /// Writes the file next to where it's going to be, and moves it there when it's complete, so that a file that's
  /// there stays as it is until then.
  @concurrent
  func write(to url: URL) async throws {
    await Self.observer?()
    try Task.checkCancellation()
    // The file that a symbolic link refers to is replaced, and not the link.
    let url = url.resolvingSymlinksInPath()
    let files = FileManager.default
    var isDirectory: ObjCBool = false
    let exists = files.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
    // Replacing would remove the directory with everything in it.
    guard !isDirectory.boolValue else {
      throw CocoaError(.fileWriteFileExists, userInfo: [NSURLErrorKey: url])
    }
    let directory = try files.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
    defer { try? files.removeItem(at: directory) }
    let temporary = directory.appending(component: url.lastPathComponent, directoryHint: .notDirectory)
    try Data().write(to: temporary)
    let file = try FileHandle(forWritingTo: temporary)
    do {
      var xml = XMLOutput { (data: Data) throws in
        try Task.checkCancellation()
        try autoreleasepool { try file.write(contentsOf: data) }
      }
      if let element {
        _ = try tree?.writeXML(of: element, textShapes: textShapes, into: &xml)
      } else {
        try tree?.writeXML(textShapes: textShapes, into: &xml)
      }
      try xml.flush()
    } catch {
      try? file.close()
      throw error
    }
    try file.close()
    try Task.checkCancellation()
    if exists {
      _ = try files.replaceItemAt(url, withItemAt: temporary)
    } else {
      try files.moveItem(at: temporary, to: url)
    }
  }
}
