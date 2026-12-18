import SwiftUI

struct RootView: View {
    @Bindable var model: Workspace

    var body: some View {
        WorkspaceLayout(model: model)
            .navigationTitle("Apolo")
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button { model.trail.isEmpty ? model.overview() : model.back(to: model.trail.count - 1) } label: {
                        Image(systemName: "chevron.left")
                    }.help("Volver").keyboardShortcut("[").disabled(model.home || model.busy)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { model.start(model.scope) } label: { Image(systemName: "arrow.clockwise") }
                        .help("Volver a analizar").disabled(model.home || model.busy)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { model.choose() } label: { Label("Elegir carpeta…", systemImage: "folder.badge.plus") }
                        .labelStyle(.titleAndIcon).disabled(model.removing).help("Analizar una carpeta (⌘O)")
                }
            }
        .tint(.blue)
        .sheet(isPresented: $model.showAccess) { AccessSheet(model: model) }
        .sheet(isPresented: $model.showIssues) { IssuesSheet(model: model) }
        .sheet(item: $model.intent) { request in ConfirmSheet(model: model, request: request) }
        .alert("macOS requiere autorización", isPresented: Binding(
            get: { model.manualTrashItem != nil }, set: { if !$0 { model.manualTrashItem = nil } }
        ), presenting: model.manualTrashItem) { entry in
            Button("Mostrar en el Finder") { model.reveal(entry) }
            Button("Cancelar", role: .cancel) {}
        } message: { entry in
            Text("No se pudo mover \(entry.name). Cierra Xcode y Simulator. En el Finder, comprueba la ruta y pulsa ⌘⌫ para solicitar el traslado con tu cuenta de administrador.")
        }
        .alert("Apolo", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("Aceptar", role: .cancel) { model.alert = nil }
        } message: { Text(model.alert ?? "") }
    }
}

// The window, not the current result list, owns the size of both panes.
struct WorkspaceLayout: View {
    let model: Workspace
    static let sidebarWidth: CGFloat = 238

    var body: some View {
        GeometryReader { bounds in
            HStack(spacing: 0) {
                Sidebar(model: model)
                    .frame(width: Self.sidebarWidth, height: bounds.size.height)
                    .background(.regularMaterial)
                Divider().frame(width: 1)
                Detail(model: model)
                    .frame(width: max(0, bounds.size.width - Self.sidebarWidth - 1), height: bounds.size.height)
                    .clipped()
            }
        }
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }
}

private struct Detail: View {
    @Bindable var model: Workspace
    @State private var dragOver = false
    var body: some View {
            ZStack {
                Color(nsColor: .textBackgroundColor).ignoresSafeArea()
                if let progress = model.progress {
                    ScanningView(model: model, progress: progress)
                } else if model.home {
                    Overview(model: model)
                } else if let scan = model.scan {
                    Explorer(model: model, scan: scan)
                }
                if dragOver {
                    RoundedRectangle(cornerRadius: 20)
                        .fill(.blue.opacity(0.08))
                        .strokeBorder(.blue, style: StrokeStyle(lineWidth: 2, dash: [6]))
                        .padding(8).allowsHitTesting(false)
                }
                if model.removing {
                    Color.black.opacity(0.08).ignoresSafeArea()
                    ProgressView("Actualizando archivos…").padding(30).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard !model.busy, let url = urls.first, url.isFileURL else { return false }
                model.start(.folder(url.path))
                return true
            } isTargeted: { dragOver = $0 }
    }
}

struct Sidebar: View {
    let model: Workspace
    var active: Scope? { model.home ? nil : model.pendingScope ?? model.lastScope }

    var body: some View {
        GeometryReader { bounds in
            let rowHeight = min(32, max(23, floor((bounds.size.height - 164) / 16)))
            VStack(alignment: .leading, spacing: 0) {
                SideButton(title: "Vista general", icon: "square.grid.2x2", selected: model.home) { model.overview() }
                SideButton(title: "Escanear Mac", icon: "internaldrive", selected: active == .location(.mac)) {
                    model.start(.location(.mac))
                }
                heading("Favoritos")
                places([.documents, .downloads, .desktop])
                heading("Almacenamiento")
                places([.apps, .photos, .cloud, .messages, .trash])
                heading("Limpieza")
                ForEach(CleanupSection.allCases) { section in
                    SideButton(title: section.rawValue, icon: section.icon, selected: active?.section == section) {
                        model.start(.cleanup(section))
                    }
                }
                heading("Desarrollo")
                places([.developer])
                Spacer(minLength: 0)
                Divider().padding(.vertical, 6)
                SideButton(title: model.accessText, icon: "lock.shield", selected: false) { model.showAccess = true }
            }
            .environment(\.sidebarRowHeight, rowHeight)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(width: bounds.size.width, height: bounds.size.height, alignment: .topLeading)
        }.disabled(model.removing)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 10).padding(.bottom, 3).frame(height: 25, alignment: .bottom)
    }

    private func places(_ locations: [Location]) -> some View {
        ForEach(locations) { location in
            SideButton(title: location.rawValue, icon: location.icon, selected: active == .location(location)) {
                model.start(.location(location))
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var sidebarRowHeight: CGFloat = 30
}

struct SideButton: View {
    @Environment(\.sidebarRowHeight) private var rowHeight
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(.blue).font(.system(size: 15, weight: .medium))
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.9)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: rowHeight)
            .background(.primary.opacity(selected ? 0.095 : over ? 0.05 : 0), in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}
