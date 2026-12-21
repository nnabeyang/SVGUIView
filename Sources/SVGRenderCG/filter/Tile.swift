import Accelerate
import CoreGraphics
import Foundation
import SVGCore

extension CGPainter {
  /// Repeats the rectangle `tile` of the input of a `feTile` in x and y from its origin, and draws the result clipped
  /// to the subregion into `cgContext`.
  ///
  /// The part of the tile outside the filter region is transparent black, and a tile without pixels draws nothing.
  /// The pixels are copied as they are, without a conversion of the color space.
  func tile(
    _ tile: CGRect, input: SVGFilterInput?, srcImage: CGImage, inImage: CGImage, subregion: CGRect,
    bitmapRect: CGRect, cgContext: CGContext, results: [String: CGImage]
  ) -> CGImage? {
    // The pixels are copied as 4 bytes, which they are in the bitmaps of the filter.
    guard srcImage.bitsPerPixel == 32,
      let format = vImage_CGImageFormat(
        bitsPerComponent: srcImage.bitsPerComponent,
        bitsPerPixel: srcImage.bitsPerPixel,
        colorSpace: srcImage.colorSpace!,
        bitmapInfo: srcImage.bitmapInfo),
      let source = inputBuffer(input, format: format, srcImage: srcImage, inImage: inImage, results: results)
    else { return nil }
    defer { source.free() }
    // The tiles in pixels, from the minimum x and y of the bitmap, where the tile with the index 0 is at the minimum x
    // and y of the tile, as in the user space.
    let columns = Tiling(origin: (tile.minX - bitmapRect.minX) * scale, size: tile.width * scale)
    let rows = Tiling(origin: (tile.minY - bitmapRect.minY) * scale, size: tile.height * scale)
    guard !columns.source.isEmpty, !rows.source.isEmpty else { return cgContext.makeImage() }
    guard let output = Self.tiled(source, columns: columns, rows: rows) else { return nil }
    defer { output.free() }
    guard let image = try? output.createCGImage(format: format) else { return nil }
    cgContext.clip(to: subregion)
    cgContext.draw(image, in: bitmapRect)
    return cgContext.makeImage()
  }

  /// The tiles of a row or a column, in pixels.
  ///
  /// The tile with the index i starts at the pixel nearest to `origin + i * size`, as Filter Effects 1 places it, so
  /// that a size of a fraction of a pixel doesn't move the tiles further from their places, one after another. The
  /// tiles are as wide as the pixels between their starts, which differ by a pixel when the size has a fraction.
  struct Tiling {
    /// Where the first tile starts, in pixels, which can be a fraction of one.
    let origin: CGFloat
    /// The size of a tile, in pixels.
    let size: CGFloat
    /// The pixels of the tile with the index 0, which every tile copies.
    var source: Range<Int> { start(0)..<start(1) }

    func start(_ index: Int) -> Int {
      Int((origin + CGFloat(index) * size).rounded())
    }

    /// The pixel of the tile with the index 0 that a pixel copies.
    ///
    /// A tile wider than the tile with the index 0 copies its last pixel again.
    func sourceIndex(_ index: Int) -> Int {
      var tile = Int(((CGFloat(index) - origin) / size).rounded(.down))
      // The rounding of the starts can put the pixel in the tile before or after.
      if start(tile) > index {
        tile -= 1
      } else if start(tile + 1) <= index {
        tile += 1
      }
      let source = source
      return min(max(source.lowerBound + index - start(tile), source.lowerBound), source.upperBound - 1)
    }
  }

  /// A buffer of the size of `source` that repeats the tile of the columns and the rows of `source`, which is
  /// transparent black where it's outside `source`.
  ///
  /// The rows of the buffers start at the maximum y, so the rows of `rows` are counted from the last one.
  private static func tiled(_ source: vImage_Buffer, columns tileColumns: Tiling, rows tileRows: Tiling)
    -> vImage_Buffer?
  {
    let columns = Int(source.width)
    let rows = Int(source.height)
    guard let output = try? vImage_Buffer(width: columns, height: rows, bitsPerPixel: 32) else { return nil }
    let bytesPerPixel = 4
    // The column and the row of `source` that each column and row of the output copies, or `nil` outside `source`.
    func sourceIndex(_ index: Int, of tiling: Tiling, count: Int) -> Int? {
      let tiled = tiling.sourceIndex(index)
      return (0..<count).contains(tiled) ? tiled : nil
    }
    let sourceColumns = (0..<columns).map { sourceIndex($0, of: tileColumns, count: columns) }
    for y in 0..<rows {
      let row = output.data.advanced(by: y * output.rowBytes)
      guard let sourceY = sourceIndex(rows - 1 - y, of: tileRows, count: rows).map({ rows - 1 - $0 }) else {
        memset(row, 0, columns * bytesPerPixel)
        continue
      }
      let sourceRow = source.data.advanced(by: sourceY * source.rowBytes)
      for (x, sourceX) in sourceColumns.enumerated() {
        if let sourceX {
          memcpy(row.advanced(by: x * bytesPerPixel), sourceRow.advanced(by: sourceX * bytesPerPixel), bytesPerPixel)
        } else {
          memset(row.advanced(by: x * bytesPerPixel), 0, bytesPerPixel)
        }
      }
    }
    return output
  }
}
