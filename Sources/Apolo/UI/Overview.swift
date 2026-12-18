import SwiftUI

struct Overview: View {
    let model: Workspace
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Almacenamiento").font(.system(size: 29, weight: .bold)).tracking(-0.6)
                    .padding(.bottom, 20)
                hero
                HStack {
                    Text("Análisis rápido").font(.system(size: 18, weight: .semibold))
                    Spacer()
                    if let last = model.lastScope {
                        Button("Ver último análisis") { model.home = false }
                            .buttonStyle(.link).help(last.title)
                    }
                }.padding(.top, 29).padding(.bottom, 13)
                VStack(spacing: 0) {
                    QuickRow(place: .documents, color: .blue, info: "Archivos y subcarpetas de Documentos", model: model)
                    separator
                    QuickRow(place: .downloads, color: .teal, info: "Instaladores, archivos comprimidos y otras descargas", model: model)
                    separator
                    QuickRow(place: .apps, color: .indigo, info: "Aplicaciones instaladas en esta Mac", model: model)
                    separator
                    QuickRow(place: .developer, color: .orange, info: "Compilaciones, cachés y versiones de simuladores", model: model)
                }.clipShape(.rect(cornerRadius: 17))
                    .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(0.12)) }
                Label("También puedes arrastrar aquí una carpeta para analizarla.", systemImage: "arrow.down.forward.and.arrow.up.backward")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 20)
            }
            .padding(.horizontal, 36).padding(.vertical, 24).frame(maxWidth: 990)
            .frame(maxWidth: .infinity)
        }
    }
    private var separator: some View { Divider().padding(.leading, 69) }

    private var hero: some View {
        let disk = model.capacity
        return HStack(spacing: 25) {
            VStack(alignment: .leading, spacing: 0) {
                Label(disk.name, systemImage: "internaldrive.fill")
                    .foregroundStyle(.secondary).font(.system(size: 14, weight: .medium)).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(disk.total > 0 ? bytes(disk.free) : "—").font(.system(size: 39, weight: .bold, design: .rounded)).tracking(-0.9)
                    Text("libres").font(.system(size: 20, weight: .medium)).foregroundStyle(.secondary)
                }.padding(.top, 11).lineLimit(1).minimumScaleFactor(0.75)
                Text(disk.total > 0 ? "\(bytes(disk.used)) usados de \(bytes(disk.total))" : "Capacidad sin determinar")
                    .foregroundStyle(.secondary).font(.system(size: 14)).padding(.top, 2)
                Button { model.start(.location(.mac)) } label: {
                    Label("Escanear Mac", systemImage: "viewfinder")
                        .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).padding(.top, 26)
            }
            Spacer(minLength: 0)
            UsageDial(ratio: disk.ratio)
                .frame(width: 178, height: 178)
                .padding(.trailing, 17)
        }
        .padding(.horizontal, 33).padding(.vertical, 24)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(.blue.opacity(scheme == .dark ? 0.12 : 0.045))
                RadialGradient(colors: [.cyan.opacity(0.16), .blue.opacity(0.09), .clear],
                               center: .init(x: 0.8, y: 0.4), startRadius: 30, endRadius: 420)
                Canvas { context, size in
                    for x in stride(from: size.width, to: size.width * 0.33, by: -12) {
                        let shade = (x / size.width - 0.33) * 0.33
                        for y in stride(from: 0.0, to: size.height, by: 12) {
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(.blue.opacity(shade)))
                        }
                    }
                }.accessibilityHidden(true)
            }.clipShape(.rect(cornerRadius: 22))
        }
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.blue.opacity(0.11)) }
    }
}

struct UsageDial: View {
    var ratio: Double
    var body: some View {
        ZStack {
            Circle().stroke(.blue.opacity(0.11), lineWidth: 16)
            Circle().trim(from: 0, to: max(0.001, min(1, ratio)))
                .stroke(AngularGradient(colors: [.indigo, .blue, .cyan, .teal, .indigo], center: .center),
                        style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().stroke(.blue.opacity(0.36), style: StrokeStyle(lineWidth: 5, dash: [1, 5]))
                .padding(18)
            VStack(spacing: 1) {
                Text("\(Int((ratio * 100).rounded()))%").font(.system(size: 32, weight: .bold, design: .rounded))
                Text("en uso").foregroundStyle(.secondary).font(.system(size: 13, weight: .medium))
            }
        }.padding(9).accessibilityElement(children: .combine)
    }
}

struct QuickRow: View {
    let place: Location
    let color: Color
    let info: String
    let model: Workspace
    @State private var over = false
    var body: some View {
        Button { model.start(.location(place)) } label: {
            HStack(spacing: 14) {
                Image(systemName: place.icon).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(color).frame(width: 36, height: 36)
                    .background(color.opacity(0.11), in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.rawValue).font(.system(size: 14, weight: .semibold))
                    Text(info).foregroundStyle(.secondary).font(.callout).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }.padding(.horizontal, 19).frame(height: 65).background(.primary.opacity(over ? 0.045 : 0)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}

struct ScanningView: View {
    let model: Workspace
    let progress: Checkpoint
    var body: some View {
        VStack(spacing: 20) {
            ProgressView().controlSize(.large)
            Text("Analizando \(model.pendingScope?.title ?? "")").font(.title.bold()).lineLimit(2)
            Text("\(bytes(progress.stats.bytes))  ·  \(progress.stats.files.formatted()) archivos")
                .font(.title3.monospacedDigit())
            Text(shortPath(progress.path)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 490).help(progress.path)
            if progress.stats.issues > 0 {
                Text("\(progress.stats.issues) elementos sin acceso").foregroundStyle(.secondary)
            }
            Button("Cancelar análisis") { model.cancel() }.controlSize(.large).keyboardShortcut(.cancelAction)
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
