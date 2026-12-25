import SwiftData
import SwiftUI
import simd

/// Runs live mode: takes frames, has them read, and shows each with its own furigana.
@MainActor @Observable
final class LiveSession {
    private(set) var wordCount = 0
    /// Holds the picture still while a photo is being taken.
    @ObservationIgnored var isFrozen = false
    @ObservationIgnored let view = LiveView()
    @ObservationIgnored private let reader = LiveReader()

    func run(_ frames: AsyncStream<LiveFrame>, context: ModelContext) async {
        await reader.reset()
        view.clear()
        wordCount = 0
        var shown = -1, known = KnownWords()
        for await frame in frames {
            let overlay = await reader.process(frame)
            guard !Task.isCancelled else { break }
            guard !isFrozen else { continue }
            if let overlay, overlay.id != shown {
                known = KnownWords(from: context)
            }
            shown = overlay?.id ?? -1
            view.show(frame, overlay, known: known)
            let count = overlay?.words.count ?? 0
            if count != wordCount { wordCount = count }
        }
        view.clear()
        wordCount = 0
    }
}

/// Draws the camera frame itself instead of relying on the preview layer, which runs slightly ahead:
/// picture and furigana change together, so they can't drift apart.
final class LiveView: UIView {
    private let picture = CALayer()
    /// Sized like the frame at screen scale; its transform follows the page.
    private let overlayLayer = CALayer()
    private var shownID = -1, shownSize = 0.0, shownOverlap = false
    /// The buffer on screen, and the one before it, which the display may still be reading.
    private var retained: [LiveFrame] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        picture.contentsGravity = .resizeAspectFill
        overlayLayer.anchorPoint = .zero
        layer.addSublayer(picture)
        layer.addSublayer(overlayLayer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        shownID = -1
    }

    func clear() {
        picture.contents = nil
        overlayLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        retained = []
        shownID = -1
    }

    func show(_ frame: LiveFrame, _ overlay: LiveReader.Overlay?, known: KnownWords) {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        picture.contents = CVPixelBufferGetIOSurface(frame.buffer)?.takeUnretainedValue()
        retained = retained.suffix(1) + [frame]

        overlayLayer.isHidden = overlay == nil
        guard let overlay else { return }
        let size = overlay.size
        let scale = max(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        let rubySize = UserDefaults.standard.object(forKey: "rubySize") as? Double ?? RubyGeometry.defaultSize
        let allowsOverlap = UserDefaults.standard.bool(forKey: "allowsOverlap")

        if overlay.id != shownID || rubySize != shownSize || allowsOverlap != shownOverlap {
            (shownID, shownSize, shownOverlap) = (overlay.id, rubySize, allowsOverlap)
            overlayLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
            var words = overlay.words
            let hidden = Set(words.filter(known.covers).map(\.id))
            PageLayout.releaseSpaces(&words, hiding: hidden)
            for word in words where !hidden.contains(word.id) {
                for ruby in word.ruby {
                    // No minimum: it would make the size depend on how close the camera was when reading.
                    let run = RubyLayer(ruby, size: rubySize, scale: scale, minimum: 0, allowsOverlap: allowsOverlap)
                    run.contentsScale = max(traitCollection.displayScale, 2)
                    run.setNeedsDisplay()
                    overlayLayer.addSublayer(run)
                }
            }
        }
        // From 0...1 frame coordinates to points on screen, where the frame is centred and cropped.
        let toScreen = simd_double3x3(rows: [[fitted.width, 0, (bounds.width - fitted.width) / 2],
                                             [0, fitted.height, (bounds.height - fitted.height) / 2], [0, 0, 1]])
        let fromPoints = simd_double3x3(diagonal: [1 / fitted.width, 1 / fitted.height, 1])
        overlayLayer.transform = CATransform3D(toScreen * overlay.motion * fromPoints)
    }
}

private extension CATransform3D {
    /// A plane-to-plane perspective mapping.
    init(_ m: simd_double3x3) {
        self = CATransform3DIdentity
        (m11, m21, m41) = (m[0][0], m[1][0], m[2][0])
        (m12, m22, m42) = (m[0][1], m[1][1], m[2][1])
        (m14, m24, m44) = (m[0][2], m[1][2], m[2][2])
    }
}

struct LivePicture: UIViewRepresentable {
    let session: LiveSession
    func makeUIView(context: Context) -> LiveView { session.view }
    func updateUIView(_ view: LiveView, context: Context) {}
}
