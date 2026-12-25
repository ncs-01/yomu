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
        let id: Int, words: [PageWord], size: CGSize
        /// The frame it was read from, to check that it is still what the camera sees.
        let key: CVPixelBuffer, thumbnail: Thumbnail
        var pose: simd_double3x3
        let readAt: ContinuousClock.Instant
        /// Read in a hurry from a moving frame, so worth replacing soon.
        let isRough: Bool
    }

    private var tracker = TrackHomographicImageRegistrationRequest()
    /// Page motion since tracking began.
    private var pose = matrix_identity_double3x3
    private var anchor: Anchor?
    private var previous: Thumbnail?
    /// Frames in a row that didn't match the anchor.
    private var mismatches = 0
    private var hiddenSince: ContinuousClock.Instant?
    private var isReading = false
    private var lastRead = ContinuousClock.now - .seconds(60)
    /// Bumped on reset, so a reading from before that is thrown away.
    private var epoch = 0
    private var readings = 0
    /// Readings in a row that found nothing.
    private var misses = 0
    private let context = CIContext(options: [.cacheIntermediates: false])

    private let readPage: @Sendable (CGImage) async throws -> [PageWord]

    init(readPage: @escaping @Sendable (CGImage) async throws -> [PageWord] = { try await PageReader.read($0) }) {
        self.readPage = readPage
    }

    func reset() {
        tracker = TrackHomographicImageRegistrationRequest()
        pose = matrix_identity_double3x3
        (anchor, previous, hiddenSince) = (nil, nil, nil)
        (misses, mismatches) = (0, 0)
        epoch += 1
    }

    func process(_ frame: LiveFrame) async -> Overlay? {
        let now = ContinuousClock.now
        let input = shrunk(frame.buffer), thumbnail = Thumbnail(input, context: context)
        // The tracker claims full confidence even between unrelated pictures, so every match is
        // checked against the pictures themselves.
        let step = await motion(to: input)
        var isFollowed = false, isSteady = false
        if let step, let previous {
            let agreement = previous.agreement(with: thumbnail, moved: step), shift = Self.shift(step)
            // When it gives up it reports no movement at all, though the pictures differ.
            isFollowed = agreement > (shift < 1e-6 ? 0.9 : Thumbnail.matching)
            isSteady = isFollowed && shift < 0.02
        }
        pose = (step ?? matrix_identity_double3x3) * pose
        previous = thumbnail

        var motion = anchor.map { pose * $0.pose.inverse }
        if let anchor, let guess = motion {
            if anchor.thumbnail.matches(thumbnail, moved: guess) {
                mismatches = 0
            } else {
                let found = isSteady ? await Self.register(anchor.key, input) : nil
                // A reading finished meanwhile; its words wait for a frame that matches them.
                guard self.anchor?.id == anchor.id else { return nil }
                if let found, anchor.thumbnail.matches(thumbnail, moved: found) {
                    // Tracking slipped, but it is still the same page.
                    self.anchor?.pose = found.inverse * pose
                    (motion, mismatches) = (found, 0)
                } else {
                    mismatches += 1
                }
            }
        }
        let isLost = anchor == nil || mismatches >= 2
        if !isLost || thumbnail.isBlank { hiddenSince = nil } else if hiddenSince == nil { hiddenSince = now }

        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let age = anchor.map { now - $0.readAt } ?? .zero
        let isDue = isLost || motion.map(Self.shift) ?? 0 > 0.12
            || age > (anchor?.isRough == true ? .milliseconds(300) : .seconds(hot ? 6 : 2.5))
        // Moving frames are blurred, but a hand that never quite settles shouldn't wait for ever.
        let isImpatient = hiddenSince.map { now - $0 > (isFollowed ? .milliseconds(400) : .seconds(1)) } ?? false
        let pause: Duration = hot ? .milliseconds(1500) : misses >= 3 ? .milliseconds(250) : .zero
        if !isReading, isDue, isSteady || isImpatient, now - lastRead > pause, !thumbnail.isBlank {
            read(frame, input, thumbnail, isRough: !isSteady)
        }
        guard !isLost, let anchor, let motion else { return nil }
        return Overlay(id: anchor.id, words: anchor.words, size: anchor.size, motion: motion)
    }

    private func read(_ frame: LiveFrame, _ input: CVPixelBuffer, _ thumbnail: Thumbnail, isRough: Bool) {
        isReading = true
        let (startPose, startEpoch, size) = (pose, epoch, frame.size)
        let key = LiveFrame(buffer: input)
        // Copied, so the camera gets its buffer back straight away.
        let image = CIImage(cvPixelBuffer: frame.buffer)
        let copy = context.createCGImage(image, from: image.extent)
        Task(priority: .userInitiated) {
            var words: [PageWord] = []
            if let copy { words = (try? await readPage(copy)) ?? [] }
            finish(words, size: size, key: key, thumbnail: thumbnail, pose: startPose, epoch: startEpoch, isRough: isRough)
        }
    }

    private func finish(_ words: [PageWord], size: CGSize, key: LiveFrame, thumbnail: Thumbnail,
                        pose: simd_double3x3, epoch: Int, isRough: Bool) {
        isReading = false
        lastRead = .now
        guard epoch == self.epoch else { return }
        guard !words.isEmpty else {
            // One bad frame (glare, a finger, lost focus) says little while the page is still in view.
            misses += 1
            if misses >= 3 { anchor = nil }
            return
        }
        misses = 0
        readings += 1
        var words = words
        if let anchor, mismatches < 2 {
            let motion = pose * anchor.pose.inverse, old = anchor.size
            PageLayout.keepSizes(of: anchor.words, in: &words) { p in
                let q = motion * SIMD3(p.x / old.width, p.y / old.height, 1)
                return CGPoint(x: q.x / q.z * size.width, y: q.y / q.z * size.height)
            }
        }
        // Shown only once a frame matches it, in case the camera has moved on since.
        mismatches = 2
        anchor = Anchor(id: readings, words: words, size: size, key: key.buffer, thumbnail: thumbnail,
                        pose: pose, readAt: .now, isRough: isRough)
    }

    // MARK: - Motion

    /// How the page moved since the previous frame; nil for the first one or if that is impossible to tell.
    private func motion(to input: CVPixelBuffer) async -> simd_double3x3? {
        guard let result = try? await tracker.perform(on: input) else {
            tracker = TrackHomographicImageRegistrationRequest()
            return nil
        }
        return previous == nil ? nil : Self.step(result, input)
    }

    /// Lines two frames up directly; works only if they are fairly close.
    private static func register(_ a: CVPixelBuffer, _ b: CVPixelBuffer) async -> simd_double3x3? {
        let tracker = TrackHomographicImageRegistrationRequest()
        guard (try? await tracker.perform(on: a)) != nil, let result = try? await tracker.perform(on: b) else { return nil }
        return step(result, b)
    }

    private static func step(_ result: ImageHomographicAlignmentObservation, _ input: CVPixelBuffer) -> simd_double3x3? {
        let w = Double(CVPixelBufferGetWidth(input)), h = Double(CVPixelBufferGetHeight(input))
        let t = result.warpTransform
        let warp = simd_double3x3(SIMD3<Double>(t.columns.0), SIMD3<Double>(t.columns.1), SIMD3<Double>(t.columns.2))
        // Vision maps the new frame back to the old one, in pixels with y up.
        let toPixels = simd_double3x3(rows: [[w, 0, 0], [0, -h, h], [0, 0, 1]])
        guard abs(warp.determinant) > 1e-6 else { return nil }
        let step = toPixels.inverse * warp.inverse * toPixels
        guard abs(step[2][2]) > 1e-6 else { return nil }
        let scaled = step * (1 / step[2][2]), shift = shift(scaled)
        return shift.isFinite && shift < 0.5 ? scaled : nil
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

/// A small grey copy of a frame, for checking that two frames really show the same thing.
struct Thumbnail: Sendable {
    private static let width = 360
    /// Same page: 0.6 and up. Different pages: 0.4 and below.
    static let matching = 0.5
    private let pixels: [UInt8]
    private let height: Int
    /// Nothing but an empty desk or wall.
    let isBlank: Bool

    init(_ buffer: CVPixelBuffer, context: CIContext) {
        let scale = CGFloat(Self.width) / CGFloat(CVPixelBufferGetWidth(buffer))
        let height = Int(CGFloat(CVPixelBufferGetHeight(buffer)) * scale)
        var pixels = [UInt8](repeating: 0, count: Self.width * height)
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        pixels.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: Self.width,
                           bounds: CGRect(x: 0, y: 0, width: Self.width, height: height), format: .L8,
                           colorSpace: CGColorSpaceCreateDeviceGray())
        }
        (self.pixels, self.height) = (pixels, height)
        var n = 0.0, sum = 0.0, squares = 0.0
        for i in stride(from: 0, to: pixels.count, by: 23) {
            let v = Double(pixels[i])
            (n, sum, squares) = (n + 1, sum + v, squares + v * v)
        }
        isBlank = squares / n - (sum / n) * (sum / n) < 9
    }

    func matches(_ other: Thumbnail, moved m: simd_double3x3) -> Bool { agreement(with: other, moved: m) > Self.matching }

    /// Correlation where the two overlap, 1 for identical pictures whatever the brightness; 0 if they barely do.
    func agreement(with other: Thumbnail, moved m: simd_double3x3) -> Double {
        var n = 0.0, a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0, total = 0.0
        let w = Double(Self.width), h = Double(height)
        for y in stride(from: 3, to: height, by: 5) {
            for x in stride(from: 3, to: Self.width, by: 5) {
                total += 1
                let p = m * SIMD3((Double(x) + 0.5) / w, (Double(y) + 0.5) / h, 1)
                let u = p.x / p.z * w, v = p.y / p.z * Double(other.height)
                guard u >= 0, v >= 0, u < w, v < Double(other.height) else { continue }
                let s = Double(pixels[y * Self.width + x]), t = Double(other.pixels[Int(v) * Self.width + Int(u)])
                n += 1; a += s; b += t; aa += s * s; bb += t * t; ab += s * t
            }
        }
        guard n > total * 0.25 else { return 0 }
        let spread = ((n * aa - a * a) * (n * bb - b * b)).squareRoot()
        return spread > 0 ? (n * ab - a * b) / spread : 0
    }
}
