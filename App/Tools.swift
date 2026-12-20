import SwiftUI
import MicaBackend
import MicaCore

struct Tools: View {
    @ObservedObject var model: SettingsModel
    @State private var templateName = ""
    @State private var suffix = ""
    @State private var baseName = ""
    @State private var contents = ""
    @State private var entryName: String?
    @State private var editor = ""
    @State private var archive: URL?
    @State private var entries = [String]()
    @State private var canEdit = false
    @State private var original: Data?
    @State private var openedTask: UUID?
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
                HStack {
                    Action(.menuSettings, "chevron.forward") { model.go(.menu) }
                    Spacer()
                    if model.canUndoFolder {
                        Action(.undoFolder) { model.restoreFolder() }
                    }
                }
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
                    Text(folder.directory.lastPathComponent).lineLimit(2).truncationMode(.middle)
                    Text(status.text).foregroundStyle(Palette.muted).font(.system(size: 12))
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.padding(12).background(selected ? Palette.selected : Color.clear,
                                      in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).focused($focusedFolder, equals: folder.id)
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
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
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
        case .failed(_, let error):
            Text(SettingsModel.message(error).text).foregroundStyle(Palette.warning)
        case .finished(let taskID, let result):
            if result.cancelled { Text(Words.cancelled.text) }
            else if !result.failures.isEmpty { Text(Words.someFailed.format(result.failures.count)) }
            else { Text(Words.finished.text) }
            if let url = result.archiveURL, !result.entries.isEmpty {
                Text(url.lastPathComponent).onChange(of: taskID, initial: true) { _, token in
                    guard openedTask != token else { return }
                    openedTask = token
                    entryName = nil
                    original = nil
                    editor = ""
                    canEdit = false
                    archive = url
                    entries = result.entries
                }
            }
        case nil:
            if model.state.moves.isEmpty { Text(Words.unavailable.text) }
        }
        if !model.state.moves.isEmpty {
            if !model.activeTools { Action(.tools) { model.go(.click) } }
            Panel {
                ForEach(model.state.moves) { move in
                    let source = model.displayPath(move.source)
                    let destination = model.displayPath(move.destination)
                    Row(Words.movedItems.format(move.count, source), destination) {
                        Action(.undoMove) { model.perform { _ = try await model.backend.performFile(.undoMove(move.id)) } }
                            .disabled(!model.activeTools || model.saving)
                            .accessibilityLabel(Words.undoNamedMove.format(source))
                            .accessibilityValue(destination)
                    }
                }
            }
        }
        if let archive, model.activeTools {
            Panel {
                Row(Words.archive.text, archive.lastPathComponent) {
                    Picker(Words.entry.text, selection: $entryName) {
                        Text(Words.entry.text).tag(nil as String?)
                        ForEach(entries, id: \.self) { name in Text(name).tag(Optional(name)) }
                    }.frame(maxWidth: 240).onChange(of: entryName) { _, _ in canEdit = false }
                }
                if let name = entryName {
                    Action(.readEntry) {
                        model.perform {
                            let result = try await model.backend.performFile(.readEntry(archive, name))
                            guard self.archive == archive, entryName == name, let data = result.contents,
                                  let text = String(data: data, encoding: .utf8) else {
                                canEdit = false
                                model.problem = .invalidText
                                return
                            }
                            editor = text
                            original = data
                            canEdit = true
                        }
                    }
                    if canEdit, let original {
                        TextEditor(text: $editor).frame(minHeight: 160).accessibilityLabel(Words.entryText.text)
                        Row(Words.replaceHint.text) {
                            Action(.replace) {
                                let bytes = Data(editor.utf8)
                                model.perform {
                                    guard self.archive == archive, entryName == name else { throw BackendError.staleOperation }
                                    _ = try await model.backend.performFile(.replaceEntry(archive, name, bytes,
                                                                                       backup: true, expected: original))
                                    canEdit = false
                                }
                            }
                        }
                    }
                }
            }.disabled(model.saving)
        }
    }
}
