import AppKit
import SwiftUI
import MicaBackend
import MicaCore

enum Palette {
    static func tone(_ day: Int, _ night: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let n = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
                           blue: CGFloat(n & 255) / 255, alpha: 1)
        })
    }
    static let surface = tone(0xf5f5f7, 0x191f28)
    static let panel = tone(0xffffff, 0x252e3a)
    static let ink = tone(0x172435, 0xedf4fc)
    static let muted = tone(0x526175, 0xbec8da)
    static let line = tone(0xd8dfe7, 0x495668)
    static let action = tone(0x075fc6, 0x9dcaff)
    static let warning = tone(0x9b450d, 0xffc28b)
    static let success = tone(0x116950, 0x74dfc3)
    static let selected = tone(0xe5efff, 0x314965)
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
    }
}

struct Row<Actions: View>: View {
    let title: String
    let note: String?
    @ViewBuilder let actions: () -> Actions
    init(_ title: String, _ note: String? = nil, @ViewBuilder actions: @escaping () -> Actions) {
        self.title = title
        self.note = note
        self.actions = actions
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { labels.frame(minWidth: 160); Spacer(minLength: 4); actions() }
            VStack(alignment: .leading, spacing: 8) { labels; HStack { actions() } }
        }.padding(.vertical, 14)
    }
    var labels: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 15, weight: .medium))
            if let note { Text(note).foregroundStyle(Palette.muted).lineSpacing(2) }
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Action: View {
    let title: String
    let symbol: String?
    let run: () -> Void
    init(_ word: Words, _ symbol: String? = nil, _ run: @escaping () -> Void) {
        self.init(title: word.text, symbol, run)
    }
    init(title: String, _ symbol: String? = nil, _ run: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.run = run
    }
    var body: some View {
        Button(action: run) {
            HStack(spacing: 5) {
                Text(title)
                if let symbol { Image(systemName: symbol).font(.system(size: 10)).accessibilityHidden(true) }
            }.foregroundStyle(Palette.action).frame(minHeight: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

extension MicaModuleID {
    var name: Words {
        switch self {
        case .ctrlWheel: .wheel
        case .autoQuit: .autoQuit
        case .noBadge: .badges
        case .clickMate: .click
        }
    }
    var details: (Words, Words, Page, String, Int) {
        switch self {
        case .ctrlWheel: (.wheelDetail, .zoom, .wheel, "computermouse", 0x4faefa)
        case .autoQuit: (.quitDetail, .list, .autoQuit, "macwindow", 0x989da9)
        case .noBadge: (.badgeDetail, .scope, .badges, "bell.slash", 0xa986ff)
        case .clickMate: (.clickDetail, .tools, .click, "folder", 0x37bfb9)
        }
    }
}

extension ClickMateFeatureID {
    var name: Words {
        switch self {
        case .finderTools: .finderTools
        case .finderCut: .cut
        case .screenshots: .screenshots
        }
    }
}

extension MicaFeatureID {
    var displayName: Words {
        switch self {
        case .module(let id): id.name
        case .clickMate(let id): id.name
        }
    }
}

extension SettingsModel {
    func needs(_ feature: MicaFeatureID) -> [MicaSetupRequirement] {
        MicaSetupRequirement.allCases.filter { state.missing[feature]?.contains($0) == true }
    }

    func status(_ id: MicaModuleID) -> Words {
        if id == .noBadge && state.recoveryPending { return .pendingRestore }
        guard prefs.modules[id] else { return .off }
        if id == .clickMate {
            switch state.clickMate {
            case .disabled: return .off
            case .empty: return .noFeatures
            case .partial: return .partial
            case .blocked: return .inactive
            case .active: return directoryIssue == nil ? .on : .partial
            }
        }
        guard state.running.contains(.module(id)) else { return .inactive }
        if id == .autoQuit && prefs.autoQuit.monitored.isEmpty { return .emptyScope }
        if id == .noBadge && (prefs.noBadge.selectedFocuses.isEmpty || prefs.noBadge.managedApplications.isEmpty) {
            return .noSelection
        }
        return .on
    }

    var directoryIssue: Words? {
        guard enabledTools else { return nil }
        if folders.isEmpty { return .folderEmpty }
        if diagnostics.values.contains(where: { !$0.readable }) { return .folderIssues }
        if diagnostics.values.contains(where: { !$0.writable }) { return .limited }
        if state.finderCoverage == nil { return .waitFinder }
        if diagnostics.values.contains(where: { !$0.monitored }) { return .folderIssues }
        return nil
    }

    func attention(_ id: MicaModuleID) -> Bool {
        let result = status(id)
        return result != .on && result != .off
    }
}

struct Settings: View {
    @ObservedObject var model: SettingsModel
    @FocusState private var focused: MicaModuleID?
    @State private var returnTo: MicaModuleID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { area in
            VStack(spacing: 0) {
                header
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !model.state.started && model.state.lastError == nil {
                            ProgressView(Words.loading.text)
                        } else {
                            feedback
                            if model.state.started {
                                if model.page == .home { overview }
                                else { Modules(model: model) }
                            }
                        }
                    }
                    .frame(maxWidth: 840, alignment: .leading)
                    .padding(.horizontal, area.size.width < 760 ? 24 : 56)
                    .padding(.vertical, area.size.height < 570 ? 16 : 24)
                    .frame(maxWidth: .infinity)
                }.id(model.page)
                    .disabled(model.saving && model.page != .task)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Palette.ink)
        .background(Palette.surface)
        .tint(Palette.action)
        .transaction { if reduceMotion { $0.disablesAnimations = true } }
        .onExitCommand { model.escape() }
        .onChange(of: model.page) { _, new in
            if new == .home { restoreFocus() }
        }
        .onChange(of: problemRows) { _, _ in
            if model.page == .home, focused != nil { restoreFocus() }
        }
    }

    private func restoreFocus() {
        let target = focused ?? returnTo
        Task { @MainActor in
            await Task.yield()
            focused = target
        }
    }

    private var header: some View {
        ZStack {
            HStack(spacing: 8) {
                if let url = Bundle.main.url(forResource: "compact", withExtension: "svg"),
                   let image = NSImage(contentsOf: url) {
                    Image(nsImage: image).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                }
                Text(Words.app.text).font(.system(size: 14, weight: .medium))
            }.allowsHitTesting(false)
            HStack {
                if model.page != .home {
                    Action(model.path.count == 1 ? .overview : .back, "chevron.backward") { model.back() }
                        .padding(.leading, 84)
                }
                Spacer()
                if model.saving {
                    ProgressView((model.page == .task ? Words.processing : Words.saving).text).controlSize(.small)
                }
                if model.page != .task, model.state.file != nil || !model.state.moves.isEmpty || !model.archives.isEmpty {
                    Action(.task) { model.go(.task) }
                }
                if model.state.started, model.page != .general {
                    Action(.general, "slider.horizontal.3") { model.go(.general) }
                }
            }.padding(.horizontal, 20).disabled(model.saving)
        }.frame(height: 49)
    }

    @ViewBuilder private var feedback: some View {
        if let issue = model.state.preferenceIssue {
            let message: Words = switch issue {
            case .staleOperation: .preferencesChanged
            case .newerSchema: .future
            default: .reloadFailed
            }
            HStack {
                Text(message.text).foregroundStyle(Palette.warning)
                Spacer()
                Action(.reloadSettings) { model.send(.reloadPreferences) }
                    .disabled(!model.state.canReloadPreferences)
            }
        } else if let message = model.problem ?? model.state.lastError.map(SettingsModel.message) {
            HStack {
                Text(message.text).foregroundStyle(Palette.warning)
                Spacer()
                if model.problem == nil, let id = model.state.retryID {
                    Action(.retry) { model.send(.retry(id)) }
                } else {
                    Action(.recheck) { model.problem = nil; model.refresh() }
                }
            }.accessibilityElement(children: .contain)
        }
    }

    private var problemRows: [MicaModuleID] {
        MicaModuleID.allCases.filter { model.attention($0) }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageTitle(.overview)
            if !problemRows.isEmpty { group(.attention, problemRows, labels: true) }
            let rest = MicaModuleID.allCases.filter { !model.attention($0) }
            if !rest.isEmpty {
                group(problemRows.isEmpty ? .modules : .others, rest, labels: problemRows.isEmpty)
            }
        }
    }

    private func group(_ name: Words, _ ids: [MicaModuleID], labels: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Text(name.text).font(.system(size: 14, weight: .semibold))
                Spacer()
                if labels {
                    Text(Words.actual.text).frame(width: 104, alignment: .trailing)
                    Text(Words.config.text).frame(width: 116, alignment: .trailing)
                    Text(Words.enabled.text).frame(width: 46, alignment: .trailing)
                }
            }.font(.system(size: 12)).foregroundStyle(Palette.muted).padding(.leading, 4).padding(.trailing, 18)
            Panel {
                ForEach(ids, id: \.self) { id in
                    if id != ids.first { Divider() }
                    moduleRow(id).id(id)
                }
            }
        }
    }

    private func moduleRow(_ id: MicaModuleID) -> some View {
        let (hint, action, page, symbol, color) = id.details
        let need = model.needs(.module(id)).first
        let recovery = id == .noBadge && model.state.recoveryPending
        let directory = id == .clickMate && model.directoryIssue != nil && model.folderPage == .folders
        let current = model.status(id)
        let reason = model.state.failures[.module(id)].map(SettingsModel.message)
        let sub = need.map { Words.missing.format($0.label.text) }
            ?? reason?.text ?? (id == .clickMate ? model.directoryIssue?.text : nil) ?? hint.text
        let link: Words = recovery ? .showRestore : (need != nil ? .openSettings : (directory ? .folders : action))
        let label = need.flatMap { link == .openSettings ? Words.setupAction.format(id.name.text, $0.label.text) : nil }
        return HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 19)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Palette.tone(color, color), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(id.name.text).font(.system(size: 15, weight: .medium))
                Text(sub).foregroundStyle(Palette.muted)
                if need == .fullDiskAccess { Text(Words.diskHint.text).font(.system(size: 12)).foregroundStyle(Palette.muted) }
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Text(current.text).foregroundStyle(model.attention(id) ? Palette.warning :
                (current == .on ? Palette.success : Palette.muted))
                .fixedSize(horizontal: false, vertical: true).frame(width: 104, alignment: .trailing)
            Action(link, need == nil ? "chevron.forward" : "arrow.up.right") {
                returnTo = id
                if recovery { model.go(.recovery) }
                else if let need { model.guide(need) }
                else { model.go(directory ? .folders : page) }
            }
            .accessibilityLabel(label ?? link.text)
            .frame(width: 116, alignment: .trailing)
            Toggle(Words.enable.format(id.name.text), isOn: Binding(
                get: { model.prefs.modules[id] },
                set: { returnTo = id; model.change(.module(id, $0)) }))
                .toggleStyle(.switch).labelsHidden().focused($focused, equals: id)
                .accessibilityIdentifier(id.rawValue)
                .frame(width: 46, alignment: .trailing)
        }.padding(.vertical, 10).frame(minHeight: 88)
    }
}

struct PageTitle: View {
    let key: Words
    init(_ key: Words) { self.key = key }
    var body: some View {
        Text(key.text).font(.system(size: 24, weight: .semibold))
            .frame(minHeight: 32).accessibilityAddTraits(.isHeader)
    }
}
