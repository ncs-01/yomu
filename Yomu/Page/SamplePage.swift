#if DEBUG || targetEnvironment(simulator)
import CoreImage
import CoreText
import UIKit

/// A rendered book page, standing in for the camera in the Simulator and tests.
enum SamplePage {
    static let text = """
    　吾輩は猫である。名前はまだ無い。どこで生れたか頓と見当がつかぬ。何でも薄暗いじめじめした所でニャーニャー泣いていた事だけは記憶している。
    　吾輩はここで始めて人間というものを見た。しかもあとで聞くとそれは書生という人間の中で一番悪い種族であったそうだ。この書生というのは時々我々を捕まえて食べるという話である。
    """

    static func render(vertical: Bool, width: Int = 1800, height: Int = 2400, lineSpacing: CGFloat = 48, text: String = text,
                       fontSize: CGFloat = 64) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(UIColor(red: 0.96, green: 0.94, blue: 0.89, alpha: 1).cgColor)
        context.fill(bounds)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        var attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont(name: "HiraMinProN-W3", size: fontSize)!, .paragraphStyle: style,
        ]
        if vertical { attributes[NSAttributedString.Key(kCTVerticalFormsAttributeName as String)] = true }
        let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let progression: CTFrameProgression = vertical ? .rightToLeft : .topToBottom
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: bounds.insetBy(dx: 360, dy: 400), transform: nil),
                                             [kCTFrameProgressionAttributeName: progression.rawValue] as CFDictionary)
        CTFrameDraw(frame, context)
        return context.makeImage()
    }

    /// Corners of the page seen from an unsteady hand, `t` seconds in.
    static func handheld(_ t: Double) -> [CGPoint] {
        let dx = 0.03 * sin(t * 2.1) + 0.006 * sin(t * 7), dy = 0.03 * cos(t * 1.7) - 0.03 + 0.006 * sin(t * 8.3)
        let turn = 0.03 * sin(t * 1.3), zoom = 0.92 + 0.04 * sin(t * 0.9), skew = 0.02 * sin(t * 1.1)
        return [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)].map { x, y in
            let u = (x - 0.5) * zoom, v = (y - 0.5) * zoom * 4 / 3
            return CGPoint(x: 0.5 + u * cos(turn) - v * sin(turn) + dx + skew * (x - 0.5) * (y - 0.5),
                           y: 0.5 + (u * sin(turn) + v * cos(turn)) * 3 / 4 + dy)
        }
    }

    static func frame(of image: CGImage, corners: [CGPoint], context: CIContext) -> LiveFrame? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        context.render(warp(image, to: corners), to: buffer, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                       colorSpace: CGColorSpaceCreateDeviceRGB())
        return LiveFrame(buffer: buffer)
    }

    /// A camera feed of the sample page.
    static func liveFrames(vertical: Bool = true) -> AsyncStream<LiveFrame> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task.detached {
                guard let page = render(vertical: vertical, width: 1512, height: 2016) else { return }
                let context = CIContext(), start = ContinuousClock.now
                while !Task.isCancelled {
                    let t = (ContinuousClock.now - start) / .seconds(1)
                    if let frame = frame(of: page, corners: handheld(t), context: context) { continuation.yield(frame) }
                    try? await Task.sleep(for: .milliseconds(30))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The page as if shot at an angle. Corners are fractions of the page, y down: tl, tr, br, bl.
    static let angled = [CGPoint(x: 0.12, y: 0.06), CGPoint(x: 0.9, y: 0.17), CGPoint(x: 0.97, y: 0.88), CGPoint(x: 0.03, y: 0.94)]

    static func warped(_ image: CGImage, to corners: [CGPoint]) -> CGImage? {
        CIContext().createCGImage(warp(image, to: corners), from: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    private static func warp(_ image: CGImage, to corners: [CGPoint]) -> CIImage {
        let w = CGFloat(image.width), h = CGFloat(image.height), frame = CGRect(x: 0, y: 0, width: w, height: h)
        var parameters: [String: Any] = [:]
        for (key, p) in zip(["inputTopLeft", "inputTopRight", "inputBottomRight", "inputBottomLeft"], corners) {
            parameters[key] = CIVector(x: p.x * w, y: (1 - p.y) * h)
        }
        let paper = CIImage(color: CIColor(red: 0.96, green: 0.94, blue: 0.89)).cropped(to: frame)
        let page = CIImage(cgImage: image).applyingFilter("CIPerspectiveTransform", parameters: parameters)
        return page.composited(over: paper)
    }
}
#endif
