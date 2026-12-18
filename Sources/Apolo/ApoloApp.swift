import SwiftUI

@main
struct ApoloApp: App {
    @State private var model = Workspace()

    init() {
        // Let the build verify that macOS can execute this exact signed binary.
        if CommandLine.arguments.dropFirst().first == "--check-launch" {
            print("Apolo listo")
            exit(EXIT_SUCCESS)
        }
    }

    var body: some Scene {
        Window("Apolo", id: "main") {
            RootView(model: model)
                .environment(\.locale, Locale(identifier: "es_PE"))
                .frame(minWidth: 925, minHeight: 620)
                .onAppear { model.checkAccess() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    model.capacity = Capacity()
                    if model.showAccess || !model.checks.isEmpty { model.checkAccess() }
                }
        }
        .defaultSize(width: 1070, height: 735)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Analizar carpeta…") { model.choose() }.keyboardShortcut("o")
                    .disabled(model.removing)
                Button("Escanear Mac") { model.start(.location(.mac)) }.keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(model.removing)
                Button("Volver a analizar") { model.start(model.scope) }.keyboardShortcut("r")
                    .disabled(model.home || model.busy)
                Button("Mostrar en el Finder") {
                    if let item = model.selected { model.reveal(item) }
                }.keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(model.home || model.selected == nil || model.busy)
            }
        }
    }
}
