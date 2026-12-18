import AppKit
import SwiftUI

struct CalendarTodoTool: KeyMasterTool {
    let id = "calendar.todo"
    var title: String { L10n.string("Calendar Todo") }
    var subtitle: String { L10n.string("Plan tasks by day") }
    let systemImage = "calendar"
    let menuPlacement: ToolMenuPlacement = .primary

    var defaultInvocation: ToolInvocation {
        ToolInvocation(toolID: id, displayName: title)
    }

    @MainActor
    func run(_ invocation: ToolInvocation) async throws {
        CalendarTodoWindowController.shared.show()
    }
}

@MainActor
final class CalendarTodoWindowController: NSObject, NSWindowDelegate {
    static let shared = CalendarTodoWindowController()

    private let store = CalendarTodoStore.shared
    private let viewState = CalendarTodoViewState()
    private var window: NSWindow?
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?

    override init() {
        super.init()
        languageObserver = NotificationCenter.default.addObserver(
            forName: LanguageSettings.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.window?.title = L10n.string("Calendar Todo")
            }
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    func show() {
        let wasHidden = window == nil || window?.isVisible == false
        let window = window ?? makeWindow()
        if wasHidden {
            viewState.refreshTodayIfNeeded()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else {
            return
        }
        window?.delegate = nil
        window = nil
    }

    private func makeWindow() -> NSWindow {
        let content = CalendarTodoView(store: store, state: viewState)
        let controller = NSHostingController(rootView: AnyView(content.appLanguage()))
        controller.view.frame = NSRect(origin: .zero, size: Self.initialSize)
        controller.view.autoresizingMask = [.width, .height]

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.string("Calendar Todo")
        window.minSize = Self.minimumSize
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = controller
        window.center()
        window.collectionBehavior = [.managed, .canJoinAllSpaces]

        self.window = window
        return window
    }

    private static let initialSize = NSSize(width: 900, height: 660)
    private static let minimumSize = NSSize(width: 720, height: 520)
}
