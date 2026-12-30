import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PrismCore

public enum SidebarFilter: Hashable, Sendable {
    case all
    case recent
    case running
    case group(String)
}

public enum InstanceLayoutMode: String, CaseIterable, Sendable {
    case grid
    case list
}

public enum InstanceSortOrder: String, CaseIterable, Sendable, Identifiable {
    case lastPlayed = "Last Played"
    case name = "Name"
    case playtime = "Playtime"
    case version = "Minecraft Version"

    public var id: String { rawValue }
}

public struct MainWindowView: View {
    @Bindable public var model: PrismAppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var sidebarFilter: SidebarFilter? = .all
    @State private var selectedInstanceID: String?
    @State private var searchText: String = ""
    @State private var layoutMode: InstanceLayoutMode = .grid
    @State private var sortOrder: InstanceSortOrder = .lastPlayed
    @State private var showInspector: Bool = false
    @State private var showNewInstanceSheet: Bool = false
    @State private var showAccountsSheet: Bool = false
    @State private var showWizardSheet: Bool = false
    @State private var showIconPicker: Bool = false
    @State private var showQuickSwitcher: Bool = false
    @State private var renamingInstance: MinecraftInstance?
    @State private var renameText: String = ""
    @State private var copyTargetInstance: MinecraftInstance?
    @State private var copyNewName: String = ""
    @State private var newGroupSheetInstanceID: String?
    @State private var newGroupName: String = ""
    @State private var isDropTargeted: Bool = false

    @Namespace private var glassNamespace

    public var onOpenInstanceWorkspace: ((String) -> Void)?
    public var onOpenAccounts: (() -> Void)?

    public init(
        model: PrismAppModel,
        onOpenInstanceWorkspace: ((String) -> Void)? = nil,
        onOpenAccounts: (() -> Void)? = nil
    ) {
        self.model = model
        self.onOpenInstanceWorkspace = onOpenInstanceWorkspace
        self.onOpenAccounts = onOpenAccounts
    }

    private var filteredInstances: [MinecraftInstance] {
        var list = model.instanceStore.instances

        switch sidebarFilter ?? .all {
        case .all:
            break
        case .recent:
            list = list.filter { $0.lastLaunchTime != nil }
        case .running:
            let running = Set(model.launchCoordinator.runningInstanceIDs)
            list = list.filter { running.contains($0.id) }
        case .group(let groupName):
            list = list.filter { $0.group == groupName }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(query)
                || $0.minecraftVersion.localizedCaseInsensitiveContains(query)
                || $0.modLoader.displayName.localizedCaseInsensitiveContains(query)
                || ($0.group?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }

        switch sortOrder {
        case .name:
            list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .lastPlayed:
            list.sort {
                let l = $0.lastLaunchTime ?? .distantPast
                let r = $1.lastLaunchTime ?? .distantPast
                if l != r { return l > r }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .playtime:
            list.sort {
                if $0.totalTimePlayed != $1.totalTimePlayed { return $0.totalTimePlayed > $1.totalTimePlayed }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .version:
            list.sort { PrismVersion($0.minecraftVersion) > PrismVersion($1.minecraftVersion) }
        }
        return list
    }

    private var selectedInstance: MinecraftInstance? {
        if let selectedInstanceID, let found = model.instanceStore.instance(id: selectedInstanceID) {
            return found
        }
        return filteredInstances.first
    }

    public var body: some View {
        NavigationSplitView {
            sidebarContent
        } detail: {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    if let spotlight = selectedInstance, !filteredInstances.isEmpty {
                        selectedInstanceHeader(spotlight)
                        Divider()
                    }
                    instancesLibraryBody
                }
                floatingLiquidGlassBar
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleFileDrop(providers: providers)
            }
        }
        .inspector(isPresented: $showInspector) {
            inspectorContent
                .inspectorColumnWidth(min: 250, ideal: 280, max: 340)
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search instances")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showQuickSwitcher = true
                } label: {
                    Label("Quick Switch", systemImage: "magnifyingglass.circle")
                }
                .keyboardShortcut("k", modifiers: .command)
                .help("Quickly switch or launch a profile (⌘K)")

                Button {
                    showNewInstanceSheet = true
                } label: {
                    Label("New Instance", systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
                .help("Create or import an instance (⌘N)")

                Picker("Layout", selection: $layoutMode) {
                    Image(systemName: "square.grid.2x2").tag(InstanceLayoutMode.grid)
                    Image(systemName: "list.bullet").tag(InstanceLayoutMode.list)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .help("Switch between Grid and List view")

                Menu {
                    Picker("Sort By", selection: $sortOrder) {
                        ForEach(InstanceSortOrder.allCases) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .help("Sort instances")

                Button {
                    showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Toggle details inspector")
            }
        }
        .sheet(isPresented: $showNewInstanceSheet) {
            NewInstanceSheet(model: model) { created in
                selectedInstanceID = created.id
            }
        }
        .sheet(isPresented: $showQuickSwitcher) {
            QuickProfileSwitcherSheet(model: model) { picked, launchNow in
                selectedInstanceID = picked.id
                if launchNow {
                    model.launch(instance: picked)
                }
            }
        }
        .sheet(isPresented: $showWizardSheet) {
            SetupWizardView(model: model)
        }
        .sheet(isPresented: $showAccountsSheet) {
            QuickAccountsSheet(model: model)
        }
        .alert("Rename Instance", isPresented: Binding(
            get: { renamingInstance != nil },
            set: { if !$0 { renamingInstance = nil } }
        )) {
            TextField("Instance Name", text: $renameText)
            Button("Cancel", role: .cancel) { renamingInstance = nil }
            Button("Rename") {
                if let inst = renamingInstance {
                    try? model.instanceStore.renameInstance(id: inst.id, to: renameText)
                }
                renamingInstance = nil
            }
        }
        .alert("Copy Instance", isPresented: Binding(
            get: { copyTargetInstance != nil },
            set: { if !$0 { copyTargetInstance = nil } }
        )) {
            TextField("New Instance Name", text: $copyNewName)
            Button("Cancel", role: .cancel) { copyTargetInstance = nil }
            Button("Copy") {
                if let inst = copyTargetInstance, !copyNewName.isEmpty {
                    if let copied = try? model.instanceStore.copyInstance(id: inst.id, newName: copyNewName) {
                        selectedInstanceID = copied.id
                    }
                }
                copyTargetInstance = nil
            }
        }
        .alert("Assign Group", isPresented: Binding(
            get: { newGroupSheetInstanceID != nil },
            set: { if !$0 { newGroupSheetInstanceID = nil } }
        )) {
            TextField("Group Name", text: $newGroupName)
            Button("Cancel", role: .cancel) { newGroupSheetInstanceID = nil }
            Button("Save") {
                if let id = newGroupSheetInstanceID {
                    try? model.instanceStore.setGroup(newGroupName, for: id)
                }
                newGroupSheetInstanceID = nil
            }
        }
        .task {
            await model.startupTasks()
            if !model.settings.setupWizardDone && model.instanceStore.instances.isEmpty {
                showWizardSheet = true
            }
            if selectedInstanceID == nil {
                selectedInstanceID = filteredInstances.first?.id
            }
        }
        .onChange(of: model.pendingImportURL) { _, newURL in
            if newURL != nil {
                showNewInstanceSheet = true
            }
        }
    }

    // MARK: - Selected Instance Header

    private func selectedInstanceHeader(_ inst: MinecraftInstance) -> some View {
        let session = model.launchCoordinator.session(for: inst.id)

        return HStack(spacing: 16) {
            Button {
                showIconPicker = true
            } label: {
                InstanceArtworkView(
                    iconKey: inst.iconKey,
                    loader: inst.modLoader,
                    iconsDir: model.paths.iconsDir,
                    size: 56
                )
            }
            .buttonStyle(.plain)
            .help("Change instance icon")
            .popover(isPresented: $showIconPicker, arrowEdge: .bottom) {
                InstanceIconPickerPopover(
                    iconsDir: model.paths.iconsDir,
                    currentKey: inst.iconKey
                ) { pickedKey in
                    var updated = inst
                    updated.iconKey = pickedKey
                    try? model.instanceStore.updateInstance(updated)
                    showIconPicker = false
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(inst.name)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if session.isRunning {
                        Label("Running", systemImage: "circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                            .fixedSize()
                    }
                }

                HStack(spacing: 12) {
                    if !inst.minecraftVersion.isEmpty {
                        Text(inst.minecraftVersion)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    LoaderBadgePill(loader: inst.modLoader)
                    if inst.totalTimePlayed >= 60 {
                        Text(PlaytimeFormatter.format(inst.totalTimePlayed))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 12)

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if case .preparing(let stage, let progress) = session.state {
                        HStack(spacing: 8) {
                            ProgressView(value: progress).frame(width: 72)
                            Text(stage).font(.caption).lineLimit(1).frame(maxWidth: 140)
                            Button {
                                model.kill(instanceID: inst.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                            .help("Cancel launch")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .adaptiveGlass(.regular.interactive(), in: Capsule())
                        .glassEffectID("hero-play", in: glassNamespace)
                    } else if session.isRunning {
                        Button(role: .destructive) {
                            model.kill(instanceID: inst.id)
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.red)
                        .controlSize(.large)
                        .fixedSize()
                        .glassEffectID("hero-play", in: glassNamespace)
                    } else {
                        Button {
                            model.launch(instance: inst, mode: .normal)
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .fixedSize()
                        .keyboardShortcut("r", modifiers: .command)
                        .glassEffectID("hero-play", in: glassNamespace)
                    }

                    Button {
                        openWorkspace(for: inst.id)
                    } label: {
                        Label("Edit", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .fixedSize()
                    .keyboardShortcut("i", modifiers: .command)
                    .help("Edit mods, worlds, versions, and settings (⌘I)")

                    Button {
                        openWindow(id: "console", value: inst.id)
                    } label: {
                        Image(systemName: "terminal")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .fixedSize()
                    .help("Console")

                    Button {
                        NSWorkspace.shared.open(inst.gameRoot)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .fixedSize()
                    .help("Open Minecraft Folder")

                    Menu {
                        Button("Launch Offline") { model.launch(instance: inst, mode: .offline) }
                        Divider()
                        Button("Change Icon…") { showIconPicker = true }
                        Button("Rename…") {
                            renamingInstance = inst
                            renameText = inst.name
                        }
                        Button("Copy Instance…") {
                            copyTargetInstance = inst
                            copyNewName = "\(inst.name) Copy"
                        }
                        Button("Assign Group…") {
                            newGroupSheetInstanceID = inst.id
                            newGroupName = inst.group ?? ""
                        }
                        Button("Export .zip…") { exportInstance(inst) }
                        Divider()
                        Button("Move to Trash", role: .destructive) {
                            try? model.instanceStore.trashInstance(id: inst.id)
                            selectedInstanceID = filteredInstances.first?.id
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .adaptiveGlass(.regular.interactive(), in: Capsule())
                    .help("More actions")
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        let runningCount = model.launchCoordinator.runningInstanceIDs.count

        return List(selection: $sidebarFilter) {
            Section("Library") {
                Label("All Instances", systemImage: "square.grid.2x2")
                    .tag(SidebarFilter.all)

                Label("Recently Played", systemImage: "clock")
                    .tag(SidebarFilter.recent)

                if runningCount > 0 {
                    Label("Running", systemImage: "play.circle")
                        .badge(runningCount)
                        .tag(SidebarFilter.running)
                } else {
                    Label("Running", systemImage: "play.circle")
                        .tag(SidebarFilter.running)
                }
            }

            if !model.instanceStore.allGroupNames.isEmpty {
                Section("Groups") {
                    ForEach(model.instanceStore.allGroupNames, id: \.self) { groupName in
                        Label(groupName, systemImage: "folder")
                            .tag(SidebarFilter.group(groupName))
                            .contextMenu {
                                Button("Delete Group", role: .destructive) {
                                    try? model.instanceStore.deleteGroup(groupName)
                                }
                            }
                    }
                }
            }

            if model.settings.showNews, let latestNews = model.newsItems.first {
                Section("News") {
                    if let url = latestNews.link {
                        Link(destination: url) {
                            Label(latestNews.title, systemImage: "newspaper")
                                .font(.caption)
                                .lineLimit(2)
                        }
                    } else {
                        Text(latestNews.title)
                            .font(.caption)
                            .lineLimit(2)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 205, ideal: 220, max: 270)
        .navigationTitle(PrismBuildInfo.appName)
        .safeAreaInset(edge: .bottom) {
            accountFooterCard
                .padding(10)
        }
    }

    private var accountFooterCard: some View {
        Button {
            if let onOpenAccounts {
                onOpenAccounts()
            } else {
                showAccountsSheet = true
            }
        } label: {
            HStack(spacing: 10) {
                SkinFaceAvatarView(skinData: model.accountStore.defaultAccount?.profile?.skin.pngData, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.accountStore.defaultAccount?.profileName ?? "Sign In")
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Text(model.accountStore.defaultAccount?.type.rawValue ?? "Add account")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .adaptiveGlass(.regular.interactive(), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityLabel("Active Minecraft Account")
    }

    // MARK: - Instances Library Body

    @ViewBuilder
    private var instancesLibraryBody: some View {
        if filteredInstances.isEmpty {
            ContentUnavailableView {
                Label(
                    searchText.isEmpty ? "No Instances" : "No Matching Instances",
                    systemImage: searchText.isEmpty ? "cube.transparent" : "magnifyingglass"
                )
            } description: {
                Text(searchText.isEmpty
                     ? "Create an instance or drop a .mrpack or .zip archive here."
                     : "Try a different search term or group.")
            } actions: {
                if searchText.isEmpty {
                    Button("Create Instance") {
                        showNewInstanceSheet = true
                    }
                    .buttonStyle(.glassProminent)
                } else {
                    Button("Clear Search") {
                        searchText = ""
                    }
                    .buttonStyle(.glass)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if layoutMode == .grid {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 124, maximum: 148), spacing: 12)], spacing: 16) {
                    ForEach(filteredInstances) { inst in
                        InstanceIconTile(
                            instance: inst,
                            iconsDir: model.paths.iconsDir,
                            runState: model.launchCoordinator.session(for: inst.id).state,
                            isSelected: selectedInstance?.id == inst.id,
                            onQuickPlay: {
                                selectedInstanceID = inst.id
                                model.launch(instance: inst)
                            }
                        )
                        .onTapGesture(count: 2) {
                            selectedInstanceID = inst.id
                            model.launch(instance: inst)
                        }
                        .onTapGesture {
                            selectedInstanceID = inst.id
                        }
                        .contextMenu { instanceContextMenu(for: inst) }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 76)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            List(filteredInstances, selection: $selectedInstanceID) { inst in
                HStack(spacing: 12) {
                    InstanceArtworkView(iconKey: inst.iconKey, loader: inst.modLoader, iconsDir: model.paths.iconsDir, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(inst.name)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            if !inst.minecraftVersion.isEmpty && inst.minecraftVersion != inst.name {
                                Text(inst.minecraftVersion)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if inst.modLoader != .vanilla {
                                Text(inst.modLoader.displayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer()
                    if model.launchCoordinator.session(for: inst.id).isRunning {
                        Text("Running")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    } else if inst.totalTimePlayed >= 60 {
                        Text(PlaytimeFormatter.format(inst.totalTimePlayed))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .tag(inst.id)
                .contextMenu { instanceContextMenu(for: inst) }
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
    }

    @ViewBuilder
    private func instanceContextMenu(for inst: MinecraftInstance) -> some View {
        let session = model.launchCoordinator.session(for: inst.id)
        if session.isBusy {
            Button("Stop Instance", role: .destructive) {
                model.kill(instanceID: inst.id)
            }
        } else {
            Button("Play") { model.launch(instance: inst, mode: .normal) }
            Button("Play Offline") { model.launch(instance: inst, mode: .offline) }
        }
        Divider()
        Button("Edit Instance…") { openWorkspace(for: inst.id) }
        Button("View Console…") { openWindow(id: "console", value: inst.id) }
        Button("Open Minecraft Folder") {
            NSWorkspace.shared.open(inst.gameRoot)
        }
        Divider()
        Button("Rename…") {
            renamingInstance = inst
            renameText = inst.name
        }
        Button("Copy Instance…") {
            copyTargetInstance = inst
            copyNewName = "\(inst.name) Copy"
        }
        Button("Change Group…") {
            newGroupSheetInstanceID = inst.id
            newGroupName = inst.group ?? ""
        }
        Button("Export .zip…") { exportInstance(inst) }
        Divider()
        Button("Move to Trash", role: .destructive) {
            try? model.instanceStore.trashInstance(id: inst.id)
            if selectedInstanceID == inst.id {
                selectedInstanceID = filteredInstances.first?.id
            }
        }
    }

    // MARK: - Optional Collapsible Inspector

    @ViewBuilder
    private var inspectorContent: some View {
        if let inst = selectedInstance {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Details")
                        .font(.headline)

                    LabeledContent("Version", value: inst.minecraftVersion.isEmpty ? "Unknown" : inst.minecraftVersion)
                    LabeledContent("Loader", value: inst.modLoader.displayName)
                    LabeledContent("Playtime", value: PlaytimeFormatter.format(inst.totalTimePlayed))
                    if let last = inst.lastLaunchTime {
                        LabeledContent("Last Played", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let group = inst.group {
                        LabeledContent("Group", value: group)
                    }
                    if inst.isManagedPack {
                        LabeledContent("Modpack", value: inst.managedPackName.isEmpty ? inst.managedPackType : inst.managedPackName)
                    }

                    if !inst.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Divider()
                        Text("Notes")
                            .font(.headline)
                        Text(inst.notes)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        InspectorActionRow(title: "Edit Instance", icon: "slider.horizontal.3") {
                            openWorkspace(for: inst.id)
                        }
                        InspectorActionRow(title: "Open Console", icon: "terminal") {
                            openWindow(id: "console", value: inst.id)
                        }
                        InspectorActionRow(title: "Open Minecraft Folder", icon: "folder") {
                            NSWorkspace.shared.open(inst.gameRoot)
                        }
                        InspectorActionRow(title: "Export .zip", icon: "square.and.arrow.up") {
                            exportInstance(inst)
                        }
                    }
                }
                .padding(16)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            ContentUnavailableView(
                "No Selection",
                systemImage: "sidebar.right",
                description: Text("Select an instance to view its details.")
            )
        }
    }

    // MARK: - Floating Liquid Glass Activity Bar

    @ViewBuilder
    private var floatingLiquidGlassBar: some View {
        let preparing = model.launchCoordinator.activePreparingSessions
        let runningIDs = model.launchCoordinator.runningInstanceIDs
        let bgTasks = model.backgroundTasks
        let canUndo = model.instanceStore.canUndoTrash

        if !preparing.isEmpty || !runningIDs.isEmpty || !bgTasks.isEmpty || canUndo {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 10) {
                    if let bg = bgTasks.first {
                        HStack(spacing: 8) {
                            if let p = bg.progress {
                                ProgressView(value: p).frame(width: 80)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                            Text(bg.title)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            if !bg.detail.isEmpty {
                                Text(bg.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .adaptiveGlass(.regular, in: Capsule())
                        .glassEffectID("bg-task-pill", in: glassNamespace)
                    }

                    if !runningIDs.isEmpty {
                        Button {
                            if let firstID = runningIDs.first {
                                openWindow(id: "console", value: firstID)
                            }
                        } label: {
                            Label("\(runningIDs.count) Running", systemImage: "play.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        .adaptiveGlass(.regular.tint(.green.opacity(0.2)).interactive(), in: Capsule())
                        .glassEffectID("running-pill", in: glassNamespace)
                    }

                    if canUndo {
                        Button {
                            _ = try? model.instanceStore.undoLastTrash()
                        } label: {
                            Label("Undo Trash", systemImage: "arrow.uturn.backward")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        .adaptiveGlass(.regular.interactive(), in: Capsule())
                        .glassEffectID("undo-pill", in: glassNamespace)
                    }
                }
            }
            .padding(.bottom, 16)
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: runningIDs.count)
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: preparing.count)
        }
    }

    private func openWorkspace(for instanceID: String) {
        if let onOpenInstanceWorkspace {
            onOpenInstanceWorkspace(instanceID)
        } else {
            openWindow(id: "instance", value: instanceID)
        }
    }

    private func exportInstance(_ inst: MinecraftInstance) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(inst.name).zip"
        if panel.runModal() == .OK, let url = panel.url {
            try? ArchiveImportService.exportPrismInstanceZip(instance: inst, to: url)
        }
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    let ext = url.pathExtension.lowercased()
                    if ext == "mrpack" || ext == "zip" {
                        Task { @MainActor in
                            model.pendingImportURL = url
                        }
                    }
                }
                return true
            }
        }
        return false
    }
}

/// Clean macOS Finder-style icon tile with zero selection font-weight shift and zero decorative chrome.
private struct InstanceIconTile: View {
    let instance: MinecraftInstance
    let iconsDir: URL
    let runState: InstanceRunState
    let isSelected: Bool
    let onQuickPlay: () -> Void
    @State private var isHovering = false

    private var isRunning: Bool {
        if case .running = runState { return true }
        return false
    }

    private var showVersionInSubtitle: Bool {
        let ver = instance.minecraftVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ver.isEmpty else { return false }
        return instance.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(ver) != .orderedSame
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                InstanceArtworkView(
                    iconKey: instance.iconKey,
                    loader: instance.modLoader,
                    iconsDir: iconsDir,
                    size: 64
                )

                if isRunning {
                    Circle()
                        .fill(.green)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                        .offset(x: 3, y: 3)
                } else if isHovering {
                    Button(action: onQuickPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Color.accentColor, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .offset(x: 5, y: 5)
                    .help("Launch \(instance.name)")
                }
            }
            .padding(.top, 4)

            VStack(spacing: 2) {
                Text(instance.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.primary)

                HStack(spacing: 5) {
                    if showVersionInSubtitle {
                        Text(instance.minecraftVersion)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if instance.modLoader != .vanilla || !showVersionInSubtitle {
                        Text(instance.modLoader.displayName)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : (isHovering ? Color.primary.opacity(0.05) : Color.clear))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(instance.name), Minecraft \(instance.minecraftVersion), \(instance.modLoader.displayName)")
    }
}

private struct InstanceIconPickerPopover: View {
    let iconsDir: URL
    let currentKey: String
    let onSelect: (String) -> Void

    private var available: [(key: String, isCustom: Bool)] {
        IconCatalog.shared.allAvailableKeys(iconsDir: iconsDir)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose Icon")
                .font(.headline)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52, maximum: 60), spacing: 10)], spacing: 10) {
                    ForEach(available, id: \.key) { item in
                        Button {
                            onSelect(item.key)
                        } label: {
                            VStack(spacing: 4) {
                                InstanceArtworkView(iconKey: item.key, loader: .vanilla, iconsDir: iconsDir, size: 40)
                                Text(item.key)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(4)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(currentKey == item.key ? Color.accentColor.opacity(0.2) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 340, height: 320)
    }
}

private struct InspectorActionRow: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(title)
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

public struct QuickProfileSwitcherSheet: View {
    @Bindable public var model: PrismAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var selectedID: String?
    public var onPick: (MinecraftInstance, Bool) -> Void

    public init(model: PrismAppModel, onPick: @escaping (MinecraftInstance, Bool) -> Void) {
        self.model = model
        self.onPick = onPick
    }

    private var matches: [MinecraftInstance] {
        let all = model.instanceStore.instances.sorted {
            ($0.lastLaunchTime ?? .distantPast) > ($1.lastLaunchTime ?? .distantPast)
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(q)
            || $0.minecraftVersion.localizedCaseInsensitiveContains(q)
            || $0.modLoader.displayName.localizedCaseInsensitiveContains(q)
            || ($0.group?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                TextField("Jump to instance…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .onSubmit {
                        if let target = matches.first(where: { $0.id == selectedID }) ?? matches.first {
                            onPick(target, false)
                            dismiss()
                        }
                    }
                Button("Close") { dismiss() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            .padding(16)

            Divider()

            if matches.isEmpty {
                ContentUnavailableView("No Matching Instances", systemImage: "magnifyingglass")
                    .frame(height: 260)
            } else {
                List(matches, selection: $selectedID) { inst in
                    HStack(spacing: 12) {
                        InstanceArtworkView(iconKey: inst.iconKey, loader: inst.modLoader, iconsDir: model.paths.iconsDir, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(inst.name)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                Text(inst.minecraftVersion)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if inst.modLoader != .vanilla {
                                    Text(inst.modLoader.displayName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if let grp = inst.group {
                                    Text(grp)
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        Spacer()
                        Button {
                            onPick(inst, true)
                            dismiss()
                        } label: {
                            Label("Play", systemImage: "play.fill")
                        }
                        .buttonStyle(.glass)
                        .fixedSize()
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onPick(inst, false)
                        dismiss()
                    }
                    .tag(inst.id)
                }
                .frame(height: 300)
            }
        }
        .frame(width: 540)
        .onAppear { selectedID = matches.first?.id }
    }
}

public struct QuickAccountsSheet: View {
    @Bindable public var model: PrismAppModel
    @Environment(\.dismiss) private var dismiss

    public init(model: PrismAppModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            AccountsManagerView(model: model)
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.glass)
            }
            .padding(12)
        }
        .frame(width: 760, height: 520)
    }
}
