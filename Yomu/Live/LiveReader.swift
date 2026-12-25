import CoreImage
import CoreVideo
import Foundation
import simd
import Vision

/// A camera frame, upright. Treated as read-only once captured.
struct LiveFrame: @unchecked Sendable {
    let buffer: CVPixelBuffer
    var size: CGSize { CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)) }
}

/// Reads the page in the background and follows its motion frame by frame in between, because
/// recognition takes many frames and a hand never holds still that long.
actor LiveReader {
    /// Words found in one frame, and how that frame maps onto the current one (0...1 coordinates, y down).
    struct Overlay: Sendable {
        /// Changes whenever `words` does.
        let id: Int
        let words: [PageWord]
        /// Pixel size of the frame the words were read from.
        let size: CGSize
        var motion: simd_double3x3
    }

    private struct Anchor {
        let id: Int, words: [PageWord], size: CGSize, pose: simd_double3x3, readAt: ContinuousClock.Instant
    }

    private var tracker = TrackHomographicImageRegistrationRequest()
    /// Page motion since tracking began.
    private var pose = matrix_identity_double3x3
    private var anchor: Anchor?
    private var isReading = false
    private var lastRead = ContinuousClock.now - .seconds(60)
    /// Bumped when tracking is lost, so a reading from before that is thrown away.
    private var epoch = 0
    private var readings = 0
    /// Readings in a row that found nothing.
    private var misses = 0
    private var hasPrevious = false
    private let context = CIContext(options: [.cacheIntermediates: false])

    private let readPage: @Sendable (CGImage) async throws -> [PageWord]

    init(readPage: @escaping @Sendable (CGImage) async throws -> [PageWord] = { try await PageReader.read($0) }) {
        self.readPage = readPage
    }

    func reset() {
        misses = 0
        tracker = TrackHomographicImageRegistrationRequest()
        pose = matrix_identity_double3x3
        anchor = nil
        epoch += 1
        hasPrevious = false
    }

    func process(_ frame: LiveFrame) async -> Overlay? {
        let isMeasured = hasPrevious   // the first frame has nothing to compare with
        guard let step = await motion(to: frame) else {
            reset()
            return nil
        }
        pose = step * pose
        let isSteady = isMeasured && Self.shift(step) < 0.012
        let moved = anchor.map { Self.shift(pose * $0.pose.inverse) } ?? .infinity
        let now = ContinuousClock.now
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let isStale = anchor.map { now - $0.readAt > .seconds(hot ? 6 : 2.5) } ?? true
        // Frames taken on the move are blurred and not worth reading.
        if !isReading, isSteady, isStale || moved > 0.12, now - lastRead > .milliseconds(hot ? 1500 : 250) {
            read(frame)
        }
        return anchor.map { Overlay(id: $0.id, words: $0.words, size: $0.size, motion: pose * $0.pose.inverse) }
    }

    private func read(_ frame: LiveFrame) {
        isReading = true
        let (startPose, startEpoch) = (pose, epoch)
        // Copied, so the camera gets its buffer back straight away.
        let image = CIImage(cvPixelBuffer: frame.buffer)
        let copy = context.createCGImage(image, from: image.extent)
        Task(priority: .userInitiated) {
            var words: [PageWord] = []
            if let copy { words = (try? await readPage(copy)) ?? [] }
            finish(words, size: frame.size, pose: startPose, epoch: startEpoch)
        }
    }

    private func finish(_ words: [PageWord], size: CGSize, pose: simd_double3x3, epoch: Int) {
        isReading = false
        lastRead = .now
        guard epoch == self.epoch else { return }
        guard !words.isEmpty else {
            // One bad frame (glare, a finger, lost focus) says little while the page is still tracked.
            misses += 1
            if misses >= 3 { anchor = nil }
            return
        }
        misses = 0
        readings += 1
        anchor = Anchor(id: readings, words: words, size: size, pose: pose, readAt: .now)
    }

    // MARK: - Motion

    /// How the page moved since the previous frame; nil if it can't be followed.
    private func motion(to frame: LiveFrame) async -> simd_double3x3? {
        let input = shrunk(frame.buffer)
        guard let result = try? await tracker.perform(on: input) else { return nil }
        guard hasPrevious else {
            hasPrevious = true
            return matrix_identity_double3x3
        }
        let w = Double(CVPixelBufferGetWidth(input)), h = Double(CVPixelBufferGetHeight(input))
        let t = result.warpTransform
        let warp = simd_double3x3(SIMD3<Double>(t.columns.0), SIMD3<Double>(t.columns.1), SIMD3<Double>(t.columns.2))
        // Vision maps the new frame back to the old one, in pixels with y up.
        let toPixels = simd_double3x3(rows: [[w, 0, 0], [0, -h, h], [0, 0, 1]])
        guard result.confidence > 0.3, abs(warp.determinant) > 1e-6 else { return nil }
        var step = toPixels.inverse * warp.inverse * toPixels
        guard abs(step[2][2]) > 1e-6 else { return nil }
        step = step * (1 / step[2][2])
        let shift = Self.shift(step)
        return shift.isFinite && shift < 0.25 ? step : nil
    }

    /// Tracking needs no detail, and is much quicker on a small frame.
    private func shrunk(_ buffer: CVPixelBuffer) -> CVPixelBuffer {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), target = 720
        guard width > target + 200 else { return buffer }
        let scale = CGFloat(target) / CGFloat(width), smallHeight = Int(CGFloat(height) * scale)
        // The tracker holds on to the previous frame, so each one needs its own buffer.
        var output: CVPixelBuffer?
        CVPixelBufferCreate(nil, target, smallHeight, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &output)
        guard let output else { return buffer }
        context.render(CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: scale, y: scale)), to: output)
        return output
    }

    /// Largest movement of a frame corner, as a fraction of the frame.
    private static func shift(_ m: simd_double3x3) -> Double {
        [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)].map { x, y in
            let p = m * SIMD3(x, y, 1)
            return hypot(p.x / p.z - x, p.y / p.z - y)
        }.max()!
    }
}
