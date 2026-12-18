import SwiftUI

struct Explorer: View {
    @Bindable var model: Workspace
    let scan: Scan

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.mode == .browser ? model.title : model.scope.title)
                            .font(.system(size: 25, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75).truncationMode(.middle)
                            .layoutPriority(1)
                        Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                    if scan.totals.issues > 0 {
                        Button { model.showIssues = true } label: {
                            Label("\(scan.totals.issues) sin leer", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }.fixedSize().help("Ver elementos omitidos")
                    }
                    Text(bytes(displayTotals.bytes)).font(.system(size: 25, weight: .semibold, design: .rounded))
                        .foregroundStyle(.blue).lineLimit(1).fixedSize()
                }
                HStack(spacing: 12) {
                    Picker("Vista", selection: $model.mode) {
                        if !model.locations.isEmpty { Text("Ubicaciones").tag(ListingMode.locations) }
                        Text("Explorador").tag(ListingMode.browser)
                        Text("Archivos grandes").tag(ListingMode.big)
                        if model.scope == .location(.developer) { Text("Simuladores").tag(ListingMode.simulators) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer(minLength: 0)
                    if model.mode != .simulators {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField("Buscar por nombre", text: $model.search)
                                .textFieldStyle(.plain).frame(minWidth: 70, idealWidth: 155, maxWidth: 190)
                            if !model.search.isEmpty {
                                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary)
                            }
                        }.padding(.horizontal, 9).frame(height: 28).background(.primary.opacity(0.055), in: .capsule)
                        Menu {
                            Picker("Ordenar por", selection: $model.sort) {
                                ForEach(Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            Toggle("Mostrar ocultos", isOn: $model.showHidden)
                        } label: { Image(systemName: "line.3.horizontal.decrease") }
                            .fixedSize().help("Ordenar y filtrar")
                    }
                }
                Group {
                if model.mode == .browser, let section = model.scope.section, model.trail.isEmpty {
                    HStack {
                        Text(section.explanation).foregroundStyle(.secondary).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if section == .packages {
                            Button("Buscar node_modules…") { model.choose(project: true) }
                        }
                    }
                } else if model.mode == .browser {
                    breadcrumb
                } else if model.mode == .locations {
                    Text("Carpetas principales de tu cuenta y Aplicaciones. Abre el Explorador para recorrer todo el disco.")
                        .font(.callout).foregroundStyle(.secondary)
                } else if model.mode == .big {
                    Text("Los \(scan.largest.count) archivos con mayor uso de disco del análisis completo.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                }.frame(height: 34, alignment: .leading)
            }.padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 10)

            if model.mode == .simulators {
                Divider()
                SimulatorsView(model: model)
            } else {
                GeometryReader { area in
                if model.loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    FileTable(model: model, entries: model.visible, total: displayTotals.bytes,
                              revision: model.tableRevision, selection: model.selection)
                        .frame(width: area.size.width, height: area.size.height)
                        .overlay {
                            if model.visible.isEmpty {
                                ContentUnavailableView(model.search.isEmpty ? "Sin elementos visibles" : "Sin coincidencias",
                                                       systemImage: model.scope.section == nil ? "folder" : "checkmark.circle",
                                                       description: Text(emptyDetail))
                                    .allowsHitTesting(false)
                            }
                        }
                }
                }.clipped()
                Divider()
                Inspector(model: model, item: model.selected)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 118)
                    .background(.bar)
            }
        }
        .onChange(of: model.mode) { model.search = ""; model.updateRows() }
        .onChange(of: model.sort) { model.updateRows() }
        .onChange(of: model.search) { model.updateRows() }
        .onChange(of: model.showHidden) { model.updateRows() }
    }

    private var emptyDetail: String {
        if !model.search.isEmpty { return "Prueba con otro nombre." }
        if scan.totals.issues > 0 { return "Hay ubicaciones que no se pudieron leer. Revisa el informe de acceso." }
        if model.scope.section != nil { return "No se encontraron elementos que cumplan los criterios de esta categoría." }
        return "La carpeta está vacía o el filtro oculta sus elementos."
    }

    private var displayTotals: Totals { model.mode == .browser ? model.directoryTotals : scan.totals }
    private var summary: String {
        var text = "\(displayTotals.files.formatted()) archivos  ·  \(scan.date.formatted(date: .omitted, time: .shortened))"
        if displayTotals.offline > 0 { text += "  ·  \(displayTotals.offline) en la nube" }
        if let previous = model.lastSize, model.trail.isEmpty, scan.totals.bytes != previous {
            let diff = scan.totals.bytes - previous
            text += "  ·  " + (diff > 0 ? "+" : "−") + bytes(abs(diff)) + " desde el análisis anterior"
        }
        return text
    }

    private var breadcrumb: some View {
        HStack(spacing: 9) {
            if !model.trail.isEmpty {
                Button { model.back(to: model.trail.count - 1) } label: { Image(systemName: "arrow.up") }
                    .help("Subir un nivel")
            }
            Menu {
                Button(model.scope.title) { model.back(to: 0) }
                ForEach(Array(model.trail.enumerated()), id: \.element.id) { i, entry in
                    Button(entry.name) { model.back(to: i + 1) }
                }
            } label: { Image(systemName: "folder.fill").foregroundStyle(.blue) }
                .fixedSize().help("Ir a una carpeta de esta ruta")
            if let folder = model.current {
                Text(shortPath(folder.path)).textSelection(.enabled).truncationMode(.middle).lineLimit(1)
                    .foregroundStyle(.secondary).help(folder.path)
                Spacer(minLength: 4)
                Button { model.reveal(folder) } label: {
                    Label("Finder", systemImage: "arrow.up.forward.square")
                }.buttonStyle(.link).help("Mostrar la carpeta en el Finder")
            } else {
                Text("Xcode, herramientas y datos de desarrollo").foregroundStyle(.secondary)
            }
        }.font(.callout)
    }
}

struct Inspector: View {
    let model: Workspace
    let item: DiskEntry?

    var body: some View {
        if let entry = item {
            let access = model.access(entry)
            let note = model.explanation(entry) ?? (access == .locked
                ? "Este elemento está protegido. Puedes revisarlo en el Finder."
                : "Revisa la ruta antes de mover este elemento a la Papelera.")
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(entry.path).lineLimit(1).truncationMode(.middle).help(entry.path)
                        .font(.system(size: 12, weight: .medium))
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry.path, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless).help("Copiar ruta")
                }.frame(height: 18)
                Text(note).foregroundStyle(.secondary).font(.callout).lineLimit(2)
                    .frame(height: 33, alignment: .topLeading).help(note)
                HStack(spacing: 9) {
                    if entry.isFolder && entry.measured {
                        Button("Explorar") { model.open(entry) }
                    }
                    Button("Mostrar en el Finder") { model.reveal(entry) }
                    Spacer(minLength: 0)
                    if access == .personal || access == .trashOnly {
                        Button { model.intent = Intent(item: entry, action: .trash) } label: {
                            Label("Mover a la Papelera…", systemImage: "trash")
                        }.buttonStyle(.borderedProminent)
                    }
                    if access == .personal {
                        Menu {
                            Button("Eliminar permanentemente…", role: .destructive) {
                                model.intent = Intent(item: entry, action: .permanent)
                            }
                        } label: { Image(systemName: "ellipsis") }.fixedSize().help("Más acciones")
                    } else if access == .permanentOnly {
                        Button("Eliminar permanentemente…", role: .destructive) {
                            model.intent = Intent(item: entry, action: .permanent)
                        }
                    } else if access == .locked && entry.totals.issues > 0 {
                        Button("Revisar acceso") { model.showIssues = true }
                    } else if access == .locked && model.scope == .location(.developer) {
                        Button("Abrir Xcode") { model.openXcode() }
                    }
                }.frame(height: 30)
            }.padding(.horizontal, 20)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label("Selecciona un elemento para ver la ruta y las acciones disponibles.", systemImage: "cursorarrow.click")
                    .fontWeight(.medium)
                Text("Doble clic para explorar una carpeta o localizar un archivo en el Finder.")
                    .foregroundStyle(.secondary)
                Text("El espacio local es una estimación. APFS puede compartir bloques entre archivos.")
                    .foregroundStyle(.secondary)
            }.font(.callout).padding(.horizontal, 20)
        }
    }
}
