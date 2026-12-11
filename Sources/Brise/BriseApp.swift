import AppKit
import SwiftUI

@main
struct BriseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var monitor = Monitor.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environment(monitor)
                .onAppear { PanelFocus.panelOpened() }
                .onDisappear { PanelFocus.panelClosed() }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: monitor.fansForced ? "fan.fill" : monitor.lidClosedAwake ? "power.circle.fill" : "thermometer.medium")
                Text(monitor.menuBarTitle).monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var previewWindow: NSWindow?

    /// `Brise --preview` also shows the panel in a regular window (handy for screenshots).
    /// `--page fans` opens a detail page in the preview window.
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            CommandPanel.shared.registerHotKey()
            handleTerminationSignals()
            if Monitor.shared.touchBarWidget { TouchBarController.shared.install() }
            if CommandLine.arguments.contains("--touchbar") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { TouchBarController.shared.showBar() }
            }
        }
        let args = CommandLine.arguments
        guard args.contains("--preview") else { return }
        MainActor.assumeIsolated {
            let page = args.firstIndex(of: "--page").flatMap { $0 + 1 < args.count ? Page(rawValue: args[$0 + 1]) : nil }
            let host = NSHostingView(rootView: PanelView(page: page).environment(Monitor.shared))
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.title = "Brise"
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.center()
            window.makeKeyAndOrderFront(nil)
            previewWindow = window

            // `--snapshot <file.png>`: render the panel to a PNG after a few readings.
            if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
                let path = CommandLine.arguments[i + 1]
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                    host.setFrameSize(host.fittingSize)
                    window.setContentSize(host.fittingSize)
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    }
                }
            }
        }
    }

    private var signalSources: [DispatchSourceSignal] = []

    /// `kill` / logout: quit properly so fans, sleep and the Touch Bar are restored.
    @MainActor private func handleTerminationSignals() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            Monitor.shared.restoreDefaultsOnQuit()
            TouchBarController.shared.uninstall()
        }
        return .terminateNow
    }
}

/// The menu bar panel opens without activating Brise, so the app behind it stayed active
/// and kept receiving mouse movements (Blender highlighted rows under the Brise panel).
/// Brise takes the focus while its panel is open and gives it back when it closes.
@MainActor
enum PanelFocus {
    private static var previousApp: NSRunningApplication?

    static func panelOpened() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            // Make the panel the key window so it, not the app behind, gets the mouse and keyboard.
            NSApp.windows.first { $0.isVisible && $0.level.rawValue > NSWindow.Level.normal.rawValue && $0.canBecomeKey }?
                .makeKeyAndOrderFront(nil)
        }
    }

    static func panelClosed() {
        // Only hand the focus back if the user didn't switch to another app themselves.
        guard NSApp.isActive, let app = previousApp, !app.isTerminated else { return }
        app.activate()
        previousApp = nil
    }
}
