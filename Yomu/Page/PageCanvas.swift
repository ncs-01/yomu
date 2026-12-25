import SwiftUI

/// The frozen page: pinch to zoom, pan, tap a word, swipe down to leave.
struct PageCanvas: UIViewRepresentable {
    let image: CGImage
    let words: [PageWord]
    let showsAllRuby: Bool
    let rubySize: Double
    let allowsOverlap: Bool
    /// Checked-off words get no furigana; those due a test get a dot in its place.
    let knownIDs: Set<Int>
    let testIDs: Set<Int>
    let selection: PageWord?
    let onTap: (PageWord?) -> Void
    let onSwipe: (PageCanvasView.Swipe) -> Void

    func makeUIView(context: Context) -> PageCanvasView { PageCanvasView(image: image) }

    func updateUIView(_ view: PageCanvasView, context: Context) {
        view.onTap = onTap
        view.onSwipe = onSwipe
        view.update(words: words, showsAllRuby: showsAllRuby, rubySize: rubySize, allowsOverlap: allowsOverlap,
                    knownIDs: knownIDs, testIDs: testIDs, selection: selection)
    }
}

final class PageCanvasView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    enum Swipe {
        case began, moved(CGSize), cancelled, finished
    }
    var onTap: (PageWord?) -> Void = { _ in }
    var onSwipe: (Swipe) -> Void = { _ in }

    private let scrollView = UIScrollView()
    private let content = UIImageView()
    private let highlight = CAShapeLayer()
    private let imageSize: CGSize
    private var words: [PageWord] = []
    private var rubyLayers: [Int: [RubyLayer]] = [:]
    private var dots: [Int: CAShapeLayer] = [:]
    private var knownIDs: Set<Int> = []
    private var testIDs: Set<Int> = []
    private var showsAllRuby = true
    private var rubySize = RubyGeometry.defaultSize
    private var allowsOverlap = false
    private let swipe = UIPanGestureRecognizer()
    private var selection: PageWord?
    private var laidOutSize = CGSize.zero
    /// Page-view points per image pixel at zoom 1.
    private var scale: CGFloat = 1

    init(image: CGImage) {
        imageSize = CGSize(width: image.width, height: image.height)
        super.init(frame: .zero)
        backgroundColor = .black
        content.image = UIImage(cgImage: image)
        highlight.fillColor = UIColor.systemYellow.withAlphaComponent(0.38).cgColor
        content.layer.addSublayer(highlight)
        scrollView.delegate = self
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.addSubview(content)
        addSubview(scrollView)

        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        // No `require(toFail:)`: looking a word up must not wait for a possible second tap.
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
        scrollView.addGestureRecognizer(double)
        scrollView.addGestureRecognizer(single)

        swipe.addTarget(self, action: #selector(swiped))
        swipe.delegate = self
        swipe.maximumNumberOfTouches = 1
        addGestureRecognizer(swipe)
        scrollView.panGestureRecognizer.require(toFail: swipe)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize, bounds.width > 0 else { return }
        laidOutSize = bounds.size
        scrollView.frame = bounds
        scrollView.zoomScale = 1
        // Start aspect-filled, exactly like the camera preview, so freezing doesn't shift the page.
        let fill = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let fit = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        scale = fill
        content.frame = CGRect(x: 0, y: 0, width: imageSize.width * fill, height: imageSize.height * fill)
        scrollView.contentSize = content.frame.size
        scrollView.minimumZoomScale = fit / fill
        scrollView.maximumZoomScale = 6
        scrollView.contentOffset = CGPoint(x: (content.frame.width - bounds.width) / 2,
                                           y: (content.frame.height - bounds.height) / 2)
        rebuildRuby()
        updateHighlight()
    }

    func update(words: [PageWord], showsAllRuby: Bool, rubySize: Double, allowsOverlap: Bool,
                knownIDs: Set<Int>, testIDs: Set<Int>, selection: PageWord?) {
        self.knownIDs = knownIDs
        self.testIDs = testIDs
        let selectionChanged = selection != self.selection
        self.showsAllRuby = showsAllRuby
        self.selection = selection
        if words != self.words || rubySize != self.rubySize || allowsOverlap != self.allowsOverlap {
            self.words = words
            self.rubySize = rubySize
            self.allowsOverlap = allowsOverlap
            rebuildRuby()
        }
        updateVisibility()
        if selectionChanged {
            updateHighlight()
            revealSelection()
        }
    }

    private func rebuildRuby() {
        rubyLayers.values.joined().forEach { $0.removeFromSuperlayer() }
        rubyLayers = [:]
        dots.values.forEach { $0.removeFromSuperlayer() }
        dots = [:]
        for word in words where !word.ruby.isEmpty {
            rubyLayers[word.id] = word.ruby.map { ruby in
                let layer = RubyLayer(ruby, size: rubySize, scale: scale, allowsOverlap: allowsOverlap)
                content.layer.addSublayer(layer)
                return layer
            }
        }
        updateVisibility()
        sharpenRuby()
    }

    private func updateVisibility() {
        for (id, layers) in rubyLayers {
            // Tapping reveals a reading, except while that word is being tested.
            let isShown = !testIDs.contains(id) && (id == selection?.id || showsAllRuby && !knownIDs.contains(id))
            layers.forEach { $0.isHidden = !isShown }
        }
        updateDots()
    }

    private func updateDots() {
        for (id, dot) in dots where !testIDs.contains(id) {
            dot.removeFromSuperlayer()
            dots[id] = nil
        }
        for word in words where testIDs.contains(word.id) && dots[word.id] == nil {
            guard let ruby = word.ruby.first else { continue }
            let g = RubyGeometry(ruby, size: rubySize, scale: scale, allowsOverlap: allowsOverlap), r = max(ruby.em * scale * 0.09, 1.5)
            let dot = CAShapeLayer()
            dot.path = CGPath(ellipseIn: CGRect(x: g.center.x - r, y: g.center.y - r, width: r * 2, height: r * 2), transform: nil)
            dot.fillColor = UIColor(red: 0.36, green: 0.42, blue: 0.85, alpha: 1).cgColor
            content.layer.addSublayer(dot)
            dots[word.id] = dot
        }
    }

    /// Re-renders furigana at the current zoom so it stays crisp.
    private func sharpenRuby() {
        let target = max(traitCollection.displayScale, 2) * max(1, scrollView.zoomScale)
        for layer in rubyLayers.values.joined() where layer.contentsScale != target {
            layer.contentsScale = target
            layer.setNeedsDisplay()
        }
    }

    private func updateHighlight() {
        let path = UIBezierPath()
        for box in selection?.boxes ?? [] {
            let points = box.corners.map { CGPoint(x: $0.x * scale, y: $0.y * scale) }
            path.move(to: points[0])
            points.dropFirst().forEach(path.addLine)
            path.close()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlight.path = path.cgPath
        CATransaction.commit()
    }

    /// Leaves room for the word card and scrolls the tapped word out from under it.
    private func revealSelection() {
        centerContent()
        guard let box = selection?.boxes.first?.bounds else {
            // The card is gone: give back any extra scrolling it needed.
            let lowest = max(-scrollView.contentInset.top,
                             scrollView.contentSize.height + scrollView.contentInset.bottom - bounds.height)
            if scrollView.contentOffset.y > lowest {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: lowest), animated: true)
            }
            return
        }
        let factor = scale * scrollView.zoomScale
        let bottom = box.maxY * factor - scrollView.contentOffset.y
        let limit = bounds.height * 0.56
        if bottom > limit {
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x,
                                                y: scrollView.contentOffset.y + bottom - limit), animated: true)
        }
    }

    private func centerContent() {
        let x = max(0, (bounds.width - scrollView.contentSize.width) / 2)
        let y = max(0, (bounds.height - scrollView.contentSize.height) / 2)
        let cardRoom = selection == nil ? 0 : bounds.height * 0.44
        scrollView.contentInset = UIEdgeInsets(top: y, left: x, bottom: max(y, cardRoom), right: x)
    }

    // MARK: - Gestures

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale: CGFloat) { sharpenRuby() }

    /// Only a mostly-downward swipe leaves the page, and when zoomed in only from its top edge,
    /// so ordinary panning is never mistaken for it.
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === swipe else { return super.gestureRecognizerShouldBegin(gesture) }
        let v = swipe.velocity(in: self)
        let atTop = scrollView.contentOffset.y <= -scrollView.contentInset.top + 1
        return v.y > 0 && v.y > abs(v.x) * 1.5 && !scrollView.isZooming && (scrollView.zoomScale <= 1.01 || atTop)
    }

    @objc private func swiped() {
        // Window coordinates: the page itself moves with the finger.
        let t = swipe.translation(in: window), v = swipe.velocity(in: window)
        switch swipe.state {
        case .began: onSwipe(.began)
        case .changed: onSwipe(.moved(CGSize(width: t.x, height: t.y)))
        case .ended: onSwipe(t.y > 0 && (t.y > 140 || t.y > 30 && v.y > 700) ? .finished : .cancelled)
        case .cancelled, .failed: onSwipe(.cancelled)
        default: break
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let p = gesture.location(in: content)
        onTap(word(at: CGPoint(x: p.x / scale, y: p.y / scale)))
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.05 {
            scrollView.setZoomScale(1, animated: true)
        } else {
            let p = gesture.location(in: content)
            let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            scrollView.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
        }
    }

    /// The word under the finger, or the nearest one within a fingertip's reach.
    private func word(at point: CGPoint) -> PageWord? {
        let reach = 14 / (scale * scrollView.zoomScale)
        func distance(_ box: Quad) -> CGFloat {
            // Measure in the box's own rotated frame, so tilted pages hit-test correctly.
            let dx = point.x - box.topLeft.x, dy = point.y - box.topLeft.y
            let along = dx * cos(box.angle) + dy * sin(box.angle)
            let across = -dx * sin(box.angle) + dy * cos(box.angle)
            return hypot(max(-along, 0, along - box.length), max(-across, 0, across - box.thickness))
        }
        return words
            .map { (word: $0, distance: $0.boxes.map(distance).min() ?? .infinity) }
            .filter { $0.distance <= reach }
            .min { $0.distance < $1.distance }?.word
    }
}
