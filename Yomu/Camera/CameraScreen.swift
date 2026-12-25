import SwiftUI

struct CameraScreen: View {
    let camera: CameraModel
    let onCapture: (CGImage) -> Void
    /// False while a page or sheet covers the camera.
    let isActive: Bool
    let onShowVocabulary: () -> Void
    @AppStorage("liveMode") private var isLive = false
    @State private var live = LiveSession()
    @Environment(\.modelContext) private var context
    @State private var isCapturing = false
    @State private var captureFailed = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            Color.black
            if camera.access == .denied { permissionMessage } else {
                CameraPreview(camera: camera)
                if isLive { LivePicture(session: live).allowsHitTesting(false).accessibilityHidden(true) }
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .bottom) { controls }
        .overlay(alignment: .topLeading) {
            if let message {
                Text(message)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.55)), in: .capsule)
                    .padding(.leading, 16)
                    .padding(.top, 4)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button("Live", systemImage: isLive ? "text.viewfinder" : "viewfinder") { isLive.toggle() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isLive ? .black : .white)
                .buttonStyle(GlassButtonStyle(isDark: true, isOn: isLive))
                .padding(.trailing, 16)
                .disabled(!canCapture)
                .accessibilityLabel("Live furigana")
                .accessibilityValue(isLive ? "On, \(live.wordCount) words" : "Off")
        }
        .task(id: isLive && isActive && canCapture) {
            guard isLive, isActive, canCapture else { return }
            #if targetEnvironment(simulator)
            await live.run(SamplePage.liveFrames(), context: context)
            #else
            await live.run(camera.liveFrames(), context: context)
            #endif
        }
        // Live mode is read without touching the screen, so keep it from dimming and locking.
        .onChange(of: isLive && isActive && canCapture, initial: true) { _, isRunning in
            UIApplication.shared.isIdleTimerDisabled = isRunning
        }
        .onChange(of: isCapturing) { live.isFrozen = isCapturing }
        .task(id: captureFailed) {
            guard captureFailed, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            captureFailed = false
        }
    }

    private var canCapture: Bool {
        #if targetEnvironment(simulator)
        camera.access == .granted
        #else
        camera.access == .granted && camera.hasCamera
        #endif
    }

    private var message: String? {
        if captureFailed { return "Couldn’t take the picture. Try again." }
        if camera.access == .granted, !canCapture { return "No camera available" }
        return isLive && canCapture && live.wordCount == 0 ? "Hold steady over the text" : nil
    }

    private var controls: some View {
        HStack {
            roundButton(camera.isTorchOn ? "Turn light off" : "Turn light on",
                        icon: camera.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill", action: camera.toggleTorch)
                .opacity(camera.hasTorch ? 1 : 0)
                .disabled(!camera.hasTorch)
            Spacer()
            Button(action: capture) {
                Circle().fill(.white).padding(7)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 4))
                    .frame(width: 80, height: 80)
                    .background(Circle().fill(.black.opacity(0.45)).padding(-5))
            }
            .buttonStyle(ShutterStyle())
            .disabled(isCapturing || !canCapture)
            .accessibilityLabel("Capture page")
            .sensoryFeedback(.impact, trigger: isCapturing) { _, now in now }
            Spacer()
            roundButton("Vocabulary", icon: "character.book.closed.fill.ja", action: onShowVocabulary)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 24)
    }

    private func roundButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: icon, action: action)
            .labelStyle(.iconOnly)
            .font(.title3)
            .foregroundStyle(.white)
            .buttonStyle(GlassButtonStyle(width: 52, height: 52, isDark: true))
    }

    private var permissionMessage: some View {
        VStack(spacing: 16) {
            Text("Yomu needs the camera to read your book.").multilineTextAlignment(.center)
            Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .padding(40)
    }

    private func capture() {
        isCapturing = true
        captureFailed = false
        Task {
            defer { isCapturing = false }
            #if targetEnvironment(simulator)
            if let sample = SamplePage.render(vertical: true) { onCapture(sample) }
            #else
            if let image = await camera.capture() { onCapture(image) } else { captureFailed = true }
            #endif
        }
    }
}

private struct ShutterStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.9 : 1).animation(.snappy, value: configuration.isPressed)
    }
}

private struct CameraPreview: UIViewRepresentable {
    let camera: CameraModel

    func makeUIView(context: Context) -> PreviewView { PreviewView(camera: camera) }
    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        private let camera: CameraModel

        init(camera: CameraModel) {
            self.camera = camera
            super.init(frame: .zero)
            layer.addSublayer(camera.previewLayer)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            camera.previewLayer.frame = bounds
            CATransaction.commit()
        }
        @objc private func tapped(_ gesture: UITapGestureRecognizer) { camera.focus(at: gesture.location(in: self)) }
    }
}
