import SwiftUI

struct ConfirmSheet: View {
    let model: Workspace
    let request: Intent
    @State private var confirmation = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let permanent = request.action == .permanent
        let item = request.item
        let word = model.confirmationWord(request)
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: permanent ? "exclamationmark.triangle.fill" : "trash")
                .font(.largeTitle).foregroundStyle(permanent ? .red : .blue)
            Text(permanent ? "¿Eliminar permanentemente?" : "¿Mover a la Papelera?")
                .font(.title2.bold())
            VStack(alignment: .leading, spacing: 5) {
                Text(item.name).bold().lineLimit(2).truncationMode(.middle)
                Text(item.path).textSelection(.enabled).font(.callout).foregroundStyle(.secondary)
                Text(item.isFolder ? "\(bytes(item.totals.bytes)) · Se incluye todo el contenido de la carpeta"
                                   : bytes(item.totals.bytes)).font(.callout)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.05), in: .rect(cornerRadius: 10))
            if let explanation = model.explanation(item) { Text(explanation) }
            Text(permanent
                 ? "No se podrá deshacer. Si está sincronizado, también puede eliminarse de tus otros dispositivos."
                 : "El espacio se recuperará cuando vacíes la Papelera. Si está sincronizado, el cambio puede afectar a tus otros dispositivos.")
                .fixedSize(horizontal: false, vertical: true)
            if let word {
                TextField("Escribe \(word) para confirmar", text: $confirmation).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(permanent ? "Eliminar permanentemente" : "Mover a la Papelera", role: .destructive) {
                    model.remove(request, confirmation: confirmation)
                }.disabled(word.map { confirmation != $0 } ?? false)
            }.padding(.top, 5)
        }.padding(26).frame(width: 465)
    }
}

struct AccessSheet: View {
    let model: Workspace
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Image(systemName: "lock.shield").font(.title).foregroundStyle(.blue)
                Text("Permisos de acceso").font(.title2.bold())
                Spacer()
                Button("Verificar de nuevo") { model.checkAccess() }.disabled(model.checkingAccess)
            }
            Text("Apolo comprueba si esta copia puede leer cada carpeta protegida. No abre tus mensajes, correos ni archivos.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                if model.checkingAccess { ProgressView().controlSize(.small) }
                ForEach(model.checks) { check in
                    HStack {
                        Text(check.name)
                        Spacer()
                        switch check.result {
                        case .readable: Label("Accesible", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        case .denied: Label("Sin acceso", systemImage: "lock.fill").foregroundStyle(.orange)
                        case .missing: Text("Carpeta ausente").foregroundStyle(.secondary)
                        case .failure(let code): Text("Error de lectura (\(code))").foregroundStyle(.secondary)
                        }
                    }.help(check.path)
                }
            }.padding(14).background(.primary.opacity(0.045), in: .rect(cornerRadius: 12))
            Text("Copia en ejecución").font(.headline)
            Text(Bundle.main.bundlePath).textSelection(.enabled).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Mostrar esta copia en el Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            }.buttonStyle(.link)
            Text("Si sigue sin acceso, ve a Privacidad y seguridad › Acceso total al disco. Quita la entrada anterior de Apolo, añade esta copia con + y actívala. Sal con ⌘Q y vuelve a abrirla. Algunas rutas del sistema pueden seguir restringidas.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            HStack {
                Button("Abrir Ajustes del Sistema") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Spacer()
                if let scope = model.retryScope {
                    Button("Reintentar análisis") {
                        dismiss()
                        model.start(scope)
                    }
                }
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(25).frame(width: 540).onAppear { model.checkAccess() }
    }
}

struct IssuesSheet: View {
    let model: Workspace
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Análisis parcial").font(.title2.bold())
            Text("Algunas ubicaciones cambiaron o no permitieron la lectura. Sus tamaños pueden estar incompletos. Se muestran hasta 80 incidencias.")
                .foregroundStyle(.secondary)
            List(Array((model.scan?.issues ?? []).enumerated()), id: \.offset) { _, issue in
                VStack(alignment: .leading) {
                    Text(shortPath(issue.path)).lineLimit(1).truncationMode(.middle).help(issue.path).textSelection(.enabled)
                    Text(issue.message).font(.callout).foregroundStyle(.secondary)
                }.padding(.vertical, 3)
            }.frame(height: 240)
            HStack {
                Button("Revisar permisos") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.showAccess = true }
                }
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width: 530)
    }
}

struct SimulatorsView: View {
    let model: Workspace

    var body: some View {
        if model.checkingSimulators {
            ProgressView("Consultando dispositivos de Xcode…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let info = model.simulations {
            List {
                Section("Versiones instaladas") {
                    if info.runtimes.isEmpty { Text("No se encontraron versiones instaladas.") }
                    ForEach(info.runtimes) { runtime in
                        let devices = info.devices[runtime.id] ?? []
                        HStack(spacing: 11) {
                            Image(systemName: "square.stack.3d.up").foregroundStyle(.blue)
                            Text(runtime.name).fontWeight(.medium)
                            Spacer()
                            if !runtime.isAvailable {
                                Text("No disponible").foregroundStyle(.orange)
                            } else if devices.isEmpty {
                                Text("Sin dispositivos asociados").foregroundStyle(.secondary)
                            } else {
                                Text("\(devices.count) dispositivos").foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 5)
                    }
                }
                Section("Dispositivos no disponibles (\(info.unavailable.count))") {
                    if info.unavailable.isEmpty { Text("Xcode no indica dispositivos no disponibles.").foregroundStyle(.secondary) }
                    ForEach(info.unavailable) { device in
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(device.name + " · " + (info.versions[device.id] ?? ""))
                                Text(device.availabilityError ?? "Revisa la versión del sistema asociada.")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let entry = model.deviceRows[device.id] {
                                if entry.measured { Text(bytes(entry.totals.bytes)).foregroundStyle(.secondary) }
                                Button("Finder") { model.reveal(entry) }
                            }
                        }.padding(.vertical, 4)
                    }
                }
            }
            Divider()
            HStack {
                Text("Una versión ausente puede dejar dispositivos sin servicio. Gestiona las versiones en Xcode › Settings › Components.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Abrir Xcode") { model.openXcode() }
            }.padding(18)
        } else {
            ContentUnavailableView {
                Label("Xcode no respondió", systemImage: "hammer")
            } description: {
                Text("Comprueba que Xcode terminó su configuración inicial y que sus herramientas de línea de comandos están seleccionadas.")
            } actions: {
                Button("Reintentar") { model.loadSimulators() }
            }
        }
    }
}
