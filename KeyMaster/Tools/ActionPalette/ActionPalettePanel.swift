import AppKit
import SwiftUI
import WebKit

@MainActor
final class ActionPaletteController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    static let shared = ActionPaletteController()

    private var window: FloatingPanel?
    private var state: ActionPaletteState?
    private var webView: WKWebView?
    private var backObserver: NSKeyValueObservation?
    private var forwardObserver: NSKeyValueObservation?
    private var sourceProcessID: pid_t?
    private var sourceScreen: NSScreen?
    private var captureTask: Task<Void, Never>?
    private let dismissMonitor = PanelDismissMonitor()

    func toggle() {
        window?.isVisible == true ? close() : show()
    }

    func close() {
        captureTask?.cancel()
        captureTask = nil
        dismissMonitor.stop()
        backObserver = nil
        forwardObserver = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView = nil
        sourceProcessID = nil
        sourceScreen = nil

        let window = window
        self.window = nil
        state = nil
        window?.delegate = nil
        window?.orderOut(nil)
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else {
            return
        }
        close()
    }

    private func show() {
        captureTask?.cancel()
        captureTask = Task { [weak self] in
            guard let capture = await ActionPaletteSelectionReader.capture(),
                  !Task.isCancelled
            else {
                return
            }
            self?.present(capture: capture)
        }
    }

    private func present(capture: ActionPaletteCapture) {
        captureTask = nil

        let state = ActionPaletteState(
            selectionText: capture.text,
            captureError: capture.errorMessage
        )
        let initialSize = ActionPaletteMetrics.chooserSize(hasError: capture.errorMessage != nil)
        let window = makeWindow(state: state, size: initialSize)
        let frame = ActionPaletteGeometry.chooserFrame(
            selectionFrame: capture.selectionFrame,
            visibleFrame: capture.screen.visibleFrame,
            size: initialSize
        )
        window.setFrame(frame, display: false)

        self.state = state
        self.window = window
        sourceProcessID = capture.processID
        sourceScreen = capture.screen

        dismissMonitor.start(
            window: window,
            onOutsideClick: { [weak self] in self?.close() },
            onOtherAppActivated: { [weak self] pid in
                guard let self else { return }
                if let sourceProcessID = self.sourceProcessID {
                    if pid != sourceProcessID {
                        self.close()
                    }
                } else {
                    self.close()
                }
            },
            onKeyDown: { [weak self] event in
                self?.handleKeyDown(event) ?? false
            }
        )

        window.orderFrontRegardless()
        window.makeKey()
    }

    private func ensureWebView() -> WKWebView {
        if let webView {
            return webView
        }
        let created = WKWebView(frame: .zero)
        created.navigationDelegate = self
        created.uiDelegate = self
        created.allowsMagnification = true
        backObserver = created.observe(\.canGoBack, options: [.new]) { [weak self] webView, _ in
            let canGoBack = webView.canGoBack
            Task { @MainActor [weak self, weak webView] in
                guard let self, let webView, self.webView === webView else { return }
                self.state?.setCanGoBack(canGoBack)
            }
        }
        forwardObserver = created.observe(\.canGoForward, options: [.new]) { [weak self] webView, _ in
            let canGoForward = webView.canGoForward
            Task { @MainActor [weak self, weak webView] in
                guard let self, let webView, self.webView === webView else { return }
                self.state?.setCanGoForward(canGoForward)
            }
        }
        webView = created
        state?.webView = created
        return created
    }

    private func makeWindow(state: ActionPaletteState, size: CGSize) -> FloatingPanel {
        let view = ActionPaletteView(
            state: state,
            search: { [weak self] in self?.search() },
            goBack: { [weak self] in self?.webView?.goBack() },
            goForward: { [weak self] in self?.webView?.goForward() },
            reload: { [weak self] in self?.reload() },
            openInBrowser: { [weak self] in self?.openInBrowser() },
            close: { [weak self] in self?.close() }
        )
        let controller = FloatingPanel.makeTransparentHostingController(rootView: view, size: size)
        let window = FloatingPanel(contentRect: NSRect(origin: .zero, size: size))
        window.delegate = self
        window.contentViewController = controller
        window.hasShadow = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.transient, .canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return window
    }

    private func search() {
        guard let state,
              let text = state.selectionText,
              let url = ActionPaletteSupport.googleSearchURL(for: text),
              let sourceScreen
        else {
            return
        }

        let webView = ensureWebView()
        state.showPreview()
        let frame = ActionPaletteGeometry.previewFrame(
            visibleFrame: sourceScreen.visibleFrame,
            preferredSize: ActionPaletteMetrics.previewSize
        )
        window?.setFrame(frame, display: true, animate: true)
        webView.load(URLRequest(url: url))
    }

    private func reload() {
        guard let webView else { return }
        state?.clearWebError()
        if webView.url == nil {
            search()
        } else {
            webView.reload()
        }
    }

    private func openInBrowser() {
        guard let url = webView?.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        else {
            return
        }
        NSWorkspace.shared.open(url)
        close()
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let disallowedModifiers = event.modifierFlags.intersection([.command, .option, .control])
        guard disallowedModifiers.isEmpty,
              let command = ActionPaletteKeyCommand(keyCode: event.keyCode)
        else {
            return false
        }

        switch command {
        case .close:
            close()
            return true
        case .execute:
            guard state?.phase == .chooser else { return false }
            if state?.captureError != nil {
                close()
            } else {
                search()
            }
            return true
        case .moveSelection:
            return false
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        state?.startLoading()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        state?.finishLoading(webView: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        state?.failLoading(webView: webView)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation?,
        withError error: Error
    ) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        state?.failLoading(webView: webView)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let scheme = navigationAction.request.url?.scheme?.lowercased(),
              ["http", "https", "about"].contains(scheme)
        else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil,
              let url = navigationAction.request.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        else {
            return nil
        }
        webView.load(URLRequest(url: url))
        return nil
    }
}

enum ActionPaletteMetrics {
    static let chooserSize = CGSize(width: 188, height: 48)
    static let errorSize = CGSize(width: 300, height: 48)
    static let previewSize = CGSize(width: 760, height: 560)

    static func chooserSize(hasError: Bool) -> CGSize {
        hasError ? errorSize : chooserSize
    }
}

@MainActor
private final class ActionPaletteState: ObservableObject {
    enum Phase: Equatable {
        case chooser
        case preview
    }

    let selectionText: String?
    let captureError: String?
    @Published var webView: WKWebView?
    @Published private(set) var phase: Phase = .chooser
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var webError: String?

    init(selectionText: String?, captureError: String?) {
        self.selectionText = selectionText
        self.captureError = captureError
    }

    func showPreview() {
        phase = .preview
        isLoading = true
        webError = nil
    }

    func startLoading() {
        isLoading = true
        webError = nil
    }

    func finishLoading(webView: WKWebView) {
        isLoading = false
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func failLoading(webView: WKWebView) {
        isLoading = false
        webError = L10n.string("Page unavailable")
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func setCanGoBack(_ value: Bool) {
        if canGoBack != value { canGoBack = value }
    }

    func setCanGoForward(_ value: Bool) {
        if canGoForward != value { canGoForward = value }
    }

    func clearWebError() {
        webError = nil
    }
}

private struct ActionPaletteView: View {
    @ObservedObject var state: ActionPaletteState
    let search: () -> Void
    let goBack: () -> Void
    let goForward: () -> Void
    let reload: () -> Void
    let openInBrowser: () -> Void
    let close: () -> Void

    var body: some View {
        Group {
            switch state.phase {
            case .chooser:
                chooser
            case .preview:
                preview
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
        .clipShape(paletteShape)
        .overlay {
            paletteShape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var chooser: some View {
        if let error = state.captureError {
            HStack(spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                iconButton("xmark", help: L10n.string("Close"), action: close)
            }
            .padding(.horizontal, 10)
        } else {
            HStack(spacing: 6) {
                Button(action: search) {
                    Label(L10n.string("Search"), systemImage: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityHint(L10n.string("Search Google for the selected text"))

                iconButton("xmark", help: L10n.string("Close"), action: close)
            }
            .padding(5)
        }
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                iconButton("chevron.left", help: L10n.string("Back"), isDisabled: !state.canGoBack, action: goBack)
                iconButton("chevron.right", help: L10n.string("Forward"), isDisabled: !state.canGoForward, action: goForward)
                iconButton("arrow.clockwise", help: L10n.string("Reload"), action: reload)

                if state.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.leading, 6)
                }

                Spacer()
                iconButton("arrow.up.forward.app", help: L10n.string("Open in Browser"), action: openInBrowser)
                iconButton("xmark", help: L10n.string("Close"), action: close)
            }
            .padding(.horizontal, 8)
            .frame(height: 42)
            .background(.bar)

            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(height: 1)

            ZStack {
                if let webView = state.webView {
                    ActionPaletteWebView(webView: webView)
                }

                if let error = state.webError {
                    VStack(spacing: 12) {
                        Text(error)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        Button(action: reload) {
                            Label(L10n.string("Reload"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func iconButton(
        _ systemName: String,
        help: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isDisabled ? Color.secondary.opacity(0.42) : Color.primary)
        .disabled(isDisabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private var paletteShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
    }
}

private struct ActionPaletteWebView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView {
        webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
