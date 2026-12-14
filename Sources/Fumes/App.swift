import SwiftUI
import FumesCore

@main
struct FumesApp: App {
    @StateObject private var model: Monitor
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate

    init() {
        let args = CommandLine.arguments
        let demo = args.contains("--demo")
        let monitor = Monitor(demo: demo)
        if demo { monitor.showDemo() }
        Delegate.monitor = monitor
        _model = StateObject(wrappedValue: monitor)
        if demo && args.contains("--screenshots") {
            do {
                try render(monitor)
                print(L("Settings"), dailyAverage(1), dailyAverage(7), percent(26.3), CLIError.timeout.localizedDescription)
                exit(0)
            } catch { exit(1) }
        }
    }

    var body: some Scene {
        MenuBarExtra { Panel(model: model) } label: { Indicator(model: model) }
            .menuBarExtraStyle(.window)
    }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    static weak var monitor: Monitor?
    func applicationWillTerminate(_ notification: Notification) { Self.monitor?.stop() }
}

@MainActor
private func render(_ monitor: Monitor) throws {
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appending(path: "build/screenshots", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let empty = Monitor(demo: true)
    for scheme in [ColorScheme.light, .dark] {
        let name = scheme == .light ? "claro" : "escuro"
        NSApplication.shared.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        func write(_ view: some View, _ title: String, native: Bool = false) throws {
            let content = view.environment(\.colorScheme, scheme)
            let image: NSBitmapImageRep
            if native {
                // ImageRenderer não desenha os controles AppKit dos ajustes.
                let host = NSHostingView(rootView: content)
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                image = bitmap
            } else {
                let renderer = ImageRenderer(content: content)
                renderer.scale = 2
                guard let cg = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
                image = NSBitmapImageRep(cgImage: cg)
            }
            guard let data = image.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: directory.appending(path: "\(title)-\(name).png"))
        }
        try write(Panel(model: monitor), "painel")
        try write(Panel(model: empty), "desligadas")
        try write(Panel(model: empty, settings: true), "ajustes", native: true)
        try write(Indicator(model: monitor).font(.system(size: 13)).padding(.horizontal, 10)
            .frame(height: 24).background(Color(nsColor: .windowBackgroundColor)), "barra")
    }
}
