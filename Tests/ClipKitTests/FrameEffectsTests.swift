import CoreImage
import Foundation
import Testing

@testable import ClipKit

@Suite struct FrameEffectsTests {
    /// Renders one pixel of an image as 0...1 RGB.
    static func pixel(_ image: CIImage, x: Int, y: Int) -> [Double] {
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext().render(
            image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return bytes.prefix(3).map { Double($0) / 255 }
    }

    @Test func hiddenLabelLeavesNoTraceOfItself() {
        // A mid-grey frame with a white block where a name label would be.
        let frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let label = CGRect(x: 20, y: 20, width: 80, height: 20)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: frame)
        let source = CIImage(color: .white).cropped(to: label).composited(over: grey)

        let effects = FrameEffects(
            size: frame.size, labels: [NameLabel(rect: label.insetBy(dx: -3, dy: -3), from: 0, to: 10)])
        let shown = Self.pixel(effects.apply(to: source, at: 5), x: 60, y: 30)
        let before = Self.pixel(source, x: 60, y: 30)
        #expect(before[0] > 0.95)
        // The middle of the label is now the grey around it, not a blend.
        #expect(abs(shown[0] - 0.5) < 0.02, "label centre is \(shown)")

        // Outside the label's time on screen the frame is untouched.
        let later = Self.pixel(effects.apply(to: source, at: 20), x: 60, y: 30)
        #expect(later[0] > 0.95)
    }

    @Test func verticalCropProducesAPortraitFrame() {
        let frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let source = CIImage(color: .gray).cropped(to: frame)
        let plan = CropPlan(keys: [.init(time: 0, rect: CGRect(x: 400, y: 0, width: 405, height: 720), cut: false)])
        let out = FrameEffects(size: frame.size, crop: plan).apply(to: source, at: 1)
        #expect(out.extent == CGRect(x: 0, y: 0, width: 1080, height: 1920))
    }
}
