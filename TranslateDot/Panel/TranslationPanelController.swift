import AppKit
import Combine
import SwiftUI

@MainActor
final class TranslationPanelController: NSObject, NSWindowDelegate {
    private let panel: TranslationPanel
    private let positioner = PanelPositioner()
    private let settings: AppSettings
    private let viewModel: TranslationViewModel
    private var settingsObservation: AnyCancellable?
    private var isApplyingLayout = false
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?

    init(viewModel: TranslationViewModel, coordinator: TranslationCoordinator, settings: AppSettings) {
        self.settings = settings
        self.viewModel = viewModel
        let panelSize = settings.panelSize
        panel = TranslationPanel(
            contentRect: CGRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .utilityWindow
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = false
        panel.minSize = AppSettings.minimumPanelSize
        panel.maxSize = AppSettings.maximumPanelSize
        panel.delegate = self

        let root = AppleTranslationHost(coordinator: coordinator) {
            TranslationPanelView(viewModel: viewModel)
        }
        let hostingController = NSHostingController(rootView: root)
        hostingController.view.frame = CGRect(origin: .zero, size: panelSize)
        panel.contentViewController = hostingController

        viewModel.onPanelLayoutChanged = { [weak self] in self?.applyLayout() }
        settingsObservation = settings.$compactReadingMode.removeDuplicates().sink { [weak viewModel] value in
            guard viewModel?.compactReadingMode != value else { return }
            viewModel?.compactReadingMode = value
        }
        installOutsideClickMonitors()
        installKeyboardMonitors()
    }

    func show(anchor: CGRect?) {
        let desiredSize = desiredPanelSize
        if panel.frame.size != desiredSize {
            panel.setContentSize(desiredSize)
        }
        // Keep the user's placement while the panel is already on screen;
        // only compute a fresh anchor position when it reappears.
        guard !panel.isVisible else {
            panel.orderFrontRegardless()
            return
        }
        let frames = NSScreen.screens.map(\.visibleFrame)
        let placement = positioner.placement(
            panelSize: panel.frame.size,
            selectionBounds: anchor,
            visibleScreenFrames: frames,
            mouseLocation: NSEvent.mouseLocation
        )
        panel.setFrameOrigin(placement.origin)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    func focusTextInput() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isApplyingLayout, !viewModel.showsCompactResult else { return }
        settings.updatePanelSize(panel.frame.size)
    }

    private var desiredPanelSize: CGSize {
        if viewModel.showsCompactResult { return CGSize(width: 460, height: 300) }
        return CGSize(width: max(settings.panelSize.width, viewModel.minimumPanelSize.width),
                      height: max(settings.panelSize.height, viewModel.minimumPanelSize.height))
    }

    private func applyLayout() {
        if settings.compactReadingMode != viewModel.compactReadingMode {
            settings.compactReadingMode = viewModel.compactReadingMode
        }
        let desired = desiredPanelSize
        isApplyingLayout = true
        defer { isApplyingLayout = false }
        panel.minSize = viewModel.minimumPanelSize
        guard panel.frame.size != desired else { return }
        panel.setFrame(CGRect(x: panel.frame.minX, y: panel.frame.maxY - desired.height,
                              width: desired.width, height: desired.height), display: true)
    }

    private func installOutsideClickMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hideIfPointerIsOutside()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.hideIfPointerIsOutside()
            }
            return event
        }
    }

    private func hideIfPointerIsOutside() {
        guard panel.isVisible, !viewModel.isPinned else { return }
        if !panel.frame.contains(NSEvent.mouseLocation) {
            hide()
        }
    }

    private func installKeyboardMonitors() {
        // Esc dismisses the panel while the panel itself is key (e.g. during manual input).
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == Self.escapeKeyCode, let self else { return event }
            let consumesEvent = MainActor.assumeIsolated {
                guard self.panel.isVisible, self.panel.isKeyWindow else { return false }
                self.hide()
                return true
            }
            return consumesEvent ? nil : event
        }
        // Esc also dismisses when the panel floats above another app and
        // TranslateDot never became the active application.
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == Self.escapeKeyCode else { return }
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible, !self.panel.isKeyWindow else { return }
                self.hide()
            }
        }
    }

    private static let escapeKeyCode: UInt16 = 53 // kVK_Escape
}
