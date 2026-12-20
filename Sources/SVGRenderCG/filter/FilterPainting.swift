import Accelerate
import CoreGraphics
import Foundation
import SVGCore

extension CGPainter {
  /// Paints an element with its filter, whose region is limited to what shows of the context.
  func paint(_ filtered: FilteredNode, into cgContext: CGContext) async {
    let (painter, filtered) = filterPainting(
      of: filtered, ctm: cgContext.ctm, showing: cgContext.boundingBoxOfClipPath)
    guard let source = await painter.sourceImage(of: filtered),
      let result = await painter.filterResult(of: filtered, source: source)
    else { return }
    await painter.draw(result, of: filtered, into: cgContext)
  }

  /// The largest number of pixels of a bitmap of a filter, as in WebKit.
  static let maximumFilterArea: CGFloat = 4096 * 4096
  /// The longest side of a bitmap of a filter in pixels, as in WebKit.
  static let maximumFilterSide: CGFloat = 16384

  /// The painter of the bitmaps of a filter whose result is drawn into a context whose transform is `ctm`, and the
  /// element with its filter region limited to what shows of the context.
  ///
  /// The painter has the scale that `bitmapScale(for:)` gives the user space of the element, made smaller where it
  /// would clamp the boxes of a blur, which would then blur less, as Skia blurs a large standard deviation at a
  /// lower scale, and where the bitmaps would have more than `maximumFilterArea` pixels or a side longer than
  /// `maximumFilterSide`, as WebKit and Firefox do, so that a filter of a large region in an enlarged space doesn't
  /// take much longer than the pixels it shows. The values of the primitives, such as their offsets and their standard deviations, are in pixels at the
  /// scale of the painter, so the filter runs at that scale as a whole.
  ///
  /// - Parameter showing: The rectangle of the context that shows, in its coordinates, or `nil` if the filter region
  ///   isn't limited.
  package func filterPainting(
    of filtered: FilteredNode, ctm: CGAffineTransform, showing visible: CGRect?
  ) -> (painter: CGPainter, filtered: FilteredNode) {
    var bitmapScale = bitmapScale(for: filtered.transform.concatenating(ctm))
    // A blur whose boxes would be clamped at the scale blurs less than it does at the scale of the painter, so the
    // filter runs at a scale where they aren't, but no lower than the scale of the painter.
    let deviation = GaussianBlurPrimitive.largestDeviation(of: filtered.primitives)
    if deviation * bitmapScale > GaussianBlurPrimitive.largestUnclampedDeviation {
      bitmapScale = max(min(bitmapScale, scale), GaussianBlurPrimitive.largestUnclampedDeviation / deviation)
    }
    let painter = CGPainter(scale: bitmapScale)
    let limited = painter.visiblePart(of: filtered, showing: visible)
    let width = limited.effectRect.width * painter.scale
    let height = limited.effectRect.height * painter.scale
    guard width > 0, height > 0, width.isFinite, height.isFinite else { return (painter, limited) }
    let reduction = min(
      (Self.maximumFilterArea / (width * height)).squareRoot(), Self.maximumFilterSide / max(width, height), 1)
    guard reduction < 1 else { return (painter, painter.aligned(limited, ctm: ctm)) }
    let reduced = CGPainter(scale: painter.scale * reduction)
    return (reduced, reduced.visiblePart(of: filtered, showing: visible))
  }

  /// The element with the bitmaps of its filter on the pixels of a context whose transform is `ctm`, if the bitmaps
  /// have the pixels of the context, which they don't where a blur or the size of the region makes them coarser.
  private func aligned(_ filtered: FilteredNode, ctm: CGAffineTransform) -> FilteredNode {
    let device = filtered.transform.concatenating(ctm)
    guard let pixelScale = Self.pixelScale(of: device), abs(pixelScale - scale) <= scale * 1e-6 else { return filtered }
    return filtered.aligned(on: Self.pixels(of: filtered.effectRect, on: device, scale: scale), scale: scale)
  }

  /// The element with its filter region limited to a rectangle that shows of a context that its result is drawn
  /// into, so that the bitmaps of a huge region, or of one far away that a transform brings into the context, can be
  /// made.
  private func visiblePart(of filtered: FilteredNode, showing visible: CGRect?) -> FilteredNode {
    guard let visible, filtered.transform.isInvertible else { return filtered }
    return filtered.limited(toVisible: visible.applying(filtered.transform.inverted()), scale: scale)
  }

  /// Draws the result of a filter into its filter region with the transform of the element, clipped by its clip path,
  /// masked by its mask and with its opacity, in this order.
  ///
  /// The result covers the pixels of the filter bitmap, which can go past the filter region by part of a pixel.
  package func draw(_ result: CGImage, of filtered: FilteredNode, into cgContext: CGContext) async {
    cgContext.saveGState()
    cgContext.setBlendMode(filtered.blendMode)
    cgContext.concatenate(filtered.transform)
    // The clip path and the mask cover the filter region, which the result can go past the bounds of the element in.
    if let clip = filtered.clip {
      await apply(clip, to: cgContext, extent: filtered.effectRect)
    }
    switch filtered.mask {
    case .none:
      break
    case .clipToZero:
      cgContext.clip(to: .zero)
    case .mask(let mask):
      await apply(mask, to: cgContext, extent: filtered.effectRect)
    }
    cgContext.clip(to: filtered.effectRect)
    cgContext.setAlpha(filtered.opacity)
    cgContext.draw(result, in: bitmapRect(of: filtered))
    cgContext.restoreGState()
  }

  /// The rectangle that the bitmaps of a filter cover at the scale, from `FilteredNode.bitmapRect(scale:)`.
  package func bitmapRect(of filtered: FilteredNode) -> CGRect {
    filtered.bitmapRect(scale: scale)
  }

  /// The element without its filter, painted into a bitmap of the filter region in sRGB, or `nil` if the bitmap can't
  /// be made or the task is cancelled. `color-interpolation` doesn't apply to `<filter>`, and no browser composites
  /// the source in another space.
  package func sourceImage(of filtered: FilteredNode) async -> CGImage? {
    guard
      let graphics = CGContext.bitmap(
        size: bitmapRect(of: filtered).size, scale: scale, space: SVGColorInterpolation.sRGB.colorSpace),
      await paintSource(of: filtered, into: graphics)
    else { return nil }
    return graphics.makeImage()
  }

  /// Paints the element without its filter into a cleared bitmap of the filter region at the scale, which is in sRGB,
  /// and returns `false` if the task is cancelled.
  package func paintSource(of filtered: FilteredNode, into graphics: CGContext) async -> Bool {
    let rect = bitmapRect(of: filtered)
    let transform = CGAffineTransform(scaleX: scale, y: scale)
      .translatedBy(x: -rect.minX, y: -rect.minY)
    graphics.saveGState()
    defer { graphics.restoreGState() }
    graphics.concatenate(transform)
    guard !Task.isCancelled else { return false }
    if let source = filtered.source {
      await paint(source, into: graphics)
    }
    return true
  }

  /// The result of the primitives of a filter on the image of the element from `sourceImage(of:)`, as an image of
  /// the filter region in the color space of `color-interpolation-filters`, or `nil` if its bitmap can't be made.
  ///
  /// A primitive whose result can't be made, or a cancelled task, ends the filter with the result of the primitives
  /// before it.
  package func filterResult(of filtered: FilteredNode, source srcImage: CGImage) async -> CGImage? {
    let bitmapRect = bitmapRect(of: filtered)
    guard
      let filterCgContext = CGContext.bitmap(
        size: bitmapRect.size, scale: scale, space: filtered.colorInterpolationFilters.colorSpace)
    else { return nil }
    let transform = CGAffineTransform(scaleX: scale, y: scale)
      .translatedBy(x: -bitmapRect.minX, y: -bitmapRect.minY)
    filterCgContext.concatenate(transform)
    filterCgContext.saveGState()
    var results = [String: CGImage]()
    var inputImage = srcImage
    for step in filtered.primitives {
      // Leave the loop rather than return, so that the graphics states stay balanced. A cancelled rendering
      // throws its image away.
      if Task.isCancelled { break }
      await Task.yield()
      // Clear the bitmap without the clip of the primitive before.
      filterCgContext.restoreGState()
      filterCgContext.saveGState()
      filterCgContext.clear(bitmapRect)
      guard
        let clippedImage = await apply(
          step, srcImage: srcImage, inImage: inputImage, bitmapRect: bitmapRect,
          cgContext: filterCgContext, results: results)
      else { break }
      if let result = step.result {
        results[result] = clippedImage
      }
      inputImage = clippedImage
      RenderingProgress.onFilterPrimitive?()
    }
    return inputImage
  }

  /// Applies a primitive to its inputs, drawing the result into `cgContext`, and returns the result clipped to the
  /// primitive subregion, or `nil` if it can't be made.
  ///
  /// - Parameter bitmapRect: The rectangle that the bitmaps of the filter cover, which the images are drawn into.
  private func apply(
    _ step: FilterStep, srcImage: CGImage, inImage: CGImage, bitmapRect: CGRect,
    cgContext: CGContext, results: [String: CGImage]
  ) async -> CGImage? {
    let subregion = step.subregion
    switch step.primitive {
    case .image(let image):
      return await self.image(
        image, colorSpace: step.colorSpace, subregion: subregion, bitmapRect: bitmapRect, cgContext: cgContext)
    case .blend(let mode, let input, let input2):
      return blend(
        mode: mode, input: input, input2: input2, srcImage: srcImage, inImage: inImage, subregion: subregion,
        bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .colorMatrix(let input, let matrix):
      return colorMatrix(
        matrix, input: input, colorSpace: step.colorSpace, srcImage: srcImage, inImage: inImage, subregion: subregion,
        bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .componentTransfer(let input, let red, let green, let blue, let alpha):
      return componentTransfer(
        (red, green, blue, alpha), input: input, colorSpace: step.colorSpace, srcImage: srcImage, inImage: inImage,
        subregion: subregion, bitmapRect: bitmapRect, cgContext: cgContext,
        results: results)
    case .composite(let compositeOperator, let k, let input, let input2):
      return composite(
        compositeOperator, k: k, input: input, input2: input2, colorSpace: step.colorSpace, srcImage: srcImage,
        inImage: inImage, subregion: subregion, bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .convolveMatrix(let input, let matrix):
      return convolveMatrix(
        matrix, input: input, colorSpace: step.colorSpace, srcImage: srcImage, inImage: inImage, subregion: subregion,
        bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .lighting(let input, let lighting):
      return self.lighting(
        lighting, input: input, colorSpace: step.colorSpace, srcImage: srcImage, inImage: inImage, subregion: subregion,
        bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .displacementMap(let input, let input2, let scale, let x, let y):
      return displacementMap(
        scale: scale, x: x, y: y, input: input, input2: input2, colorSpace: step.colorSpace, srcImage: srcImage,
        inImage: inImage, subregion: subregion, bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .morphology(let input, let morphologyOperator, let radius):
      return morphology(
        morphologyOperator, radius: radius, input: input, colorSpace: step.colorSpace, srcImage: srcImage,
        inImage: inImage, subregion: subregion, bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .tile(let input, let tile):
      return self.tile(
        tile, input: input, srcImage: srcImage, inImage: inImage, subregion: subregion,
        bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .flood(let color):
      return flood(
        color: color, srcImage: srcImage, inImage: inImage, subregion: subregion, bitmapRect: bitmapRect, cgContext: cgContext)
    case .gaussianBlur(let blur):
      return blur.apply(
        srcImage: srcImage, inImage: inImage, subregion: subregion, bitmapRect: bitmapRect,
        cgContext: cgContext, results: results, colorSpace: step.colorSpace, scale: scale)
    case .merge(let inputs):
      return merge(
        inputs: inputs, colorSpace: step.colorSpace, srcImage: srcImage, inImage: inImage, subregion: subregion,
        bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .offset(let input, let translation):
      return offset(
        translation: translation, input: input, srcImage: srcImage, inImage: inImage, subregion: subregion,
        bitmapRect: bitmapRect, cgContext: cgContext, results: results)
    case .turbulence(let turbulence):
      return self.turbulence(
        turbulence, colorSpace: step.colorSpace, subregion: subregion, bitmapRect: bitmapRect, cgContext: cgContext)
    }
  }

  private func blend(
    mode: CGBlendMode, input: SVGFilterInput?, input2: SVGFilterInput?, srcImage: CGImage, inImage: CGImage,
    subregion: CGRect, bitmapRect: CGRect, cgContext: CGContext,
    results: [String: CGImage]
  ) -> CGImage? {
    guard
      let format = vImage_CGImageFormat(
        bitsPerComponent: srcImage.bitsPerComponent,
        bitsPerPixel: srcImage.bitsPerPixel,
        colorSpace: srcImage.colorSpace!,
        bitmapInfo: srcImage.bitmapInfo),
      let image1 = inputImage(input, format: format, srcImage: srcImage, inImage: inImage, results: results),
      let image2 = inputImage(input2, format: format, srcImage: srcImage, inImage: inImage, results: results)
    else { return nil }
    // The subregion clips the result, rather than the inputs being drawn into it.
    cgContext.clip(to: subregion)
    cgContext.draw(image2, in: bitmapRect)
    cgContext.setBlendMode(mode)
    cgContext.draw(image1, in: bitmapRect)

    return cgContext.makeImage()
  }

  private func flood(
    color: [UInt8], srcImage: CGImage, inImage: CGImage, subregion: CGRect, bitmapRect: CGRect, cgContext: CGContext
  ) -> CGImage? {
    guard
      var format = vImage_CGImageFormat(
        bitsPerComponent: srcImage.bitsPerComponent,
        bitsPerPixel: srcImage.bitsPerPixel,
        colorSpace: srcImage.colorSpace!,
        bitmapInfo: srcImage.bitmapInfo),
      var inputBuffer = try? vImage_Buffer(cgImage: inImage, format: format)
    else { return nil }
    defer { inputBuffer.free() }
    var color = color
    vImageBufferFill_ARGB8888(
      &inputBuffer,
      &color,
      vImage_Flags(kvImageNoFlags))

    // The image uses the memory of the buffer, which is freed after the image is drawn below.
    guard
      let image = vImageCreateCGImageFromBuffer(
        &inputBuffer,
        &format,
        { _, _ in },
        nil,
        vImage_Flags(kvImageNoAllocate),
        nil)?.takeRetainedValue()
    else {
      return nil
    }
    cgContext.clip(to: subregion)
    cgContext.draw(image, in: bitmapRect)
    return cgContext.makeImage()
  }

  private func merge(
    inputs: [SVGFilterInput?], colorSpace: SVGColorInterpolation, srcImage: CGImage, inImage: CGImage,
    subregion: CGRect, bitmapRect: CGRect, cgContext: CGContext,
    results: [String: CGImage]
  ) -> CGImage? {
    // The inputs are converted to the color space of the primitive, and composited in the bitmap of the filter.
    guard
      let format = vImage_CGImageFormat(
        bitsPerComponent: srcImage.bitsPerComponent,
        bitsPerPixel: srcImage.bitsPerPixel,
        colorSpace: colorSpace.colorSpace,
        bitmapInfo: srcImage.bitmapInfo)
    else { return nil }
    // The subregion clips the result, rather than the inputs being drawn into it.
    cgContext.clip(to: subregion)

    for input in inputs {
      guard let image = inputImage(input, format: format, srcImage: srcImage, inImage: inImage, results: results)
      else { return nil }
      cgContext.draw(image, in: bitmapRect)
    }
    return cgContext.makeImage()
  }

  /// Moves the input, clipped by the subregion.
  private func offset(
    translation: CGAffineTransform, input: SVGFilterInput?, srcImage: CGImage, inImage: CGImage, subregion: CGRect,
    bitmapRect: CGRect, cgContext: CGContext, results: [String: CGImage]
  ) -> CGImage? {
    guard
      let format = vImage_CGImageFormat(
        bitsPerComponent: srcImage.bitsPerComponent,
        bitsPerPixel: srcImage.bitsPerPixel,
        colorSpace: srcImage.colorSpace!,
        bitmapInfo: srcImage.bitmapInfo),
      let image = inputImage(input, format: format, srcImage: srcImage, inImage: inImage, results: results)
    else { return nil }
    cgContext.clip(to: subregion)
    cgContext.concatenate(translation)
    cgContext.draw(image, in: bitmapRect)
    return cgContext.makeImage()
  }
}
