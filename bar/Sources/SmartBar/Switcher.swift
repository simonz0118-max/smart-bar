import Cocoa

/// A small grid of bots, used by the +N button and by a group folder.
final class FolderPanel {
    static let shared = FolderPanel()
    private var panel: NSPanel?

    func show(title: String, ids: [String], from anchor: NSWindow) {
        panel?.orderOut(nil)
        let width: CGFloat = 280
        let rows = max(1, Int(ceil(Double(ids.count) / 4.0)))
        let height = CGFloat(44 + rows * 64)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = title
        p.level = .floating
        p.isFloatingPanel = true
        let grid = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        for (i, id) in ids.enumerated() {
            let button = NSButton(frame: NSRect(x: 16 + CGFloat(i % 4) * 64, y: height - 56 - CGFloat(i / 4) * 64, width: 56, height: 56))
            button.title = displayName(id)
            button.image = faceImage(id, side: 28)
            button.imagePosition = .imageAbove
            button.bezelStyle = .inline
            button.target = self
            button.action = #selector(open(_:))
            button.identifier = NSUserInterfaceItemIdentifier(id)
            grid.addSubview(button)
        }
        p.contentView = grid
        let origin = NSPoint(x: anchor.frame.minX - width - 8, y: anchor.frame.midY - height / 2)
        p.setFrameOrigin(origin)
        p.orderFrontRegardless()
        panel = p
    }

    @objc private func open(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        panel?.orderOut(nil)
        ChatOpener.open(id)
    }
}

/// Spotlight-style search over every bot. Cmd+Shift+Space by default.
final class QuickSwitcher: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = QuickSwitcher()
    private var monitor: Any?
    private var panel: NSPanel?
    private var field: NSSearchField?
    private var table: NSTableView?
    private var hits: [String] = []

    func start() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    private func handle(_ event: NSEvent) {
        guard AppModel.shared.switcherOn else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = AppModel.shared.switcherHotkey
        let match: Bool
        switch key {
        case "cmd-shift-k": match = event.keyCode == 40 && flags == [.command, .shift]
        case "cmd-option-space": match = event.keyCode == 49 && flags == [.command, .option]
        default: match = event.keyCode == 49 && flags == [.command, .shift]
        }
        if match { toggle() }
    }

    func toggle() {
        if panel?.isVisible == true { panel?.orderOut(nil); return }
        show()
    }

    private func show() {
        hits = BarConfig.shared.participants.map(\.id)
        let p = panel ?? make()
        panel = p
        field?.stringValue = ""
        table?.reloadData()
        p.center()
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        p.makeFirstResponder(field)
    }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        p.title = L("switcher")
        p.level = .floating
        let search = NSSearchField(frame: NSRect(x: 16, y: 276, width: 388, height: 28))
        search.placeholderString = L("switcher.search")
        search.delegate = self
        let scroll = NSScrollView(frame: NSRect(x: 16, y: 16, width: 388, height: 248))
        let table = NSTableView()
        table.headerView = nil
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("bot")))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(choose)
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        root.addSubview(search)
        root.addSubview(scroll)
        p.contentView = root
        field = search
        self.table = table
        return p
    }

    func controlTextDidChange(_ obj: Notification) {
        let q = (field?.stringValue ?? "").lowercased()
        hits = BarConfig.shared.participants.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.id.contains(q) }.map(\.id)
        table?.reloadData()
        if !hits.isEmpty { table?.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { hits.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = hits[row]
        let cell = NSTextField(labelWithString: displayName(id))
        return cell
    }

    @objc func choose() {
        let row = table?.selectedRow ?? 0
        guard hits.indices.contains(row) else { return }
        panel?.orderOut(nil)
        ChatOpener.open(hits[row])
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { choose(); return true }
        if commandSelector == #selector(NSResponder.moveDown(_:)) { table?.moveDown(nil); return true }
        if commandSelector == #selector(NSResponder.moveUp(_:)) { table?.moveUp(nil); return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { panel?.orderOut(nil); return true }
        return false
    }
}
