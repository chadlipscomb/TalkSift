import CoreImage
import Foundation

/// What is done to every frame of an export: name labels painted out, then
/// the 9:16 window cut from the picture. Runs inside the video composition.
struct FrameEffects: Sendable {
    /// Upright source frame, in pixels.
    var size: CGSize
    var labels: [NameLabel] = []
    var crop: CropPlan?

    /// 1080 x 1920 for a vertical clip; the source size otherwise.
    var outputSize: CGSize {
        crop == nil ? size : CGSize(width: 1080, height: 1920)
    }

    func apply(to source: CIImage, at time: Double) -> CIImage {
        var image = source
        let extent = source.extent
        let showing = labels.filter { $0.from <= time && time <= $0.to }

        if !showing.isEmpty {
            // Each label is painted over with the picture just above it: every
            // column takes the colour found a little way over the label and
            // carries it down. On a wall, a shirt or the gap between tiles
            // that reads as the background simply continuing.
            // Averaged up and down only, so a row of it is free of noise but
            // vertical edges (a tile's side, an outline) stay where they are.
            let reach = max(3, extent.height * 0.008)
            let soft = source.clampedToExtent()
                .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: reach, kCIInputAngleKey: Double.pi / 2])
                .cropped(to: extent)
            var patched = source
            var mask = CIImage(color: .black).cropped(to: extent)
            for label in showing {
                // Whole pixels: stretching a row only works from a clean edge.
                let r = label.rect.offsetBy(dx: extent.minX, dy: extent.minY).integral.intersection(extent)
                guard !r.isEmpty else { continue }
                // High enough that the softened picture has none of the label in it.
                let y = min((r.maxY + reach + 3).rounded(), extent.maxY - 1)
                // Stretching one row can leave it a touch see-through, which
                // would let the name show faintly. Force it solid.
                let line = soft.cropped(to: CGRect(x: r.minX, y: y, width: r.width, height: 1))
                    .clampedToExtent()
                    .applyingFilter(
                        "CIColorMatrix",
                        parameters: [
                            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                        ])
                patched = line.cropped(to: r).composited(over: patched)
                mask = CIImage(color: .white).cropped(to: r.insetBy(dx: 1.5, dy: 1.5)).composited(over: mask)
            }
            // Feathered edges, so the patch fades into the picture.
            mask = mask.applyingGaussianBlur(sigma: 1.5).cropped(to: extent)
            image = patched.applyingFilter(
                "CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: source, kCIInputMaskImageKey: mask])
        }

        if let crop {
            let window = crop.rect(at: time).offsetBy(dx: extent.minX, dy: extent.minY)
            guard window.width > 1, window.height > 1 else { return image }
            let output = outputSize
            image = image.cropped(to: window)
                .transformed(by: CGAffineTransform(translationX: -window.minX, y: -window.minY))
                .applyingFilter(
                    "CILanczosScaleTransform",
                    parameters: [kCIInputScaleKey: output.height / window.height, kCIInputAspectRatioKey: 1.0]
                )
                .cropped(to: CGRect(origin: .zero, size: output))
        }
        return image
    }
}
