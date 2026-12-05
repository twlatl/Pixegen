import AppKit

/// What the Gradient tool in the tool rail is doing: drawing a gradient, or pouring the foreground color (G, then
/// Shift-G to step between them).
nonisolated enum GradientToolMode: String, CaseIterable, Sendable {
    case gradient = "Gradient"
    case paintBucket = "Paint Bucket"
}

/// The Paint Bucket's options-bar settings.
nonisolated struct BucketSettings: Equatable, Sendable {
    /// How far (0–255) each channel may differ from the clicked color and still be filled.
    var tolerance = 32
    /// Only similar pixels connected to the clicked one, rather than every similar pixel.
    var contiguous = true
    /// Read the visible composite rather than just the active layer.
    var sampleAllLayers = false
    var opacity: CGFloat = 1
}

private nonisolated struct BucketJob: @unchecked Sendable {
    let image: CGImage
    let point: CGPoint
    let settings: WandSettings
}

private nonisolated struct BucketResult: @unchecked Sendable {
    let path: CGPath?
    let error: Error?
}

extension EditorSession {
    func toggleGradientToolMode() {
        gradientToolMode = gradientToolMode == .gradient ? .paintBucket : .gradient
    }

    /// The Paint Bucket: fills the pixels similar to the one at `point` (document pixels) and connected to it with
    /// the foreground color, inside the selection if there is one, as one undo step. On a mask the palette is
    /// black and white, so it reveals or hides.
    func paintBucket(at point: CGPoint) async {
        guard canEditPixels, !isProjectBusy, let document, let layer = activeLayer,
              point.x >= 0, point.y >= 0, point.x < document.size.width, point.y < document.size.height,
              let sample = selectionSample(document, sampleAllLayers: bucketSettings.sampleAllLayers) else { return }
        var matching = WandSettings()
        matching.tolerance = bucketSettings.tolerance
        matching.contiguous = bucketSettings.contiguous
        let job = BucketJob(image: sample, point: point, settings: matching)
        isProjectBusy = true
        let result = await Task.detached(priority: .userInitiated) { () -> BucketResult in
            do { return BucketResult(path: try MagicWand.select(in: job.image, at: job.point, settings: job.settings), error: nil) }
            catch { return BucketResult(path: nil, error: error) }
        }.value
        isProjectBusy = false
        if let error = result.error { brushError = error.localizedDescription; return }
        guard self.document?.id == document.id, self.activeLayerID == layer.id, let path = result.path else { return }
        let mask = isMaskSelected
        let value = paletteColor(background: false)
        let color = mask
            ? CGColor(gray: value.red, alpha: 1)
            : CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [value.red, value.green, value.blue, 1])!
        let opacity = bucketSettings.opacity
        await applyPixelEdit(to: layer, name: mask ? "Paint Bucket Mask" : "Paint Bucket") {
            try $0.paint(in: path.boundingBoxOfPath) { context in
                context.setAlpha(opacity)
                context.addPath(path)
                context.setFillColor(color)
                context.fillPath(using: .winding)
            }
        }
    }
}
