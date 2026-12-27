import AppKit
import SwiftUI
import MicaCore
import MicaBackend

private extension SettingUndo {
    var label: String {
        let title: String
        switch target {
        case .module(let module): title = module.name.text
        case .feature(let feature): title = feature.name.text
        case .login: title = Words.login.text
        case .autoQuitList: title = Words.autoQuit.text + " " + Words.list.text
        case .managedApps: title = Words.badges.text + " " + Words.managed.text
        case .focus: title = Words.badges.text + " " + Words.focus.text
        case .shortcut(let feature): title = feature.name.text + " " + Words.shortcuts.text
        case .output: title = Words.output.text
        case .folders: title = Words.finderTools.text + " " + Words.folderAccess.text
        case .menu: title = Words.finderTools.text + " " + Words.menuSettings.text
        }
        return (isRedo ? Words.redoSetting : Words.undoSetting).format(title)
    }
}

struct Modules: View {
    @ObservedObject var model: SettingsModel

    @ViewBuilder var body: some View {
        switch model.page {
        case .general: general
        case .permissions: permissions
        case .shortcuts:
            PageTitle(.shortcuts)
            Panel {
                ShortcutRow(model: model, feature: .finderCut)
                Divider()
                ShortcutRow(model: model, feature: .screenshots)
            }
        case .wheel: wheel
        case .autoQuit: autoQuit
        case .badges: badges
        case .recovery: recovery
        case .click: click
        case .folders, .choose, .task, .menu: Tools(model: model)
        case .screenshots: Screenshots(model: model)
        case .home: EmptyView()
        }
        if let undo = model.state.settingUndo, model.page != .task {
            if let folder = model.removedFolder {
                let verb = undo.isRedo ? Words.redoNamedFolder : Words.undoNamedFolder
                Action(title: verb.format(folder.title)) { model.send(.undo(undo.id)) }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(verb.format(model.displayPath(folder.directory)))
            } else {
                Action(title: undo.label) { model.send(.undo(undo.id)) }
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var loginStatus: Words {
        switch model.state.login {
        case .disabled: .notRegistered
        case .registered: .registered
        case .requiresApproval: .approval
        case .unknown: .unknown
        case .unavailable: .unavailable
        }
    }

    private var general: some View {
        Group {
            PageTitle(.general)
            heading(.startup)
            Panel {
                Row(Words.login.text, Words.loginHint.text) {
                    Text(loginStatus.text).foregroundStyle(Palette.muted)
                    if model.prefs.launchAtLogin && model.state.login != .registered {
                        Action(.retry) { model.change(.login(true)) }
                    }
                    Toggle(Words.login.text, isOn: Binding(get: { model.prefs.launchAtLogin },
                        set: { model.change(.login($0)) })).labelsHidden().toggleStyle(.switch)
                }
            }
            heading(.preferences)
            Panel {
                ForEach(MicaModuleID.allCases, id: \.self) { id in
                    if id != .ctrlWheel { Divider() }
                    Row(id.name.text) { Action(id.details.1, "chevron.forward") { model.go(id.details.2) } }
                }
                Divider()
                Row(Words.access.text) { Action(.checkAccess, "chevron.forward") { model.go(.permissions) } }
                Divider()
                Row(Words.shortcuts.text) { Action(.changeShortcut, "chevron.forward") { model.go(.shortcuts) } }
            }
            Action(.quit) { NSApp.terminate(nil) }
        }
    }

    private func heading(_ key: Words) -> some View {
        Text(key.text).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    private var relevant: [MicaFeatureID] {
        MicaModuleID.allCases.filter { $0 != .clickMate && model.prefs.modules[$0] }.map { .module($0) }
            + ClickMateFeatureID.allCases.filter {
                model.prefs.modules.clickMate && model.prefs.clickMate.features[$0]
            }.map { .clickMate($0) }
    }

    private func reason(_ feature: MicaFeatureID, _ need: MicaSetupRequirement) -> Words {
        switch need {
        case .fullDiskAccess: .diskHint
        case .screenRecording: .screenHint
        case .folderAccess: .folderHint
        case .finderExtension: .extensionHint
        case .accessibility:
            switch feature {
            case .module(.autoQuit): .quitHint
            case .module(.ctrlWheel): .wheelHint
            default: .cutHint
            }
        }
    }

    private var permissions: some View {
        Group {
            PageTitle(.access)
            if model.recordingConfirmed {
                Text(Words.recordingReady.text).foregroundStyle(Palette.success)
            }
            if relevant.isEmpty { Text(Words.noChecks.text) }
            else { Text(Words.impact.text).foregroundStyle(Palette.muted) }
            ForEach(relevant, id: \.self) { feature in
                heading(feature.displayName)
                Panel {
                    ForEach(MicaSetupRequirement.allCases.filter { feature.requiredSetup.contains($0) }, id: \.self) { need in
                        let missing = model.needs(feature).contains(need)
                        let checked = model.state.checked.status(for: need)
                        let lost = checked == .missing && model.previousGrants.contains(need)
                        Row(need.label.text, reason(feature, need).text) {
                            if missing {
                                Text((lost ? Words.lostAccess : Words.needsSetup).text).foregroundStyle(Palette.warning)
                                Action(need == .folderAccess ? .folders : .openSettings) { model.guide(need) }
                                    .accessibilityLabel(need == .folderAccess ? Words.folders.text
                                        : Words.setupAction.format(feature.displayName.text, need.label.text))
                            } else {
                                Text((checked == .satisfied ? Words.allowed : Words.unknown).text)
                            }
                        }
                    }
                }
            }
            Action(.recheck) { model.refresh() }
        }
    }

    @ViewBuilder private func setup(_ id: MicaModuleID) -> some View {
        if !model.prefs.modules[id] {
            Row(Words.turnOn.format(id.name.text)) {
                Action(.enabled) { model.change(.module(id,true)) }
            }
        } else {
            FeatureGuidance(model: model, feature: .module(id))
        }
    }

    private var wheel: some View {
        Group {
            PageTitle(.wheel)
            setup(.ctrlWheel)
            heading(.control)
            Panel {
                Row(Words.edge.text) { Text(Words.zoomHint.text) }
                Divider()
                Row(Words.acrobat.text) { Text(Words.zoomHint.text) }
                Divider()
                Row(Words.otherApps.text) { Text(Words.scroll.text).foregroundStyle(Palette.muted) }
            }
        }
    }

    private var autoQuit: some View {
        Group {
            PageTitle(.autoQuit)
            setup(.autoQuit)
            heading(.lastWindow)
            Panel {
                Row(Words.autoRule.text, Words.autoHint.text) {}
            }
            heading(.list)
            Panel {
                if model.prefs.autoQuit.allowlist.isEmpty {
                    Row(Words.emptyApps.text, Words.emptyHint.text) {}
                }
                ForEach(model.prefs.autoQuit.allowlist.sorted(), id: \.self) { id in
                    let excluded = model.prefs.autoQuit.excluded.contains(id)
                    let info = model.appInfo(id)
                    HStack(spacing: 12) {
                        if let icon = info.1 {
                            Image(nsImage: icon).resizable().frame(width: 32,height: 32).accessibilityHidden(true)
                        }
                        Row(info.0, (excluded ? Words.excluded : Words.watch).text) {
                            Action(excluded ? .resume : .exclude) { model.change(.exclude(id, !excluded)) }
                                .accessibilityLabel((excluded ? Words.resumeApp : Words.excludeApp).format(info.0))
                            Action(.remove) { model.change(.remove(id)) }
                                .accessibilityLabel(Words.removeItem.format(info.0))
                        }
                    }
                    Divider()
                }
                Action(.addApp, "plus") {
                    model.pickApp { id, _ in model.change(.add(id)) }
                }.padding(.vertical, 10)
            }
        }
    }

    private func updateBadges(_ change: (inout NoBadgeConfiguration) -> Void) {
        var config = model.prefs.noBadge
        change(&config)
        model.change(.badges(config))
    }

    private var modes: [NoBadgeFocusSelection] {
        var result = model.state.badgeStatus.modes
        for mode in model.prefs.noBadge.selectedFocuses where !result.contains(where: { $0.identifier == mode.identifier }) {
            result.append(mode)
        }
        if result.isEmpty && model.state.running.contains(.module(.noBadge)) {
            result.append(.init(identifier: "doNotDisturb", displayName: Words.doNotDisturb.text))
        }
        return result
    }

    private var badges: some View {
        Group {
            PageTitle(.badges)
            setup(.noBadge)
            Text(Words.badgeRule.text).foregroundStyle(Palette.muted)
            heading(.managed)
            Panel {
                if model.prefs.noBadge.managedApplications.isEmpty {
                    Row(Words.emptyApps.text) {}
                }
                ForEach(model.prefs.noBadge.managedApplications, id: \.bundleIdentifier) { app in
                    let title = app.displayName ?? model.appInfo(app.bundleIdentifier).0
                    Row(title) {
                        Action(.remove) {
                            updateBadges { $0.managedApplications.removeAll { $0.bundleIdentifier == app.bundleIdentifier } }
                        }.accessibilityLabel(Words.removeItem.format(title))
                    }
                    Divider()
                }
                Action(.addApp, "plus") {
                    model.pickApp { id, label in
                        updateBadges {
                            guard !$0.managedApplications.contains(where: { $0.bundleIdentifier == id }) else { return }
                            $0.managedApplications.append(.init(bundleIdentifier: id, displayName: label))
                        }
                    }
                }.padding(.vertical, 10)
            }
            heading(.focus)
            Panel {
                if modes.isEmpty { Row(Words.noFocus.text) {} }
                ForEach(modes, id: \.identifier) { mode in
                    let name = mode.displayName ?? mode.identifier
                    Row(name, model.state.badgeStatus.active?.contains(mode.identifier) == true ? Words.focusOn.text : nil) {
                        Toggle(name, isOn: Binding(get: {
                            model.prefs.noBadge.selectedFocuses.contains { $0.identifier == mode.identifier }
                        }, set: { selected in
                            updateBadges {
                                $0.selectedFocuses.removeAll { $0.identifier == mode.identifier }
                                if selected { $0.selectedFocuses.append(mode) }
                            }
                        })).labelsHidden()
                    }
                }
            }
            Action(.showRestore, "chevron.forward") { model.go(.recovery) }
        }
    }

    private var recovery: some View {
        Group {
            PageTitle(.restorePage)
            Panel {
                if model.state.recoveryPending {
                    Row(Words.pendingRestore.text, Words.restoreHint.text) {
                        Action(.openSettings) { model.guide(.fullDiskAccess) }
                            .accessibilityLabel(Words.setupAction.format(Words.badges.text, Words.disk.text))
                        Action(.restore) { model.send(.restoreBadges) }
                    }
                } else {
                    let count = model.state.badgeStatus.hidden
                    Row(count == 0 ? Words.noHidden.text : Words.hidden.format(count)) {}
                }
                ForEach(model.prefs.noBadge.selectedFocuses, id: \.identifier) { focus in
                    Divider()
                    Row(focus.displayName ?? focus.identifier) {
                        if let active = model.state.badgeStatus.active, active.contains(focus.identifier) {
                            Text(Words.focusOn.text)
                        }
                    }
                }
            }
            Action(.recheck) { model.refresh() }
        }
    }

    private var click: some View {
        Group {
            PageTitle(.click)
            setup(.clickMate)
            heading(.finder)
            Panel {
                feature(.finderTools, .folderHint)
                if model.enabledTools {
                    HStack {
                        Action(.folders, "chevron.forward") { model.go(model.folderPage) }
                        Action(.menuSettings, "chevron.forward") { model.go(.menu) }
                    }.padding(.bottom, 12)
                }
                Divider()
                feature(.finderCut, .cutDetail)
            }
            heading(.otherTools)
            Panel {
                feature(.screenshots, .screenHint)
                Divider()
                HStack {
                    Action(.shotSettings, "chevron.forward") { model.go(.screenshots) }
                    Action(.shortcuts, "chevron.forward") { model.go(.shortcuts) }
                }.padding(.vertical, 10)
            }
        }
    }

    private func feature(_ id: ClickMateFeatureID, _ description: Words) -> some View {
        let active = model.state.activeFeatures.contains(id)
        let requested = model.prefs.clickMate.features[id]
        return VStack(alignment: .leading) {
            Row(id.name.text, description.text) {
                Text((active ? Words.on : (requested ? Words.inactive : Words.off)).text)
                Toggle(id.name.text, isOn: Binding(get: { model.prefs.clickMate.features[id] },
                    set: { model.change(.feature(id, $0)) })).labelsHidden().toggleStyle(.switch)
                    .disabled(!model.prefs.modules.clickMate)
            }
            FeatureGuidance(model: model, feature: .clickMate(id))
        }
    }
}

struct FeatureGuidance: View {
    @ObservedObject var model: SettingsModel
    let feature: MicaFeatureID

    var body: some View {
        if let error = model.state.failures[feature] {
            Row(SettingsModel.message(error).text) {
                if error == .shortcutConflict {
                    Action(.changeShortcut) { model.go(.shortcuts) }
                } else { Action(.recheck) { model.refresh() } }
            }.foregroundStyle(Palette.warning)
        }
        ForEach(model.needs(feature), id: \.self) { requirement in
            Row(Words.missing.format(requirement.label.text)) {
                Action(requirement == .folderAccess ? .choose : .openSettings) { model.guide(requirement) }
                    .accessibilityLabel(requirement == .folderAccess ? Words.choose.text
                        : Words.setupAction.format(feature.displayName.text, requirement.label.text))
            }.foregroundStyle(Palette.warning)
        }
    }
}

struct ShortcutRow: View {
    @ObservedObject var model: SettingsModel
    let feature: ClickMateFeatureID
    private var choices: [ClickMateKeyboardShortcut] {
        [.finderCutDefault, .screenshotDefault,
         .init(keyCode: 26, modifiers: [.command,.shift]),
         .init(keyCode: 28, modifiers: [.command,.shift]),
         .init(keyCode: 7, modifiers: [.option,.command])]
    }

    var body: some View {
        let value = feature == .finderCut ? model.prefs.clickMate.finderCutShortcut : model.prefs.clickMate.screenshotShortcut
        let conflict = model.state.failures[.clickMate(feature)] == .shortcutConflict
        Row(feature.name.text, conflict ? Words.conflict.text : nil) {
            Picker(Words.shortcut.text, selection: Binding(get: { value }, set: { model.change(.shortcut(feature, $0)) })) {
                if !choices.contains(value) {
                    Text(MicaBackend.shortcutLabel(value)).tag(value)
                }
                ForEach(choices.indices, id: \.self) { index in
                    Text(MicaBackend.shortcutLabel(choices[index])).tag(choices[index])
                }
            }.labelsHidden().frame(width: 132).disabled(feature == .screenshots && model.state.capture.isInProgress)
        }
    }
}
