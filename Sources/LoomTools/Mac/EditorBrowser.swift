import AppKit
import LoomCore
import LoomUI

public struct LoomEditorBrowserItem: EditorBrowserEntry {
    public var title: String
    public var subtitle: String
    public var section: String
    public var pluginID: String?
    public var pluginContext: (() -> String?)?
    public var make: () -> LoomEditorConfiguration?

    public init(
        title: String,
        subtitle: String = "",
        section: String = "",
        pluginID: String? = nil,
        pluginContext: (() -> String?)? = nil,
        make: @escaping () -> LoomEditorConfiguration?
    ) {
        self.title = title
        self.subtitle = subtitle
        self.section = section
        self.pluginID = pluginID
        self.pluginContext = pluginContext
        self.make = make
    }
}

public final class LoomEditorBrowserView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate, AssistantContextProviding {
    public private(set) var editor: LoomEditorView?
    public var onSelect: ((LoomEditorBrowserItem) -> Void)?
    public let layoutStore: LoomEditorLayoutStore
    public private(set) var openTabs: [Int] = []
    public private(set) var isSidebarVisible: Bool
    public private(set) var hoveredSidebarRow: Int?
    public var filterQuery: String { sidebar.filterQuery }

    private var sidebar: EditorBrowserModel<LoomEditorBrowserItem>

    private let split = NSSplitView()
    private let sidebarEffect = NSVisualEffectView()
    private let sidebarTintView = NSView()
    private let sidebarHeader = SidebarHeaderDragView()
    private let sidebarTitle = NSTextField(labelWithString: "Workspace")
    private let sidebarCount = NSTextField(labelWithString: "")
    private let sidebarToggleButton = NSButton()
    private let sidebarHeaderSep = HairlineSeparatorView()
    private let searchContainer = NSView()
    let searchField = LoomSearchField(frame: .zero, style: EditorDesign.searchStyle(dark: false))
    private let list = SidebarTableView()
    private let listScroll = NSScrollView()
    private let emptySearchView = NSView()
    private let workspaceContainer = NSView()
    private let tabsBarHost = LoomChromeHostView(source: EditorChromeDocuments.tabsBar)
    private let tabsSeparator = HairlineSeparatorView()
    private var tabsHeightConstraint: NSLayoutConstraint?
    private let host = NSView()
    private let emptyWorkspaceView = EmptyHintView(icon: "square.dashed", title: "No document open", subtitle: "Pick an item from the sidebar or press ⌘P to quick open.")
    private let loading = NSTextField(labelWithString: "")
    private let quickOpenPalette = EditorPalettePanel()
    private let warmCapacity: Int
    private let cacheIdentity: (() -> AnyHashable?)?
    private var identity: AnyHashable?
    private var warm: [Int: LoomEditorView] = [:]
    private var documents: [Int: EditorCompilation] = [:]
    private var editorLRU: [Int] = []
    private var documentLRU: [Int] = []
    private var drafts: [Int: String] = [:]
    private var originalSources: [Int: String] = [:]
    private var compilationInputsRevision = 0
#if DEBUG
    private var checkoutSubscriptions: [LoomLiveRevisions.Subscription] = []
#endif
    private var requested: Int?
    private var active: Int?
    private var selectingRow = false
    private var didPlaceSplit = false
    private var placingSplit = false
    private var sidebarBeforeFocus: Bool?

    public init(items: [LoomEditorBrowserItem], selected: Int = 0, frame: NSRect = NSRect(x: 0, y: 0, width: 1440, height: 820), warmCapacity: Int = 4, cacheIdentity: (() -> AnyHashable?)? = nil, layoutStore: LoomEditorLayoutStore = .shared) {
        sidebar = EditorBrowserModel(items: items)
        self.warmCapacity = max(0, warmCapacity)
        self.cacheIdentity = cacheIdentity
        self.identity = cacheIdentity?()
        self.layoutStore = layoutStore
        self.isSidebarVisible = !layoutStore.sidebarCollapsed
        super.init(frame: frame)
        build()
        applySidebarAppearance()
        layoutSubtreeIfNeeded()
        placeSidebarDivider()
        if !items.isEmpty { select(min(max(0, selected), items.count - 1)) }
        else { syncEmptyWorkspace() }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        releaseAllEditors()
    }

    private var isDark: Bool {
        effectiveAppearance.loomIsDark
    }

    @available(macOS 10.14, *)
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySidebarAppearance()
    }

    private func applySidebarAppearance() {
        let dark = isDark
        sidebarTintView.layer?.backgroundColor = EditorDesign.sidebarTint(dark: dark).cgColor
        sidebarTitle.textColor = EditorDesign.text(dark: dark)
        sidebarCount.textColor = EditorDesign.muted(dark: dark)
        if #available(macOS 10.14, *) { sidebarToggleButton.contentTintColor = EditorDesign.secondary(dark: dark) }
        searchField.style = EditorDesign.searchStyle(dark: dark)
        loading.backgroundColor = EditorDesign.chromeBackground(dark: dark)
        loading.textColor = EditorDesign.text(dark: dark)
        refreshVisibleRowsAppearance()
    }

    private func refreshVisibleRowsAppearance() {
        let dark = isDark
        for rowIndex in 0..<sidebar.rows.count {
            if let rowView = list.rowView(atRow: rowIndex, makeIfNecessary: false) as? SidebarRowView {
                rowView.isDark = dark
                rowView.needsDisplay = true
            }
            if let cell = list.view(atColumn: 0, row: rowIndex, makeIfNecessary: false) as? SidebarItemCellView {
                cell.applyAppearance(dark: dark)
            } else if let header = list.view(atColumn: 0, row: rowIndex, makeIfNecessary: false) as? SidebarSectionHeaderCell {
                header.applyAppearance(dark: dark)
            }
        }
    }

    public func releaseAllEditors() {
        quickOpenPalette.hide()
        for view in warm.values {
            view.releasePreviewRuntime()
            view.removeFromSuperview()
        }
        warm.removeAll()
        documents.removeAll()
        editorLRU.removeAll()
        documentLRU.removeAll()
        openTabs.removeAll()
        editor = nil
        requested = nil
        active = nil
        updateSidebarFocus(false)
    }

    private func build() {
        sidebarEffect.material = .sidebar
        sidebarEffect.blendingMode = .withinWindow
        sidebarEffect.state = .active

        sidebarTintView.wantsLayer = true
        sidebarTintView.translatesAutoresizingMaskIntoConstraints = false
        sidebarEffect.addSubview(sidebarTintView)

        sidebarTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        sidebarTitle.lineBreakMode = .byTruncatingTail
        sidebarTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sidebarCount.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        sidebarCount.setContentCompressionResistancePriority(.required, for: .horizontal)
        sidebarCount.stringValue = "\(sidebar.items.count)"

        sidebarToggleButton.bezelStyle = .regularSquare
        sidebarToggleButton.isBordered = false
        sidebarToggleButton.image = EditorDesign.symbolImage("sidebar.left", pointSize: 13.5, weight: .medium)
        sidebarToggleButton.target = self
        sidebarToggleButton.action = #selector(toggleSidebarAction)
        sidebarToggleButton.toolTip = "Toggle Sidebar (⌘B)"
        sidebarToggleButton.setAccessibilityLabel("Toggle Sidebar")
        sidebarToggleButton.setAccessibilityIdentifier("sidebar.toggle")
        sidebarToggleButton.wantsLayer = true
        sidebarToggleButton.layer?.cornerRadius = 7

        for v in [sidebarTitle, sidebarCount, sidebarToggleButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            sidebarHeader.addSubview(v)
        }
        NSLayoutConstraint.activate([
            sidebarTitle.leadingAnchor.constraint(equalTo: sidebarHeader.leadingAnchor, constant: LoomEditorWindowStyle.trafficLightInset + 12),
            sidebarTitle.centerYAnchor.constraint(equalTo: sidebarHeader.centerYAnchor),
            sidebarCount.leadingAnchor.constraint(greaterThanOrEqualTo: sidebarTitle.trailingAnchor, constant: 6),
            sidebarCount.centerYAnchor.constraint(equalTo: sidebarHeader.centerYAnchor),
            sidebarToggleButton.leadingAnchor.constraint(equalTo: sidebarCount.trailingAnchor, constant: 6),
            sidebarToggleButton.trailingAnchor.constraint(equalTo: sidebarHeader.trailingAnchor, constant: -10),
            sidebarToggleButton.centerYAnchor.constraint(equalTo: sidebarHeader.centerYAnchor),
            sidebarToggleButton.widthAnchor.constraint(equalToConstant: 26),
            sidebarToggleButton.heightAnchor.constraint(equalToConstant: 26),
        ])

        let searchHost = searchField.slot.view
        searchHost.setAccessibilityIdentifier("browser.filter")
        searchHost.setAccessibilityLabel("Filter pages and projects")
        searchField.onText = { [weak self] text in
            self?.applySearchFilter(text)
        }
        searchField.onState = { [weak self] state, text, _ in
            if state == .none {
                self?.applySearchFilter("")
            } else if let text {
                self?.applySearchFilter(text)
            }
        }
        searchHost.translatesAutoresizingMaskIntoConstraints = false
        searchContainer.addSubview(searchHost)
        NSLayoutConstraint.activate([
            searchHost.topAnchor.constraint(equalTo: searchContainer.topAnchor, constant: 8),
            searchHost.leadingAnchor.constraint(equalTo: searchContainer.leadingAnchor, constant: 10),
            searchHost.trailingAnchor.constraint(equalTo: searchContainer.trailingAnchor, constant: -10),
            searchHost.heightAnchor.constraint(equalToConstant: 30),
            searchHost.bottomAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: -8),
        ])

        let column = NSTableColumn(identifier: .init("item"))
        column.resizingMask = .autoresizingMask
        list.addTableColumn(column)
        list.headerView = nil
        list.rowHeight = 32
        list.floatsGroupRows = false
        list.intercellSpacing = NSSize(width: 0, height: 1)
        list.backgroundColor = .clear
        list.selectionHighlightStyle = .none
        if #available(macOS 11.0, *) { list.style = .plain }
        list.dataSource = self
        list.delegate = self
        list.target = self
        list.action = #selector(sidebarClicked)
        list.onHoverRow = { [weak self] row in self?.setHoveredSidebarRow(row) }
        list.setAccessibilityLabel("Developer workspace sidebar")
        list.setAccessibilityIdentifier("browser.sidebar")

        listScroll.documentView = list
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.drawsBackground = false
        listScroll.borderType = .noBorder

        buildEmptySearchView()
        emptySearchView.isHidden = true

        for v in [sidebarHeader, sidebarHeaderSep, searchContainer, listScroll, emptySearchView] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            sidebarEffect.addSubview(v)
        }
        NSLayoutConstraint.activate([
            sidebarTintView.topAnchor.constraint(equalTo: sidebarEffect.topAnchor),
            sidebarTintView.leadingAnchor.constraint(equalTo: sidebarEffect.leadingAnchor),
            sidebarTintView.trailingAnchor.constraint(equalTo: sidebarEffect.trailingAnchor),
            sidebarTintView.bottomAnchor.constraint(equalTo: sidebarEffect.bottomAnchor),
            sidebarHeader.topAnchor.constraint(equalTo: sidebarEffect.topAnchor),
            sidebarHeader.leadingAnchor.constraint(equalTo: sidebarEffect.leadingAnchor),
            sidebarHeader.trailingAnchor.constraint(equalTo: sidebarEffect.trailingAnchor),
            sidebarHeader.heightAnchor.constraint(equalToConstant: LoomEditorWindowStyle.headerHeight),
            sidebarHeaderSep.topAnchor.constraint(equalTo: sidebarHeader.bottomAnchor),
            sidebarHeaderSep.leadingAnchor.constraint(equalTo: sidebarEffect.leadingAnchor),
            sidebarHeaderSep.trailingAnchor.constraint(equalTo: sidebarEffect.trailingAnchor),
            sidebarHeaderSep.heightAnchor.constraint(equalToConstant: 1),
            searchContainer.topAnchor.constraint(equalTo: sidebarHeaderSep.bottomAnchor),
            searchContainer.leadingAnchor.constraint(equalTo: sidebarEffect.leadingAnchor),
            searchContainer.trailingAnchor.constraint(equalTo: sidebarEffect.trailingAnchor),
            listScroll.topAnchor.constraint(equalTo: searchContainer.bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: sidebarEffect.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: sidebarEffect.trailingAnchor),
            listScroll.bottomAnchor.constraint(equalTo: sidebarEffect.bottomAnchor),
            emptySearchView.topAnchor.constraint(equalTo: searchContainer.bottomAnchor),
            emptySearchView.leadingAnchor.constraint(equalTo: sidebarEffect.leadingAnchor),
            emptySearchView.trailingAnchor.constraint(equalTo: sidebarEffect.trailingAnchor),
            emptySearchView.bottomAnchor.constraint(equalTo: sidebarEffect.bottomAnchor),
        ])

        tabsBarHost.onEmit = { [weak self] name, args in
            guard let self, let first = args.first else { return }
            let idx: Int?
            if case let .int(v) = first { idx = v } else if case let .double(v) = first { idx = Int(v) } else { idx = nil }
            guard let idx else { return }
            if name == "select" { self.select(idx) }
            else if name == "close" { self.closeTab(at: idx) }
        }

        for v in [host, tabsBarHost, tabsSeparator] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            workspaceContainer.addSubview(v)
        }
        let tabsH = tabsBarHost.heightAnchor.constraint(equalToConstant: 0)
        tabsHeightConstraint = tabsH
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: workspaceContainer.topAnchor),
            host.leadingAnchor.constraint(equalTo: workspaceContainer.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: workspaceContainer.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: tabsSeparator.topAnchor),
            tabsSeparator.leadingAnchor.constraint(equalTo: workspaceContainer.leadingAnchor),
            tabsSeparator.trailingAnchor.constraint(equalTo: workspaceContainer.trailingAnchor),
            tabsSeparator.heightAnchor.constraint(equalToConstant: 1),
            tabsSeparator.bottomAnchor.constraint(equalTo: tabsBarHost.topAnchor),
            tabsBarHost.leadingAnchor.constraint(equalTo: workspaceContainer.leadingAnchor),
            tabsBarHost.trailingAnchor.constraint(equalTo: workspaceContainer.trailingAnchor),
            tabsBarHost.bottomAnchor.constraint(equalTo: workspaceContainer.bottomAnchor),
            tabsH,
        ])

        emptyWorkspaceView.translatesAutoresizingMaskIntoConstraints = false
        emptyWorkspaceView.isHidden = true
        host.addSubview(emptyWorkspaceView)
        NSLayoutConstraint.activate([
            emptyWorkspaceView.topAnchor.constraint(equalTo: host.topAnchor),
            emptyWorkspaceView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            emptyWorkspaceView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            emptyWorkspaceView.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])

        loading.translatesAutoresizingMaskIntoConstraints = false
        loading.font = .systemFont(ofSize: 11.5, weight: .medium)
        loading.alignment = .center
        loading.drawsBackground = true
        loading.wantsLayer = true
        loading.layer?.cornerRadius = 7
        loading.layer?.masksToBounds = true
        loading.isHidden = true
        host.addSubview(loading)
        NSLayoutConstraint.activate([
            loading.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            loading.topAnchor.constraint(equalTo: host.topAnchor, constant: LoomEditorWindowStyle.headerHeight + 10),
            loading.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
            loading.heightAnchor.constraint(equalToConstant: 26),
        ])

        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        split.addArrangedSubview(sidebarEffect)
        split.addArrangedSubview(workspaceContainer)
        split.setHoldingPriority(.defaultLow + 2, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        split.translatesAutoresizingMaskIntoConstraints = false
        addSubview(split)

        let sidebarMin = sidebarEffect.widthAnchor.constraint(greaterThanOrEqualToConstant: 228)
        sidebarMin.priority = .defaultHigh
        let sidebarMax = sidebarEffect.widthAnchor.constraint(lessThanOrEqualToConstant: 360)
        sidebarMax.priority = .defaultHigh
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: topAnchor),
            split.leadingAnchor.constraint(equalTo: leadingAnchor),
            split.trailingAnchor.constraint(equalTo: trailingAnchor),
            split.bottomAnchor.constraint(equalTo: bottomAnchor),
            sidebarMin,
            sidebarMax,
        ])
        list.reloadData()
    }

    @objc private func toggleSidebarAction() {
        toggleSidebar()
    }

    private func buildEmptySearchView() {
        let icon = NSImageView()
        if let sym = EditorDesign.symbolImage("magnifyingglass", pointSize: 20, weight: .regular) {
            icon.image = sym
            if #available(macOS 10.14, *) { icon.contentTintColor = .tertiaryLabelColor }
        }
        let label = NSTextField(labelWithString: "No matching items")
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
        let clear = NSButton(title: "Clear Search", target: self, action: #selector(clearFilterAction))
        clear.bezelStyle = .rounded
        clear.controlSize = .small
        let stack = NSStackView(views: [icon, label, clear])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        emptySearchView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: emptySearchView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: emptySearchView.centerYAnchor),
        ])
    }

    @objc private func clearFilterAction() {
        setFilterQuery("")
    }

    public func setFilterQuery(_ query: String) {
        if query.isEmpty {
            searchField.change(state: .none, animated: false)
        } else {
            searchField.change(state: .focus, animated: false)
            searchField.setString(query)
        }
        applySearchFilter(query)
    }

    public func setHoveredSidebarRow(_ row: Int?) {
        let valid = row.flatMap { r -> Int? in
            guard r >= 0, r < sidebar.rows.count, case .item = sidebar.rows[r] else { return nil }
            return r
        }
        guard valid != hoveredSidebarRow else { return }
        let previous = hoveredSidebarRow
        hoveredSidebarRow = valid
        for candidate in [previous, valid].compactMap({ $0 }) {
            updateRowVisualState(candidate)
        }
    }

    public func sidebarRowHeight(forItemIndex index: Int) -> CGFloat? {
        guard let r = sidebar.row(of: index) else { return nil }
        return tableView(list, heightOfRow: r)
    }

    public func sidebarRowRectInWindow(forItemIndex index: Int) -> NSRect? {
        guard isSidebarVisible, let r = sidebar.row(of: index), r >= 0, r < sidebar.rows.count else { return nil }
        let rect = list.rect(ofRow: r)
        guard !rect.isEmpty else { return nil }
        return list.convert(rect.insetBy(dx: 8, dy: 1), to: nil)
    }

    public func sidebarRowShowsSecondaryText(forItemIndex index: Int) -> Bool {
        guard let r = sidebar.row(of: index),
              let cell = list.view(atColumn: 0, row: r, makeIfNecessary: true) as? SidebarItemCellView else {
            return false
        }
        return cell.isShowingSecondaryText
    }

    private func updateRowVisualState(_ rowIndex: Int) {
        guard rowIndex >= 0, rowIndex < sidebar.rows.count else { return }
        let selected = list.selectedRow == rowIndex
        let hovered = hoveredSidebarRow == rowIndex
        if let rowView = list.rowView(atRow: rowIndex, makeIfNecessary: false) as? SidebarRowView {
            rowView.isHovered = hovered
            rowView.isRowSelected = selected
            rowView.isDark = isDark
            rowView.needsDisplay = true
        }
        if let cell = list.view(atColumn: 0, row: rowIndex, makeIfNecessary: false) as? SidebarItemCellView {
            cell.setState(selected: selected, hovered: hovered, dark: isDark)
        }
    }

    private func placeSidebarDivider() {
        guard !didPlaceSplit, split.bounds.width > 0 else { return }
        didPlaceSplit = true
        placingSplit = true
        defer { placingSplit = false }
        if isSidebarVisible {
            sidebarEffect.isHidden = false
            split.setPosition(layoutStore.sidebarWidth, ofDividerAt: 0)
        } else {
            sidebarEffect.isHidden = true
            split.setPosition(0, ofDividerAt: 0)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        placeSidebarDivider()
        applySidebarAppearance()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()
        if flags == .command && key == "p" {
            openQuickOpen()
            return true
        }
        if flags == .command && key == "b" {
            toggleSidebar()
            return true
        }
        if flags == .command && key == "w" {
            closeActiveTab()
            return true
        }
        if let editor, editor.handleShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    public func setSidebarVisible(_ visible: Bool, animated: Bool = false) {
        setSidebarVisible(visible, animated: animated, savePreference: sidebarBeforeFocus == nil)
    }

    private func setSidebarVisible(_ visible: Bool, animated: Bool, savePreference: Bool) {
        guard isSidebarVisible != visible || sidebarEffect.isHidden == visible else { return }
        isSidebarVisible = visible
        if savePreference { layoutStore.sidebarCollapsed = !visible }
        let target: CGFloat = visible ? layoutStore.sidebarWidth : 0
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && (window?.isVisible == true) && (window?.canBecomeKey == true)
        placingSplit = true
        if visible { sidebarEffect.isHidden = false }
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.16
                split.setPosition(target, ofDividerAt: 0)
            }, completionHandler: { [weak self] in
                guard let self else { return }
                self.sidebarEffect.isHidden = !self.isSidebarVisible
                self.placingSplit = false
            })
        } else {
            split.setPosition(target, ofDividerAt: 0)
            sidebarEffect.isHidden = !visible
            placingSplit = false
        }
        editor?.setSidebarState(visible: visible, available: true)
    }

    public func toggleSidebar() {
        setSidebarVisible(!isSidebarVisible, animated: true)
    }

    public var isQuickOpenVisible: Bool { quickOpenPalette.isVisible }

    public func openQuickOpen() {
        guard let window else { return }
        let entries: [EditorPaletteEntry] = sidebar.items.enumerated().map { idx, item in
            let sectionLabel = item.section.isEmpty ? item.subtitle : (item.subtitle.isEmpty ? item.section : "\(item.section) · \(item.subtitle)")
            return EditorPaletteEntry(id: "\(idx)", title: item.title, subtitle: sectionLabel, icon: Self.sectionIcon(item.section), shortcut: "", keywords: "\(item.section) \(item.subtitle)")
        }
        quickOpenPalette.show(placeholder: "Quick Open — pages, plugins, projects…", emptyTitle: "No matching documents", entries: entries, parent: window) { [weak self] entry in
            if let idx = Int(entry.id) { self?.select(idx) }
        }
    }

    public func filterQuickOpen(_ query: String) {
        quickOpenPalette.setQuery(query)
    }

    @discardableResult
    public func confirmQuickOpen() -> Int? {
        guard let entry = quickOpenPalette.confirmSelection(), let idx = Int(entry.id) else { return nil }
        return idx
    }

    public func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        subview === sidebarEffect
    }

    public func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(proposedMinimumPosition, 204)
    }

    public func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        min(proposedMaximumPosition, 360)
    }

    public func splitViewDidResizeSubviews(_ notification: Notification) {
        guard didPlaceSplit, !placingSplit, !sidebarEffect.isHidden, sidebarEffect.frame.width >= 204 else { return }
        layoutStore.sidebarWidth = sidebarEffect.frame.width
    }

    public var selectedIndex: Int? {
        let r = list.selectedRow
        guard r >= 0 && r < sidebar.rows.count, case let .item(i) = sidebar.rows[r] else { return nil }
        return i
    }

    public func select(_ index: Int) {
        guard sidebar.items.indices.contains(index) else { return }
        let sec = sidebar.items[index].section
        if sidebar.collapsedSections.contains(sec) {
            sidebar.toggle(sec)
            list.reloadData()
        }
        let previousRow = list.selectedRow
        if let row = sidebar.row(of: index) {
            selectingRow = true
            list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            refreshSelectionHeights(previous: previousRow, current: row)
            list.scrollRowToVisible(row)
            selectingRow = false
        }
        open(index)
    }

    private func refreshSelectionHeights(previous: Int, current: Int) {
        var changed = IndexSet()
        if previous >= 0 && previous < sidebar.rows.count { changed.insert(previous) }
        if current >= 0 && current < sidebar.rows.count { changed.insert(current) }
        if !changed.isEmpty {
            list.noteHeightOfRows(withIndexesChanged: changed)
            for idx in changed {
                updateRowVisualState(idx)
            }
        }
    }

    public func closeTab(at index: Int) {
        guard let pos = openTabs.firstIndex(of: index) else { return }
        let wasActive = active == index || requested == index
        openTabs.remove(at: pos)
        if requested == index { requested = nil }
        if active == index { active = nil }
        discardEditor(index)
        if wasActive {
            if !openTabs.isEmpty {
                let nextIdx = openTabs[min(pos, openTabs.count - 1)]
                select(nextIdx)
            } else {
                let previousRow = list.selectedRow
                selectingRow = true
                list.deselectAll(nil)
                refreshSelectionHeights(previous: previousRow, current: -1)
                selectingRow = false
                syncEmptyWorkspace()
            }
        }
        syncTabsBar()
    }

    public func closeActiveTab() {
        guard let current = active ?? requested else { return }
        closeTab(at: current)
    }

    private func syncEmptyWorkspace() {
        let empty = editor == nil
        emptyWorkspaceView.isHidden = !empty
        syncTabsBar()
    }

    private func syncTabsBar() {
        let showTabs = openTabs.count > 1 && !(editor?.isFocusMode ?? false)
        tabsBarHost.isHidden = !showTabs
        tabsSeparator.isHidden = !showTabs
        tabsHeightConstraint?.constant = showTabs ? 30 : 0
        guard showTabs else { return }
        let tabValues: [Value] = openTabs.map { idx in
            let item = sidebar.items[idx]
            return .record(LoomRecord([
                "index": .int(idx),
                "title": .string(item.title),
                "icon": .string(Self.sectionIcon(item.section)),
                "dirty": .bool(drafts[idx] != nil),
            ]))
        }
        tabsBarHost.set("tabs", .list(tabValues))
        tabsBarHost.set("activeIndex", .int(active ?? requested ?? -1))
        tabsBarHost.flush()
    }

#if DEBUG
    public func followCheckout(_ registry: LoomLiveRegistry, sourceIDs: [String]) {
        checkoutSubscriptions = registry.observeCompilationInputs(sourceIDs: sourceIDs) { [weak self] in
            self?.reloadCompilationInputs()
        }
    }

    private func reloadCompilationInputs() {
        compilationInputsRevision += 1
        documents.removeAll()
        documentLRU.removeAll()
        guard cacheIdentity?() == identity else {
            if let selectedIndex { open(selectedIndex) }
            return
        }
        let order = [requested, active].compactMap { $0 } + editorLRU.reversed()
        var refreshed: Set<Int> = []
        for index in order where refreshed.insert(index).inserted {
            guard let view = warm[index], let config = sidebar.items[index].make() else { continue }
            originalSources[index] = config.source
            if drafts[index] == config.source { drafts[index] = nil }
            view.reloadCompilationInputs(config, source: drafts[index] ?? config.source)
        }
    }
#endif

    private func open(_ index: Int) {
        let newIdentity = cacheIdentity?()
        if newIdentity != identity {
            identity = newIdentity
            releaseAllEditors()
            drafts.removeAll()
            originalSources.removeAll()
        }
        guard requested != index else { return }
        if let pending = requested, pending != active { discardEditor(pending) }
        requested = index
        if !openTabs.contains(index) {
            openTabs.append(index)
            if openTabs.count > 10 {
                let evicted = openTabs.removeFirst()
                if evicted != active && evicted != index { discardEditor(evicted) }
            }
        }
        syncTabsBar()
        if active == index {
            loading.isHidden = true
            return
        }
        if let view = warm[index] {
            show(view, index: index)
            return
        }
        guard var config = sidebar.items[index].make() else {
            requested = nil
            loading.stringValue = "  \(sidebar.items[index].title) is unavailable  "
            loading.isHidden = false
            return
        }
        config.layoutStore = layoutStore
        originalSources[index] = config.source
        if drafts[index] == config.source { drafts[index] = nil }
        if let draft = drafts[index] { config.source = draft }
        let cached = documents[index].flatMap { $0.source == config.source ? $0 : nil }
        let view = LoomEditorView(config, frame: host.bounds, backgroundCompilation: true, startsCompilation: cached == nil, unsaved: drafts[index] != nil)
        wireEditorCallbacks(view, index: index)
        warm[index] = view
        view.setBrowserActive(false)
        view.autoresizingMask = [.width, .height]
        host.addSubview(view, positioned: .below, relativeTo: loading)
        view.onSourceChange = { [weak self] source in
            guard let self else { return }
            self.drafts[index] = source == self.originalSources[index] ? nil : source
            self.documents[index] = nil
            self.documentLRU.removeAll { $0 == index }
            self.syncTabsBar()
        }
        view.onSave = { [weak self] source in
            guard let self else { return }
            self.originalSources[index] = source
            self.drafts[index] = nil
            self.syncTabsBar()
        }
        let cacheDocument = config.demoTools != nil || config.moduleResolver == nil
        view.onCompilation = { [weak self] view in
            guard let self, self.warm[index] === view else { return }
            if let compiled = view.compilation, compiled.source == view.source, self.warmCapacity > 0, cacheDocument {
                self.documents[index] = compiled
                self.documentLRU.removeAll { $0 == index }
                self.documentLRU.append(index)
                if self.documentLRU.count > 16 { self.documents[self.documentLRU.removeFirst()] = nil }
            }
            if self.requested == index && self.active != index { self.show(view, index: index) }
        }
        loading.stringValue = "  Loading \(sidebar.items[index].title)…  "
        loading.isHidden = false
        if editor == nil { display(view) }
        if let cached {
            let revision = compilationInputsRevision
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.warm[index] === view, self.compilationInputsRevision == revision else { return }
                view.applyCompilation(.success(cached))
            }
        } else if view.compilation != nil || view.errorText != nil || !view.config.compilesSource {
            view.onCompilation?(view)
        }
    }

    private func wireEditorCallbacks(_ view: LoomEditorView, index: Int) {
        view.setSidebarState(visible: isSidebarVisible, available: true)
        view.onToggleSidebar = { [weak self] in self?.toggleSidebar() }
        view.onOpenQuickOpen = { [weak self] in self?.openQuickOpen() }
        view.onCloseTab = { [weak self] in self?.closeActiveTab() }
        view.onFocusModeChange = { [weak self, weak view] focused in
            guard let self, let view, self.editor === view else { return }
            self.updateSidebarFocus(focused)
            self.syncTabsBar()
        }
    }

    private func updateSidebarFocus(_ focused: Bool) {
        if focused {
            sidebarBeforeFocus = sidebarBeforeFocus ?? isSidebarVisible
            setSidebarVisible(false, animated: false, savePreference: false)
        } else if let wasVisible = sidebarBeforeFocus {
            sidebarBeforeFocus = nil
            setSidebarVisible(wasVisible, animated: false, savePreference: false)
        }
    }

    private func show(_ view: LoomEditorView, index: Int) {
        active = index
        display(view)
        loading.isHidden = true
        emptyWorkspaceView.isHidden = true
        editorLRU.removeAll { $0 == index }
        editorLRU.append(index)
        if editorLRU.count > max(1, warmCapacity), let oldest = editorLRU.first { discardEditor(oldest) }
        syncTabsBar()
        onSelect?(sidebar.items[index])
    }

    private func display(_ view: LoomEditorView) {
        if editor !== view {
            let focusCode = window?.firstResponder !== list && !searchField.isResponder
            editor?.setBrowserActive(false)
            editor = view
            updateSidebarFocus(view.isFocusMode)
            view.setSidebarState(visible: isSidebarVisible, available: true)
            view.setBrowserActive(true, focusCode: focusCode)
        }
        window?.title = "Loom · \(view.title)"
    }

    private func discardEditor(_ index: Int) {
        if let editor, warm[index] === editor {
            editor.setBrowserActive(false)
            self.editor = nil
            updateSidebarFocus(false)
        }
        editorLRU.removeAll { $0 == index }
        originalSources[index] = nil
        if let removed = warm.removeValue(forKey: index) {
            if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: removed) {
                window?.makeFirstResponder(editor?.codeView)
            }
            removed.releasePreviewRuntime()
            removed.removeFromSuperview()
        }
    }

    static func sectionIcon(_ section: String) -> String {
        let lower = section.lowercased()
        if let icon = LoomHostProfile.current.tooling.browserSectionIcons.first(where: { lower.contains($0.match) }) { return icon.symbol }
        if lower.contains("assistant") { return "sparkles" }
        if lower.contains("plugin") { return "puzzlepiece.extension" }
        if lower.contains("game") { return "gamecontroller" }
        if lower.contains("tool") { return "wrench.and.screwdriver" }
        if lower.contains("3d") { return "cube" }
        if lower.contains("2d") { return "atom" }
        if lower.contains("basic") { return "square.grid.2x2" }
        return "doc.text"
    }

    @objc private func sidebarClicked() {
        let clicked = list.clickedRow
        guard clicked >= 0 && clicked < sidebar.rows.count, case let .header(section, _) = sidebar.rows[clicked] else { return }
        sidebar.toggle(section)
        let current = requested
        selectingRow = true
        list.reloadData()
        if let current, let r = sidebar.row(of: current) {
            list.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false)
            refreshSelectionHeights(previous: -1, current: r)
        }
        selectingRow = false
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { sidebar.rows.count }

    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        false
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .header = sidebar.rows[row] { return false }
        return true
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch sidebar.rows[row] {
        case .header:
            return row == 0 ? 24 : 30
        case let .item(index):
            if tableView.selectedRow == row && !sidebar.items[index].subtitle.isEmpty {
                return 44
            }
            return 32
        }
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if case .header = sidebar.rows[row] {
            return NSTableRowView()
        }
        let id = NSUserInterfaceItemIdentifier("sidebar.row")
        let rowView = (tableView.makeView(withIdentifier: id, owner: nil) as? SidebarRowView) ?? SidebarRowView(identifier: id)
        rowView.isDark = isDark
        rowView.isRowSelected = tableView.selectedRow == row
        rowView.isHovered = hoveredSidebarRow == row
        return rowView
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch sidebar.rows[row] {
        case let .header(title, count):
            let id = NSUserInterfaceItemIdentifier("sidebar.header")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? SidebarSectionHeaderCell) ?? SidebarSectionHeaderCell(identifier: id)
            cell.configure(title: title, count: count, collapsed: sidebar.collapsedSections.contains(title), isFirst: row == 0, dark: isDark)
            return cell
        case let .item(index):
            let item = sidebar.items[index]
            let id = NSUserInterfaceItemIdentifier("sidebar.item")
            let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? SidebarItemCellView) ?? SidebarItemCellView(identifier: id)
            let isSelected = tableView.selectedRow == row
            let isHovered = hoveredSidebarRow == row
            cell.configure(
                title: item.title,
                subtitle: item.subtitle,
                icon: Self.sectionIcon(item.section),
                selected: isSelected,
                hovered: isHovered,
                dark: isDark
            )
            return cell
        }
    }

    private var lastSelectedRow = -1

    public func tableViewSelectionDidChange(_ notification: Notification) {
        let current = list.selectedRow
        let previous = lastSelectedRow
        lastSelectedRow = current
        refreshSelectionHeights(previous: previous, current: current)
        guard !selectingRow, let index = selectedIndex else { return }
        open(index)
    }

    private func applySearchFilter(_ raw: String) {
        let change = sidebar.applySearchFilter(raw)
        if let count = change.count { sidebarCount.stringValue = count }
        guard change.reload else { return }
        let current = requested
        emptySearchView.isHidden = !sidebar.showsEmptySearch
        listScroll.isHidden = !emptySearchView.isHidden
        hoveredSidebarRow = nil
        selectingRow = true
        list.reloadData()
        if let current = current, let row = sidebar.row(of: current) {
            list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            lastSelectedRow = row
            refreshSelectionHeights(previous: -1, current: row)
        } else {
            lastSelectedRow = -1
        }
        selectingRow = false
    }

    public func assistantContextTarget(atWindowPoint point: NSPoint) -> AssistantDropTarget? {
        guard let window else { return nil }
        if isSidebarVisible && !sidebarEffect.isHidden {
            let inSidebar = sidebarEffect.convert(point, from: nil)
            if sidebarEffect.bounds.contains(inSidebar) {
                let inList = list.convert(point, from: nil)
                let hitRow = list.row(at: inList)
                if hitRow >= 0, hitRow < sidebar.rows.count, case let .item(index) = sidebar.rows[hitRow] {
                    let item = sidebar.items[index]
                    let isPlugin = item.pluginID != nil || item.pluginContext != nil
                        || item.section.lowercased().contains("plugin")
                        || item.section.lowercased().contains("assistant")
                    let rowRect = list.convert(list.rect(ofRow: hitRow).insetBy(dx: 8, dy: 1), to: nil)
                    if isPlugin {
                        let pluginIdentifier = item.pluginID ?? item.subtitle
                        let key = "loom-plugin:\(pluginIdentifier.isEmpty ? item.title : pluginIdentifier)"
                        return AssistantDropTarget(
                            id: key,
                            zone: .sidebarPlugin,
                            chipLabel: "Plugin · \(item.title)",
                            title: item.title,
                            symbol: AssistantContextZone.sidebarPlugin.defaultSymbol,
                            highlightRectInWindow: rowRect,
                            cornerRadius: 10,
                            view: list,
                            window: window,
                            conversationKey: key,
                            metadata: [
                                "pluginId": pluginIdentifier,
                                "pluginTitle": item.title,
                                "section": item.section,
                                "subtitle": item.subtitle,
                            ],
                            contextSummary: { [weak self] in
                                if let custom = item.pluginContext?() {
                                    return custom
                                }
                                var lines = [
                                    "[Attached Loom plugin from sidebar]",
                                    "Plugin: \(item.title)",
                                ]
                                if !pluginIdentifier.isEmpty { lines.append("Identifier: \(pluginIdentifier)") }
                                if !item.subtitle.isEmpty { lines.append("Summary: \(item.subtitle)") }
                                if !item.section.isEmpty { lines.append("Section: \(item.section)") }
                                if let self, self.active == index, let activeEditor = self.editor {
                                    lines.append("Open file: \(activeEditor.fileDisplayName)")
                                }
                                return lines.joined(separator: "\n")
                            }
                        )
                    }
                    let key = "loom-sidebar:\(item.title)"
                    return AssistantDropTarget(
                        id: key,
                        zone: .editor,
                        chipLabel: item.title,
                        title: item.title,
                        symbol: Self.sectionIcon(item.section),
                        highlightRectInWindow: rowRect,
                        cornerRadius: 10,
                        view: list,
                        window: window,
                        conversationKey: key,
                        metadata: ["document": item.title, "section": item.section],
                        contextSummary: {
                            "[Attached Loom workspace item]\nItem: \(item.title)\nSection: \(item.section)\nSummary: \(item.subtitle)"
                        }
                    )
                }
            }
        }
        return editor?.assistantContextTarget(atWindowPoint: point)
    }

    public func assistantDefaultContextTarget() -> AssistantDropTarget? {
        editor?.assistantDefaultContextTarget()
    }
}

public enum LoomEditorBrowserWindow {
    private static var windows: [NSWindow] = []

    @discardableResult
    public static func present(title: String, items: [LoomEditorBrowserItem], selected: Int = 0, autosaveName: String = "LoomEditorBrowser", warmCapacity: Int = 4, cacheIdentity: (() -> AnyHashable?)? = nil) -> NSWindow {
        let browser = LoomEditorBrowserView(items: items, selected: selected, warmCapacity: warmCapacity, cacheIdentity: cacheIdentity)
        let window = NSWindow(contentRect: browser.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.title = "Loom · \(title)"
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 1020, height: 560)
        window.contentView = browser
        window.setFrameAutosaveName(autosaveName)
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.removeAll { !$0.isVisible }
        windows.append(window)
        if let editor = browser.editor { window.title = "Loom · \(editor.title)" }
        let observer = WindowCloseObserver(window: window) {
            browser.releaseAllEditors()
            windows.removeAll { !$0.isVisible }
        }
        objc_setAssociatedObject(window, &WindowCloseObserver.key, observer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return window
    }
}

final class HairlineSeparatorView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let dark = effectiveAppearance.loomIsDark
        layer?.backgroundColor = EditorDesign.separator(dark: dark).cgColor
    }
}

final class EmptyHintView: NSView {
    private let iconView = NSImageView()
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField

    init(icon: String, title: String, subtitle: String) {
        titleLabel = NSTextField(labelWithString: title)
        subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
        super.init(frame: .zero)
        wantsLayer = true
        if let sym = EditorDesign.symbolImage(icon, pointSize: 22, weight: .regular) {
            iconView.image = sym
            if #available(macOS 10.14, *) { iconView.contentTintColor = .tertiaryLabelColor }
        }
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        let stack = NSStackView(views: [iconView, titleLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let dark = effectiveAppearance.loomIsDark
        layer?.backgroundColor = EditorDesign.editorBackground(dark: dark).cgColor
    }
}

public enum LoomEditorWindow {
    private static var windows: [NSWindow] = []

    @discardableResult
    public static func present(_ config: LoomEditorConfiguration) -> NSWindow {
        let editor = LoomEditorView(config)
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.title = "Loom · \(config.title)"
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 900, height: 520)
        window.contentView = editor
        window.setFrameAutosaveName("LoomEditor")
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.removeAll { !$0.isVisible }
        windows.append(window)
        let observer = WindowCloseObserver(window: window) {
            editor.releasePreviewRuntime()
            windows.removeAll { !$0.isVisible }
        }
        objc_setAssociatedObject(window, &WindowCloseObserver.key, observer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return window
    }

    public static func runApplication(presenting present: () -> Void) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        present()
        app.activate(ignoringOtherApps: true)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async { if !NSApp.windows.contains(where: { $0.isVisible }) { exit(0) } }
        }
        app.run()
    }
}

final class WindowCloseObserver: NSObject {
    static var key = 0
    private var token: NSObjectProtocol?

    init(window: NSWindow, onClose: @escaping () -> Void) {
        super.init()
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
            if let token = self?.token { NotificationCenter.default.removeObserver(token) }
            self?.token = nil
            onClose()
            window?.contentView = nil
        }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}

extension LoomEditorWindowStyle {
    public static func configure(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.colorSpace = .sRGB
        if #available(macOS 11.0, *) {
            window.toolbarStyle = .unified
            if window.toolbar == nil {
                let toolbar = NSToolbar(identifier: NSToolbar.Identifier("LoomUnifiedHeader"))
                toolbar.showsBaselineSeparator = false
                toolbar.displayMode = .iconOnly
                window.toolbar = toolbar
            }
        }
    }
}

struct EditorDesign {
    static let sRGBColorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: alpha)
    }

    static func color(_ value: EditorDesignPalette.ColorValue) -> NSColor {
        color(value.hex, alpha: CGFloat(value.alpha))
    }

    static func chromeBackground(dark: Bool) -> NSColor { color(EditorDesignPalette.chromeBackground(dark: dark)) }
    static func sidebarBackground(dark: Bool) -> NSColor { color(EditorDesignPalette.sidebarBackground(dark: dark)) }
    static func sidebarTint(dark: Bool) -> NSColor { color(EditorDesignPalette.sidebarTint(dark: dark)) }
    static func editorBackground(dark: Bool) -> NSColor { color(EditorDesignPalette.editorBackground(dark: dark)) }
    static func gutterBackground(dark: Bool) -> NSColor { color(EditorDesignPalette.gutterBackground(dark: dark)) }
    static func canvasBackground(dark: Bool) -> NSColor { color(EditorDesignPalette.canvasBackground(dark: dark)) }
    static func surface(dark: Bool) -> NSColor { color(EditorDesignPalette.surface(dark: dark)) }
    static func surfaceStrong(dark: Bool) -> NSColor { color(EditorDesignPalette.surfaceStrong(dark: dark)) }
    static func card(dark: Bool) -> NSColor { color(EditorDesignPalette.card(dark: dark)) }
    static func separator(dark: Bool) -> NSColor { color(EditorDesignPalette.separator(dark: dark)) }
    static func accent(dark: Bool) -> NSColor { color(EditorDesignPalette.accent(dark: dark)) }
    static func listSelection(dark: Bool) -> NSColor { color(EditorDesignPalette.listSelection(dark: dark)) }
    static func listSelectionText(dark: Bool) -> NSColor { color(EditorDesignPalette.listSelectionText(dark: dark)) }
    static func listHover(dark: Bool) -> NSColor { color(EditorDesignPalette.listHover(dark: dark)) }
    static func sectionHeader(dark: Bool) -> NSColor { color(EditorDesignPalette.sectionHeader(dark: dark)) }
    static func text(dark: Bool) -> NSColor { color(EditorDesignPalette.text(dark: dark)) }
    static func secondary(dark: Bool) -> NSColor { color(EditorDesignPalette.secondary(dark: dark)) }
    static func muted(dark: Bool) -> NSColor { color(EditorDesignPalette.muted(dark: dark)) }
    static func currentLine(dark: Bool) -> NSColor { color(EditorDesignPalette.currentLine(dark: dark)) }
    static func bracketFill(dark: Bool) -> NSColor { color(EditorDesignPalette.bracketFill(dark: dark)) }
    static func bracketBorder(dark: Bool) -> NSColor { color(EditorDesignPalette.bracketBorder(dark: dark)) }
    static func error(dark: Bool) -> NSColor { color(EditorDesignPalette.error(dark: dark)) }
    static func warning(dark: Bool) -> NSColor { color(EditorDesignPalette.warning(dark: dark)) }
    static func success(dark: Bool) -> NSColor { color(EditorDesignPalette.success(dark: dark)) }

    static func symbolImage(_ name: String, pointSize: CGFloat = 13, weight: NSFont.Weight = .medium) -> NSImage? {
        guard #available(macOS 11.0, *) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    static func renderedSymbolCGImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor, canvasSize: NSSize) -> CGImage {
        let scale: CGFloat = 2
        let pw = max(2, Int((canvasSize.width * scale).rounded()))
        let ph = max(2, Int((canvasSize.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: pw,
            height: ph,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGBColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            preconditionFailure("failed to allocate sRGB symbol bitmap context")
        }
        let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        ctx.scaleBy(x: scale, y: scale)
        if let image = symbolImage(name, pointSize: pointSize, weight: weight) {
            let drawRect = NSRect(
                x: ((canvasSize.width - image.size.width) / 2).rounded(),
                y: ((canvasSize.height - image.size.height) / 2).rounded(),
                width: image.size.width,
                height: image.size.height
            )
            image.draw(in: drawRect)
            color.set()
            NSRect(origin: .zero, size: canvasSize).fill(using: .sourceIn)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let rendered = ctx.makeImage() else {
            preconditionFailure("failed to materialize sRGB symbol image")
        }
        return rendered
    }

    static func searchStyle(dark: Bool) -> LoomSearchField.Style {
        let iconTint = muted(dark: dark)
        return LoomSearchField.Style(
            background: surface(dark: dark).cgColor,
            searchImage: renderedSymbolCGImage("magnifyingglass", pointSize: 12.5, weight: .medium, color: iconTint, canvasSize: NSSize(width: 16, height: 16)),
            clearImage: renderedSymbolCGImage("xmark.circle.fill", pointSize: 13, weight: .medium, color: iconTint, canvasSize: NSSize(width: 16, height: 16)),
            placeholder: "Search",
            textColor: text(dark: dark).cgColor,
            placeholderColor: muted(dark: dark).cgColor,
            font: .systemFont(ofSize: 13, weight: .regular),
            cornerRadius: 15
        )
    }

    static func chromeTheme(dark: Bool) -> LoomTheme {
        LoomTheme(colors: EditorDesignPalette.chromeColors(dark: dark).mapValues { LoomTheme.rgb($0.hex, CGFloat($0.alpha)) }, isDark: dark)
    }

    static func parseHexColor(_ string: String) -> NSColor? {
        EditorDesignPalette.parseHex(string).map(color)
    }

    static func hexString(_ color: CGColor) -> String {
        guard let rgb = color.converted(to: sRGBColorSpace, intent: .defaultIntent, options: nil),
              let comps = rgb.components, comps.count >= 3 else { return "" }
        let a = comps.count >= 4 ? Double(comps[3]) : 1
        return EditorDesignPalette.formatHex(red: Double(comps[0]), green: Double(comps[1]), blue: Double(comps[2]), alpha: a)
    }
}
