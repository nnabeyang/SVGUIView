import Foundation

/// UTF-8 XML that is written piece by piece: into memory, or to a function that takes it as soon as there's enough of
/// it, so that the whole of it is never in memory.
package struct XMLOutput<Failure: Error> {
  /// What is written and not flushed yet, which is everything if nothing takes it.
  package private(set) var buffer = Data()
  private let flushedSize: Int
  /// Takes a piece of what is written.
  private let receive: ((Data) throws(Failure) -> Void)?

  /// Writes to a function that takes pieces of about a size in bytes. ``flush()`` gives it the last one.
  package init(flushedSize: Int = 1 << 16, receive: @escaping (Data) throws(Failure) -> Void) {
    self.flushedSize = flushedSize
    self.receive = receive
    buffer.reserveCapacity(flushedSize)
  }

  /// Gives what is left to the function that takes it.
  package mutating func flush() throws(Failure) {
    guard let receive, !buffer.isEmpty else { return }
    try receive(buffer)
    buffer.removeAll(keepingCapacity: true)
  }

  /// Writes markup as it is.
  mutating func append(_ markup: String) throws(Failure) {
    try append(markup, escaping: { _ in nil })
  }

  /// Writes an attribute after a space, with the characters that would end its value or that XML normalizes escaped.
  mutating func append(attribute name: String, value: String) throws(Failure) {
    try append(" " + name + "=\"")
    try append(value) { byte in
      switch byte {
      case UInt8(ascii: "&"): "&amp;"
      case UInt8(ascii: "<"): "&lt;"
      case UInt8(ascii: ">"): "&gt;"
      case UInt8(ascii: "\""): "&quot;"
      case UInt8(ascii: "\t"): "&#9;"
      case UInt8(ascii: "\n"): "&#10;"
      case UInt8(ascii: "\r"): "&#13;"
      default: nil
      }
    }
    try append("\"")
  }

  /// Writes character data, with the characters that would start markup escaped, and a carriage return kept as it is.
  mutating func append(text: String) throws(Failure) {
    try append(text) { byte in
      switch byte {
      case UInt8(ascii: "&"): "&amp;"
      case UInt8(ascii: "<"): "&lt;"
      case UInt8(ascii: ">"): "&gt;"
      case UInt8(ascii: "\r"): "&#13;"
      default: nil
      }
    }
  }

  /// Writes a string with some of its characters escaped, which are all ASCII, so that no byte of another character is
  /// one of them. The string is copied a part at a time, since the data of an image can be in it.
  @inline(__always)
  private mutating func append(_ string: String, escaping escaped: (UInt8) -> StaticString?) throws(Failure) {
    let bytes = string.utf8
    var start = bytes.startIndex
    while start != bytes.endIndex {
      let end = bytes.index(start, offsetBy: 1 << 14, limitedBy: bytes.endIndex) ?? bytes.endIndex
      let part = bytes[start..<end]
      if part.withContiguousStorageIfAvailable({ append($0, escaping: escaped) }) == nil {
        Array(part).withUnsafeBufferPointer { append($0, escaping: escaped) }
      }
      start = end
      if receive != nil, buffer.count >= flushedSize {
        try flush()
      }
    }
  }

  @inline(__always)
  private mutating func append(_ bytes: UnsafeBufferPointer<UInt8>, escaping escaped: (UInt8) -> StaticString?) {
    var start = 0
    for index in bytes.indices {
      guard let escaped = escaped(bytes[index]) else { continue }
      buffer.append(contentsOf: bytes[start..<index])
      escaped.withUTF8Buffer { buffer.append(contentsOf: $0) }
      start = index + 1
    }
    buffer.append(contentsOf: bytes[start...])
  }
}

extension XMLOutput where Failure == Never {
  /// Writes into memory, as ``buffer``.
  package init() {
    flushedSize = .max
    receive = nil
  }
}
