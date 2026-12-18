import SwiftUI
import AppKit

/// Fixed-height, reusable AppKit rows. A selection only updates the inspector.
/// Neither a resize nor a selection invalidates the row data or the scroll position.
struct FileTable: NSViewRepresentable {
    let model: Workspace
    let entries: [DiskEntry]
    let total: Int64
    let revision: UInt64
    let selection: String?

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        // A scroll view's document height can reach millions of points. It must
        // never be reported as the minimum/ideal height of the application.
        let size = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 620, height: 300))
        return CGSize(width: size.width.isFinite ? size.width : 620, height: size.height.isFinite ? size.height : 300)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let view = NSScrollView()
        view.hasVerticalScroller = true
        view.autohidesScrollers = false
        view.hasHorizontalScroller = false
        view.automaticallyAdjustsContentInsets = false
        let table = NSTableView()
        table.autoresizingMask = [.width]
        table.usesAlternatingRowBackgroundColors = true
        table.style = .inset
        table.rowHeight = 40
        table.usesAutomaticRowHeights = false
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.allowsColumnReordering = false
        for (key, title, width) in [("item","Nombre",275.0), ("size","Tamaño",94),
                                    ("share","Proporción",124), ("date","Modificación",110)] {
            let col = NSTableColumn(identifier: .init(key))
            col.title = title
            col.width = width
            col.minWidth = key == "item" ? 130 : width
            col.resizingMask = key == "item" ? [.autoresizingMask, .userResizingMask] : []
            table.addTableColumn(col)
        }
        let coordinator = context.coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.openClicked)
        table.delegate = coordinator
        table.dataSource = coordinator
        let menu = NSMenu()
        menu.delegate = coordinator
        table.menu = menu
        coordinator.table = table
        view.documentView = table
        return view
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.apply(entries, total: total, revision: revision, selection: selection)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSMenuDelegate {
        let model: Workspace
        weak var table: NSTableView?
        private var entries: [DiskEntry] = []
        private var total: Int64 = 0
        private var revision: UInt64?
        private var syncing = false
        private var contextual: DiskEntry?
        private let dateFormatter: DateFormatter = {
            let date = DateFormatter()
            date.locale = Locale(identifier: "es_PE")
            date.dateFormat = "d MMM yyyy"
            return date
        }()

        init(model: Workspace) { self.model = model }

        func apply(_ rows: [DiskEntry], total: Int64, revision: UInt64, selection: String?) {
            guard let table else { return }
            syncing = true
            defer { syncing = false }
            if revision != self.revision {
                let keepPosition = entries.count == rows.count && entries.first?.id == rows.first?.id
                    && entries.last?.id == rows.last?.id
                let offset = table.enclosingScrollView?.contentView.bounds.origin
                self.revision = revision
                entries = rows
                self.total = total
                table.reloadData()
                if let selection, let index = model.rowLookup[selection],
                   rows.indices.contains(index), rows[index].path == selection {
                    table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                }
                if keepPosition, let offset, let scroll = table.enclosingScrollView {
                    scroll.contentView.scroll(to: offset)
                    scroll.reflectScrolledClipView(scroll.contentView)
                } else if !entries.isEmpty {
                    table.scrollRowToVisible(0)
                }
            }
            if selection == nil && table.selectedRow >= 0 { table.deselectAll(nil) }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !syncing, let table else { return }
            let row = table.selectedRow
            let path = entries.indices.contains(row) ? entries[row].path : nil
            if model.selection != path { model.selection = path }
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let column = tableColumn, entries.indices.contains(row) else { return nil }
            let item = entries[row]
            let key = column.identifier
            let reused = tableView.makeView(withIdentifier: key, owner: self)
            if key.rawValue == "item" {
                let view = (reused as? NameCell) ?? NameCell(frame: .zero)
                view.identifier = key
                view.title.stringValue = model.label(item)
                let detail = model.mode != .browser || (model.scope.grouped && model.trail.isEmpty)
                view.detail.stringValue = detail ? shortPath(item.parent) : ""
                view.toolTip = item.path
                let icon: String
                if item.totals.issues > 0 { icon = "exclamationmark.triangle" }
                else if item.metadata.remote { icon = "icloud" }
                else if item.shared || item.metadata.kind == .link { icon = "link" }
                else if item.name.hasSuffix(".app") { icon = "app.fill" }
                else { icon = item.isFolder ? "folder.fill" : "doc.fill" }
                view.symbol.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
                view.symbol.contentTintColor = item.totals.issues > 0 ? .systemOrange : item.isFolder ? .systemBlue : .secondaryLabelColor
                view.arrow.isHidden = !item.isFolder || !item.measured
                view.arrow.target = self
                view.arrow.action = #selector(openArrow(_:))
                view.needsLayout = true
                return view
            }
            if key.rawValue == "share" {
                let cell = reused as? ShareCell ?? ShareCell(frame: .zero)
                cell.identifier = key
                cell.ratio = min(1, Double(item.totals.bytes) / Double(max(1, total)))
                return cell
            }
            let field = reused as? NSTextField ?? NSTextField(labelWithString: "")
            field.identifier = key
            field.lineBreakMode = .byTruncatingTail
            if key.rawValue == "size" {
                field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                if !item.measured || item.metadata.remote || item.metadata.kind == .link {
                    field.stringValue = "—"
                } else if item.totals.issues > 0 && item.totals.files == 0 {
                    field.stringValue = "Sin acceso"
                } else {
                    field.stringValue = bytes(item.totals.bytes) + (item.totals.issues > 0 ? "+" : "")
                }
            } else {
                field.textColor = .secondaryLabelColor
                field.font = .systemFont(ofSize: 12)
                field.stringValue = dateFormatter.string(from: item.metadata.modified)
            }
            return field
        }

        @objc func openClicked() {
            guard let row = table?.clickedRow, entries.indices.contains(row) else { return }
            model.open(entries[row])
        }

        @objc func openArrow(_ sender: NSButton) {
            guard let row = table?.row(for: sender), entries.indices.contains(row) else { return }
            model.open(entries[row])
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let row = table?.clickedRow, entries.indices.contains(row) else { return }
            let item = entries[row]
            contextual = item
            func add(_ title: String, _ tag: Int) {
                let button = menu.addItem(withTitle: title, action: #selector(execute(_:)), keyEquivalent: "")
                button.target = self
                button.tag = tag
            }
            if item.isFolder && item.measured {
                add("Explorar", 1)
                add("Analizar solo esta carpeta", 2)
            }
            add("Mostrar en el Finder", 3)
            add("Copiar ruta", 4)
            let access = model.access(item)
            if access != .locked { menu.addItem(.separator()) }
            if access == .personal || access == .trashOnly { add("Mover a la Papelera…", 5) }
            if access == .personal || access == .permanentOnly { add("Eliminar permanentemente…", 6) }
        }

        @objc func execute(_ sender: NSMenuItem) {
            guard let entry = contextual else { return }
            switch sender.tag {
            case 1: model.open(entry)
            case 2: model.start(.folder(entry.path))
            case 3: model.reveal(entry)
            case 4:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.path, forType: .string)
            case 5, 6: model.intent = Intent(item: entry, action: sender.tag == 5 ? .trash : .permanent)
            default: break
            }
        }
    }
}

private final class NameCell: NSTableCellView {
    let symbol = NSImageView()
    let title = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let arrow = NSButton(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Explorar")!,
                         target: nil, action: nil)
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        symbol.imageScaling = .scaleProportionallyUpOrDown
        title.lineBreakMode = .byTruncatingMiddle
        detail.lineBreakMode = .byTruncatingMiddle
        title.maximumNumberOfLines = 1
        detail.maximumNumberOfLines = 1
        detail.font = .systemFont(ofSize: 10)
        detail.textColor = .secondaryLabelColor
        arrow.isBordered = false
        arrow.imagePosition = .imageOnly
        arrow.toolTip = "Explorar carpeta"
        for child in [symbol, title, detail, arrow] { addSubview(child) }
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 53)
        symbol.frame = .init(x: 1, y: bounds.midY - 10, width: 21, height: 20)
        let shift: CGFloat = detail.stringValue.isEmpty ? 0 : (isFlipped ? -7 : 7)
        title.frame = .init(x: 29, y: bounds.midY - 9 + shift, width: width, height: 18)
        detail.frame = .init(x: 29, y: bounds.midY + (isFlipped ? 2 : -16), width: width, height: 14)
        arrow.frame = .init(x: bounds.width - 22, y: bounds.midY - 12, width: 21, height: 24)
    }
}

private final class ShareCell: NSTableCellView {
    var ratio = 0.0 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let bar = NSRect(x: 0, y: bounds.midY - 3, width: max(1, bounds.width - 56), height: 6)
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
        var filled = bar
        filled.size.width *= ratio
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: filled, xRadius: 3, yRadius: 3).fill()
        let text = ratio.formatted(.percent.precision(.fractionLength(0...1))) as NSString
        text.draw(at: NSPoint(x: bar.maxX + 7, y: bounds.midY - 7),
                  withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                                   .foregroundColor: NSColor.labelColor])
    }
}
