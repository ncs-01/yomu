import SwiftData
import SwiftUI
import UIKit

@main
struct YomuApp: App {
    /// `-inMemory YES` keeps UI tests away from real saved words.
    #if DEBUG
    private static let isTesting = UserDefaults.standard.bool(forKey: "inMemory")
    #else
    private static let isTesting = false
    #endif

    static let models: [any PersistentModel.Type] = [LookedUpWord.self, ReadingCorrection.self,
                                                    SavedWord.self, KnownWord.self, ShownWord.self]

    var body: some Scene {
        WindowGroup { RootView() }
            .modelContainer(for: Self.models, inMemory: Self.isTesting)
    }
}

struct RootView: View {
    @State private var camera = CameraModel()
    @State private var page: PageSession?
    @State private var showsVocabulary = false
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            CameraScreen(camera: camera, onCapture: open, isActive: page == nil && !showsVocabulary, onShowVocabulary: { showsVocabulary = true })
            if let page {
                PageScreen(session: page, onClose: close, onPeek: peek).id(page.id)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
            }
        }
        .sheet(isPresented: $showsVocabulary) { VocabularyScreen() }
        .onAppear { LookedUpWord.adoptOldWords(in: context) }
        .task { await ReadingCorrection.load(from: context) }
        .task {
            await camera.start()
            // After the preview is up, so it never competes with it.
            await Task.detached(priority: .utility) { await PageReader.warmUp() }.value
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.didEnterBackgroundNotification)) { PrivacyCover.show(on: $0.object) }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.willEnterForegroundNotification)) { _ in PrivacyCover.hide() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, page == nil { camera.resume() }
            if phase == .background { camera.pause() }
        }
        #if DEBUG
        .task { openSampleIfRequested() }
        #endif
    }

    private func open(_ image: CGImage) {
        // A short fade hides the tiny difference between the frozen preview and the finished photo.
        withAnimation(.easeOut(duration: 0.18)) { page = PageSession(image: image) }
        camera.pause()
    }

    /// Dropping the session releases the image; it was never written anywhere.
    private func close() {
        page = nil
        camera.resume()
    }

    /// Runs the camera while the page is being dragged away, so it is live underneath.
    private func peek(_ isPeeking: Bool) {
        if isPeeking { camera.resume() } else { camera.pause() }
    }

    #if DEBUG
    /// `-samplePage vertical|horizontal [-selectWord 猫] [-dense 1] [-angled 1]` opens a rendered page, for checking without a camera.
    private func openSampleIfRequested() {
        let defaults = UserDefaults.standard
        guard let kind = defaults.string(forKey: "samplePage"),
              let flat = SamplePage.render(vertical: kind == "vertical", lineSpacing: defaults.bool(forKey: "dense") ? 26 : 48),
              let image = defaults.bool(forKey: "angled") ? SamplePage.warped(flat, to: SamplePage.angled) : flat else { return }
        open(image)
        guard let target = defaults.string(forKey: "selectWord"), let session = page else { return }
        Task {
            while session.status == .reading { try? await Task.sleep(for: .milliseconds(100)) }
            session.selection = session.words.first { $0.lemma == target }
        }
    }
    #endif
}

/// Hides the screen in the background. iOS stores a picture of it for the app switcher as soon as the
/// notification returns, and pages must never be stored. A window's own subview also covers sheets.
@MainActor
private enum PrivacyCover {
    private static var covers: [UIView] = []

    static func show(on scene: Any?) {
        hide()
        covers = ((scene as? UIWindowScene)?.windows ?? []).map { window in
            let cover = UIView(frame: window.bounds)
            cover.backgroundColor = .black
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(cover)
            return cover
        }
    }

    static func hide() {
        covers.forEach { $0.removeFromSuperview() }
        covers = []
    }
}
