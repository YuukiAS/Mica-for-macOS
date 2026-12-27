import SwiftUI
import MicaBackend
import MicaCore

struct Tools: View {
    @ObservedObject var model: SettingsModel
    @State private var templateName = ""
    @State private var suffix = ""
    @State private var baseName = ""
    @State private var contents = ""
    @FocusState private var focusedFolder: UUID?

    @ViewBuilder var body: some View {
        switch model.page {
        case .choose:
            PageTitle(.choose)
            Text(Words.parent.text).lineSpacing(3)
            Panel {
                Row(Words.multi.text, Words.multiHint.text) {
                    Action(.choose) { model.chooseFolders() }
                }
            }
        case .folders: directoryPanel
        case .menu: menuSettings
        case .task: tasks
        default: EmptyView()
        }
    }

    private func folderState(_ access: DirectoryAccess?) -> Words {
        guard let access else { return .unknown }
        if let error = access.problem { return SettingsModel.message(error) }
        return access.writable ? .readWrite : .noAccess
    }

    private var directoryPanel: some View {
        Group {
            PageTitle(.finderTools)
            HStack {
                Text(Words.folderAccess.text).font(.headline)
                Spacer()
                Text(Words.finderExtension.text)
                Text(extensionStatus.text).foregroundStyle(Palette.muted)
                Action(.choose, "plus") { model.go(.choose) }.disabled(!model.enabledTools)
            }
            if !model.enabledTools {
                Action(.tools) { model.go(.click) }
            } else {
                if model.needs(.clickMate(.finderTools)).contains(.finderExtension) {
                    Action(.openSettings) { model.guide(.finderExtension) }
                        .accessibilityLabel(Words.setupAction.format(Words.finderTools.text, Words.finderExtension.text))
                }
                if model.folders.isEmpty {
                    Panel { Row(Words.folderEmpty.text, Words.parent.text) {} }
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(model.folders) { folder in
                                folderButton(folder)
                            }
                        }.frame(width: 208)
                        if let grant = model.current {
                            detail(grant, model.diagnostics[grant.id])
                        }
                    }
                }
                Action(.menuSettings, "chevron.forward") { model.go(.menu) }
            }
        }.onChange(of: model.selected) { _, value in focusedFolder = value }
    }

    private var extensionStatus: Words {
        if !model.enabledTools { return .off }
        if model.needs(.clickMate(.finderTools)).contains(.finderExtension) { return .needsSetup }
        if model.state.failures[.clickMate(.finderTools)] != nil { return .unavailable }
        return model.activeTools || model.state.missing[.clickMate(.finderTools)] != nil ? .allowed : .pending
    }

    private func folderButton(_ folder: FolderGrant) -> some View {
        let selected = model.current?.id == folder.id
        let status = folderState(model.diagnostics[folder.id])
        return Button {
            model.selected = folder.id
            model.copied = nil
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder").foregroundStyle(Palette.action).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.folderTitle(folder)).fixedSize(horizontal: false, vertical: true)
                    Text(status.text).foregroundStyle(Palette.muted).font(.system(size: 12))
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.padding(12).background(selected ? Palette.selected : Color.clear,
                                      in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).focused($focusedFolder, equals: folder.id)
            .accessibilityLabel(Words.chooseItem.format(model.displayPath(folder.directory)))
            .accessibilityValue(status.text)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(model.displayPath(folder.directory))
    }

    private func detail(_ grant: FolderGrant, _ access: DirectoryAccess?) -> some View {
        let copy = access?.readable == true && model.activeTools
        let confirmation = model.state.finderCoverage
        let monitored = access?.monitored == true && access?.readable == true
        let command = model.prefs.clickMate.finder
        let hidden = command.hidden.contains("newFile") ||
            (!command.templates.isEmpty && command.templates.allSatisfy { command.hidden.contains("template:" + $0.id) })
        let creation: Words = !copy ? .unavailable : (access?.writable != true ? .notWritable :
            (hidden ? .hiddenCommand : (monitored ? .canCreate : .pending)))
        let menu: Words = monitored ? .visible : (confirmation == nil || access?.readable != true ? .pending : .notCovered)
        return VStack(alignment: .leading, spacing: 12) {
            Panel {
                Row(grant.directory.lastPathComponent) {}
                Text(model.displayPath(grant.directory)).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .textSelection(.enabled)
                    // A retained selectable label can keep the previous directory's AX value.
                    .id(grant.directory)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
                Divider()
                capability(.contextMenu, menu)
                Divider()
                capability(.copyPath, copy ? .canCopy : .unavailable)
                Divider()
                capability(.newFile, creation)
            }
            switch access?.problem {
            case .offline: Text(Words.offlineHint.text)
            case .staleBookmark, .outsideGrant: Text(Words.renewHint.text)
            case .wrongVolume: Text(Words.wrongVolume.text)
            case .readOnly: Text(Words.readHint.text)
            default:
                if !monitored && model.activeTools { Text(Words.waitFinder.text) }
            }
            HStack {
                if copy {
                    Action(model.copied == grant.id ? .copied : .copyPath) { model.copy(grant) }
                }
                if access?.problem == .staleBookmark || access?.problem == .outsideGrant || access?.problem == .wrongVolume {
                    Action(.renew) {
                        model.chooseFolders(replacing: grant.id)
                        focusedFolder = grant.id
                    }
                } else {
                    Action(.recheck) { model.refresh() }
                }
                Spacer()
                Action(.removeFolder) { model.removeFolder(grant.id) }
                    .accessibilityLabel(Words.removeNamedFolder.format(model.displayPath(grant.directory)))
            }
        }
    }

    private func capability(_ title: Words, _ outcome: Words) -> some View {
        HStack {
            Text(title.text)
            Spacer()
            Text(outcome.text).foregroundStyle(Palette.muted)
        }.padding(.vertical, 12)
    }

    private var menuSettings: some View {
        Group {
            PageTitle(.menuSettings)
            templates
            Panel {
                Row(Words.pinned.text) {
                    Action(.addApp) {
                        model.pickApp { id, _ in
                            model.modifyFinder {
                                if !$0.pinnedBundleIDs.contains(id) { $0.pinnedBundleIDs.append(id) }
                            }
                        }
                    }
                }
                ForEach(model.prefs.clickMate.finder.pinnedBundleIDs, id: \.self) { id in
                    Divider()
                    Row(model.appInfo(id).0) {
                        Action(.remove) { model.modifyFinder { $0.pinnedBundleIDs.removeAll { $0 == id } } }
                    }
                }
            }
            Panel {
                ForEach(MicaBackend.menuCommandIDs, id: \.self) { id in
                    if let label = Words.command(id) {
                        Row(label.text) {
                            Toggle(Words.showMenu.text, isOn: Binding(
                                get: { !model.prefs.clickMate.finder.hidden.contains(id) },
                                set: { visible in
                                    model.modifyFinder {
                                        if visible { $0.hidden.remove(id) } else { $0.hidden.insert(id) }
                                    }
                                })).accessibilityLabel(Words.showCommand.format(label.text))
                            Toggle(Words.topLevel.text, isOn: Binding(
                                get: { model.prefs.clickMate.finder.topLevel.contains(id) },
                                set: { top in
                                    model.modifyFinder {
                                        $0.topLevel.removeAll { $0 == id }
                                        if top { $0.topLevel.append(id) }
                                    }
                                })).accessibilityLabel(Words.promoteCommand.format(label.text))
                        }
                        Divider()
                    }
                }
            }
        }
    }

    private var templates: some View {
        Panel {
            Row(Words.templates.text) {
                if model.prefs.clickMate.finder.templates.isEmpty {
                    Text(Words.standard.text)
                } else {
                    Action(.standard) { model.modifyFinder { $0.templates = [] } }
                }
            }
            ForEach(model.prefs.clickMate.finder.templates, id: \.id) { value in
                Divider()
                let name = value.id == "txt" && value.name == "Text File" ? Words.txt.text : value.name
                Row(name, value.suffix) {
                    Action(.remove) {
                        model.modifyFinder { $0.templates.removeAll { $0.id == value.id } }
                    }.accessibilityLabel(Words.removeItem.format(name))
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField(Words.templateName.text, text: $templateName)
                    TextField(Words.baseName.text, text: $baseName)
                    TextField(Words.suffix.text, text: $suffix)
                }
                Text(Words.body.text)
                TextEditor(text: $contents).frame(height: 72).accessibilityLabel(Words.body.text)
                Action(.addTemplate) {
                    let value = FinderTemplate(id: UUID().uuidString, name: templateName, basename: baseName,
                                               suffix: suffix, contents: contents)
                    var config = model.prefs.clickMate.finder
                    if config.templates.isEmpty { config.templates = MicaBackend.defaultTemplates }
                    config.templates.append(value)
                    let revision = model.prefs.revision
                    model.perform {
                        try await model.backend.send(.change(.finder(config, revision: revision)))
                        templateName = ""
                        baseName = ""
                        suffix = ""
                        contents = ""
                    }
                }.disabled(model.saving || templateName.isEmpty || baseName.isEmpty)
            }.padding(.bottom, 12)
        }
    }

    private func movePanel(_ move: PendingMove) -> some View {
        let source = model.displayPath(move.source), destination = model.displayPath(move.destination)
        let first = move.count > 1 ? Words.firstMoveItem.text : ""
        let label = move.isRetry ? Words.retryNamedMove.format(destination, source, move.count)
                                 : Words.undoNamedMove.format(source, destination, move.count)
        let title = move.isRetry ? Words.pendingMoveCount.format(move.count)
                                 : Words.movedItems.format(move.count, move.source.lastPathComponent)
        return Panel {
            HStack(spacing: 12) {
                Text(title).font(.headline)
                Spacer()
                Action(move.isRetry ? .retryUndo : .undoMove) {
                    model.perform { _ = try await model.backend.performFile(.undoMove(move.id)) }
                }
                .disabled(!model.activeTools || model.saving)
                .accessibilityLabel(first + label)
            }.padding(.vertical, 8)
            ForEach(move.items) { item in
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    if let issue = item.issue {
                        let message: Words = switch issue {
                        case .occupied: .moveOccupied
                        case .changed: .moveChanged
                        case .unavailable: .moveUnavailable
                        }
                        Text(message.text).foregroundStyle(Palette.warning)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow {
                            Text(Words.moveCurrent.text).foregroundStyle(Palette.muted)
                            Text(model.displayPath(item.destination)).textSelection(.enabled)
                        }
                        GridRow {
                            Text(Words.moveOriginal.text).foregroundStyle(Palette.muted)
                            Text(model.displayPath(item.source)).textSelection(.enabled)
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder private var tasks: some View {
        PageTitle(.task)
        switch model.state.file {
        case .progress(let id, let done, let total):
            Panel {
                Row(Words.processing.text, total > 0 ? Words.progress.format(done, total) : nil) {
                    if total > 0 { ProgressView(value: Double(done), total: Double(total)).frame(width: 140) }
                    Action(.cancel) { try? model.backend.cancelFile(id) }
                }
            }
        case .failed(let id, let error):
            if id != model.archiveRequest {
                Text(SettingsModel.message(error).text).foregroundStyle(Palette.warning)
            }
        case .finished(let id, let result):
            if result.cancelled { Text(Words.cancelled.text) }
            else if !result.failures.isEmpty {
                if !model.state.moves.contains(where: { $0.id == result.undoID && $0.isRetry }) {
                    Text(Words.someFailed.format(result.failures.count))
                }
            }
            else if (id != model.archiveRequest || !result.outputs.isEmpty),
                    !model.state.moves.contains(where: { $0.isRetry }) {
                Text(Words.finished.text)
            }
        case nil:
            if model.state.moves.isEmpty && model.archives.isEmpty { Text(Words.unavailable.text) }
        }
        if !model.state.moves.isEmpty {
            if !model.activeTools { Action(.tools) { model.go(.click) } }
            ForEach(model.state.moves) { move in
                movePanel(move)
            }
        }
        if model.activeTools {
            ForEach(model.archives) { archive in
                ArchivePanel(model: model, draft: archive)
            }
        } else if !model.archives.isEmpty && model.state.moves.isEmpty {
            Action(.tools) { model.go(.click) }
        }
    }
}

// Drafts are transient. Navigation and unrelated Finder messages must not
// replace the text or original bytes used for optimistic concurrency checks.
@MainActor
final class ArchiveDraft: ObservableObject, Identifiable {
    nonisolated let id = UUID()
    let url: URL
    @Published var entries: [String]
    @Published var entry: String?
    @Published var original: Data?
    @Published var editor = ""
    @Published var edited = false
    @Published var problem: Words?
    @Published var conflicted = false

    init(url: URL, entries: [String]) {
        self.url = url
        self.entries = entries
    }

    func endEditing() {
        problem = nil
        conflicted = false
        original = nil
        editor = ""
        edited = false
    }
}

private struct ArchivePanel: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var draft: ArchiveDraft
    @State private var discarding = false
    @State private var confirmingReload = false

    var body: some View {
        Panel {
            Row(Words.archive.text, model.displayPath(draft.url)) {
                Picker(Words.entry.text, selection: $draft.entry) {
                    Text(Words.entry.text).tag(nil as String?)
                    ForEach(draft.entries, id: \.self) { name in Text(name).tag(Optional(name)) }
                }.frame(maxWidth: 240).disabled(draft.original != nil)
                if draft.original == nil {
                    Action(.done) { model.archives.removeAll { $0.id == draft.id } }
                }
            }
            if let problem = draft.problem, draft.original == nil {
                Text(problem.text).foregroundStyle(Palette.warning).padding(.bottom, 6)
            }
            if let name = draft.entry {
                if let original = draft.original {
                    TextEditor(text: Binding(get: { draft.editor }, set: {
                        draft.editor = $0
                        draft.edited = true
                    })).frame(minHeight: 160, maxHeight: 192).accessibilityLabel(Words.entryText.text)
                    if confirmingReload {
                        Row(Words.confirmReloadEntry.format(name)) {
                            Action(.reloadEntry) {
                                confirmingReload = false
                                read(name)
                            }
                            Action(.cancel) { confirmingReload = false }
                        }
                    } else {
                        Row((draft.problem ?? .replaceHint).text) {
                            Action(draft.edited ? .discardDraft : .cancel) {
                                if draft.edited { discarding = true } else { draft.endEditing() }
                            }
                            .confirmationDialog(Words.confirmDiscard.format(name), isPresented: $discarding,
                                                titleVisibility: .visible) {
                                Button(Words.discardDraft.text, role: .destructive) { draft.endEditing() }
                                Button(Words.cancel.text, role: .cancel) {}
                            }
                            if draft.conflicted {
                                Action(.reloadEntry) { confirmingReload = true }
                            } else {
                                Action(.replace) { replace(name, original) }.disabled(!draft.edited)
                            }
                        }.foregroundStyle(draft.problem == nil ? Palette.ink : Palette.warning)
                    }
                } else {
                    Action(.readEntry) { read(name) }
                }
            }
        }
        .disabled(model.saving)
        .onChange(of: draft.entry) { _, _ in draft.problem = nil }
    }

    private func request(_ action: FileRequest, for name: String, apply: @escaping (FileResult) -> Void) {
        model.perform {
            guard draft.entry == name else { return }
            let id = UUID()
            model.archiveRequest = id
            do {
                let result = try await model.backend.performFile(action, id: id)
                guard draft.entry == name else { return }
                apply(result)
            } catch {
                if let failure = error as? BackendError, failure == .changedEntry || failure == .archiveChanged {
                    draft.conflicted = true
                }
                draft.problem = SettingsModel.message(error)
            }
        }
    }

    private func read(_ name: String) {
        request(.readEntry(draft.url, name), for: name) { result in
            // A failed reload must leave the editor and original observation intact.
            guard let data = result.contents, let text = String(data: data, encoding: .utf8) else {
                draft.problem = .invalidText
                return
            }
            draft.problem = nil
            draft.conflicted = false
            draft.editor = text
            draft.original = data
            draft.edited = false
        }
    }

    private func replace(_ name: String, _ original: Data) {
        let bytes = Data(draft.editor.utf8)
        request(.replaceEntry(draft.url, name, bytes, backup: true, expected: original), for: name) { _ in
            draft.endEditing()
        }
    }
}
