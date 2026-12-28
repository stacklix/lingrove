import SwiftUI

#if DEBUG
private struct DebugServerChoiceLabel: View {
    let title: String
    let subtitle: String
    let selected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 23))
                .foregroundStyle(selected ? Color(uiColor: LingroveTheme.accent) : Color(uiColor: .separator))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: title)
                    .foregroundStyle(selected ? Color(uiColor: LingroveTheme.accent) : Color.primary)
                Text(verbatim: subtitle).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct DebugAddressRow: View {
    let server: DebugServerAddress
    let selected: Bool
    let testing: Bool
    let message: String?
    let failed: Bool
    let onEdit: () -> Void
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Button(action: onSelect) {
                    DebugServerChoiceLabel(title: server.displayName, subtitle: server.url, selected: selected)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .accessibilityIdentifier("debug-address-select-\(server.id)")
                Menu {
                    Button("修改", systemImage: "square.and.pencil", action: onEdit)
                        .accessibilityIdentifier("debug-address-edit-\(server.id)")
                    Button("删除", systemImage: "trash", role: .destructive, action: onDelete)
                        .accessibilityIdentifier("debug-address-delete-\(server.id)")
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 60)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("服务器操作")
                .accessibilityIdentifier("debug-address-menu-\(server.id)")
            }
            if testing {
                HStack(spacing: 6) { ProgressView(); Text("正在测试…") }
                    .font(.footnote).padding(.leading, 37)
            } else if let message {
                Text(AppLanguage.text(message))
                    .foregroundStyle(failed ? Color.red : Color.secondary)
                    .font(.footnote).padding(.leading, 37)
                    .accessibilityIdentifier("debug-address-result-\(server.id)")
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 37 }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("删除", role: .destructive, action: onDelete)
            Button("修改", action: onEdit).tint(.blue)
        }
    }
}

struct DebugServerListView: View {
    let settings: DebugServerSettings
    let enabled: Bool
    let testingID: String?
    let messages: [String: String]
    let failedIDs: Set<String>
    let onSelect: (String) -> Void
    let onDisable: () -> Void
    let onEdit: (String) -> Void
    let onAdd: () -> Void
    let onDelete: (String) throws -> Void
    @State private var deleting: DebugServerAddress?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Button(action: onDisable) {
                    DebugServerChoiceLabel(title: AppLanguage.text("关闭调试"),
                                           subtitle: AppLanguage.text("使用宿主内置子应用"), selected: !enabled)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(!enabled ? [.isSelected] : [])
                .accessibilityIdentifier("debug-mode-off")
                ForEach(settings.addresses) { server in
                    DebugAddressRow(server: server, selected: enabled && settings.activeID == server.id,
                                    testing: testingID == server.id, message: messages[server.id],
                                    failed: failedIDs.contains(server.id), onEdit: { onEdit(server.id) },
                                    onSelect: { onSelect(server.id) }, onDelete: { deleting = server })
                }
            } header: {
                Text("调试模式")
            } footer: {
                VStack(alignment: .leading, spacing: 22) {
                    Text("选择服务器后，子应用将从该地址加载。可通过右侧的更多按钮修改或删除服务器。")
                    Label {
                        if enabled, let server = settings.activeServer {
                            Text("当前使用「\(server.displayName)」")
                        } else {
                            Text("调试已关闭，使用内置子应用")
                        }
                    } icon: {
                        Circle().frame(width: 6, height: 6)
                    }
                    .foregroundStyle(Color(uiColor: LingroveTheme.accent))
                    .accessibilityIdentifier("debug-server-current")
                }.padding(.top, 6)
            }
            .hostSettingsRowBackground()
        }
        .listStyle(.insetGrouped)
        .hostSettingsBackground()
        .navigationTitle("调试服务器")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("添加服务器", systemImage: "plus", action: onAdd)
                    .tint(.blue)
                    .accessibilityIdentifier("debug-add-address")
            }
        }
        .alert("删除服务器？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { server in
            Button("取消", role: .cancel) { deleting = nil }
            Button("删除", role: .destructive) {
                do { try onDelete(server.id) } catch { self.error = error.localizedDescription }
                deleting = nil
            }
        } message: { server in
            if enabled && settings.activeID == server.id {
                Text("将删除「\(server.displayName)」。它是当前服务器，删除后将关闭调试。")
            } else {
                Text("将删除「\(server.displayName)」。此操作无法撤销。")
            }
        }
        .alert("无法删除服务器", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button("好", role: .cancel) { error = nil } } message: {
            Text(AppLanguage.text(error ?? ""))
        }
    }
}

// Each presentation owns its initial values and draft until it is saved or dismissed.
struct DebugServerEditorSession: Identifiable {
    let id = UUID().uuidString
    let serverID: String
    let name: String
    let address: String
    let headers: [DebugServerHeader]
    var isNew = false
}

/// A row's label and empty area focus its field. Native field gestures remain
/// intact; the independent reveal button is outside the row's tap target.
private struct DebugEditorTextRow: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let identifier: String
    var secure = false
    var keyboard: UIKeyboardType = .default
    @State private var revealed = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(LocalizedStringKey(title)).font(.footnote).foregroundStyle(.secondary)
                Group {
                    if secure && !revealed {
                        SecureField(LocalizedStringKey(placeholder), text: $text)
                    } else {
                        TextField(LocalizedStringKey(placeholder), text: $text)
                    }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(keyboard).submitLabel(.done)
                .focused($focused)
                .accessibilityLabel(LocalizedStringKey(title))
                .accessibilityIdentifier(identifier)
            }
            .padding(.vertical, 12)
            .padding(.leading, 18)
            .padding(.trailing, secure ? 0 : 18)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            if secure {
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                        .font(.system(size: 18))
                }
                    .foregroundStyle(.blue)
                    .frame(width: 62, height: 76)
                    .buttonStyle(.borderless)
                    .accessibilityLabel(revealed ? Text("隐藏") : Text("显示"))
                    .accessibilityIdentifier("\(identifier)-reveal")
            }
        }
        .listRowInsets(EdgeInsets())
    }
}

struct DebugServerEditor: View {
    let session: DebugServerEditorSession
    let onSave: (String, String, [DebugServerHeader]) throws -> Void
    let onDelete: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var address: String
    @State private var headers: [DebugServerHeader]
    @State private var error: String?
    @State private var confirmingDelete = false

    init(session: DebugServerEditorSession,
         onSave: @escaping (String, String, [DebugServerHeader]) throws -> Void,
         onDelete: @escaping () throws -> Void) {
        self.session = session
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: session.name)
        _address = State(initialValue: session.address)
        _headers = State(initialValue: session.headers)
    }

    // Resolve by identity on every access; deleted rows never retain array indices.
    private func field(_ id: String, _ keyPath: WritableKeyPath<DebugServerHeader, String>) -> Binding<String> {
        Binding(get: { headers.first { $0.id == id }?[keyPath: keyPath] ?? "" }, set: { value in
            guard let index = headers.firstIndex(where: { $0.id == id }) else { return }
            headers[index][keyPath: keyPath] = value
        })
    }

    private var headerSectionTitle: some View {
        HStack { Text("HTTP Headers"); Spacer(); Text("\(headers.count) 条") }
    }

    var body: some View {
        Form {
            Section {
                DebugEditorTextRow(title: "名称", placeholder: "例如：本机开发", text: $name, identifier: "debug-server-name")
                DebugEditorTextRow(title: "服务器地址", placeholder: "http://<host>:<port>", text: $address,
                                   identifier: "debug-server-url", keyboard: .URL)
            } footer: {
                Text("填写完整地址，包含 http:// 或 https:// 和端口。")
            }
            .hostSettingsRowBackground()
            if headers.isEmpty {
                Section {
                    Text("未配置请求头").font(.footnote).foregroundStyle(.secondary)
                } header: {
                    headerSectionTitle
                }
                .hostSettingsRowBackground()
            }
            ForEach(headers) { header in
                Section {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Header \((headers.firstIndex { $0.id == header.id } ?? 0) + 1)")
                                .font(.footnote).foregroundStyle(.secondary)
                            Spacer()
                            Button(role: .destructive) { headers.removeAll { $0.id == header.id } } label: {
                                Image(systemName: "trash").font(.system(size: 18))
                            }
                                .frame(minWidth: 44, minHeight: 44)
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除 Header")
                                .accessibilityIdentifier("debug-header-delete-\(header.id)")
                        }.padding(.horizontal, 18)
                        Divider()
                        DebugEditorTextRow(title: "Header 名称", placeholder: "例如：Authorization", text: field(header.id, \.name),
                                           identifier: "debug-header-name-\(header.id)", keyboard: .asciiCapable)
                        Divider()
                        DebugEditorTextRow(title: "Header 值", placeholder: "填写 Header 值", text: field(header.id, \.value),
                                           identifier: "debug-header-value-\(header.id)", secure: true, keyboard: .asciiCapable)
                    }
                    .listRowInsets(EdgeInsets())
                } header: {
                    if header.id == headers.first?.id { headerSectionTitle }
                }
                .hostSettingsRowBackground()
            }
            Section {
                Button("添加 Header", systemImage: "plus") { headers.append(DebugServerHeader()) }
                    .foregroundStyle(.blue).accessibilityIdentifier("debug-header-add")
            } footer: {
                Text("Header 按调试地址保存在本机 Keychain，仅发送至该地址的调试资源。删除所有条目可清空配置。")
            }
            .hostSettingsRowBackground()
            if !session.isNew {
                Section {
                    Button("删除服务器", role: .destructive) { confirmingDelete = true }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("debug-server-delete")
                }.hostSettingsRowBackground()
            }
        }
        .listSectionSpacing(18)
        .hostSettingsBackground()
        .navigationTitle(session.isNew ? "添加服务器" : "修改服务器")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.tint(.blue).accessibilityIdentifier("debug-server-cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    do { try onSave(name, address, headers); dismiss() }
                    catch { self.error = error.localizedDescription }
                }.tint(.blue).accessibilityIdentifier("debug-server-save")
            }
        }
        .alert("删除服务器？", isPresented: $confirmingDelete) {
            Button("取消", role: .cancel) { }
            Button("删除", role: .destructive) {
                do { try onDelete(); dismiss() } catch { self.error = error.localizedDescription }
            }
        } message: {
            Text("删除后将移除该服务器及其 Header。若它是当前服务器，将关闭调试。")
        }
        .alert("无法保存服务器", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button("好", role: .cancel) { error = nil } } message: {
            Text(AppLanguage.text(error ?? ""))
        }
    }
}

struct ModuleDownloadStatusView: View {
    let state: ModuleDownloadState?
    var progress: Double? = nil
    var installed = false

    var body: some View {
        HStack(spacing: 5) {
            switch state {
            case .checking:
                ProgressView().controlSize(.small)
                Text("正在检查更新…")
            case .waiting:
                Text("等待下载…")
            case .downloading:
                ProgressView().controlSize(.small)
                Text("正在下载…")
                if let progress { Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
            case .succeeded:
                Label("下载成功", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Label("下载失败", systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
            case .unchanged:
                Text("已是最新版本")
            case .deferred:
                Text("暂未下载")
            case nil:
                Text(AppLanguage.text(installed ? "已下载" : "尚未下载"))
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

struct ModuleListDownloadStatusView: View {
    let record: ModuleDownloadRecord?
    let progress: Double?
    @State private var expiredRecord: ModuleDownloadRecord?

    var body: some View {
        if let record, record != expiredRecord, record.isVisible(at: Date()) {
            ModuleDownloadStatusView(state: record.state, progress: progress)
                .task(id: record) {
                    guard !record.state.isInProgress, let completedAt = record.completedAt else { return }
                    do {
                        try await Task.sleep(for: .seconds(max(0, completedAt.timeIntervalSinceNow + 5)))
                        guard !Task.isCancelled else { return }
                        expiredRecord = record
                    } catch { }
                }
        }
    }
}

struct ModuleListReloadStatusView: View {
    let record: ModuleReloadRecord?
    @State private var expiredRecord: ModuleReloadRecord?

    var body: some View {
        Group {
            if let record, record != expiredRecord, let state = record.listState(at: Date()) {
                ModuleReloadStatusView(state: state)
                    .task(id: record) {
                        guard state != .loading, let completedAt = record.completedAt else { return }
                        do {
                            try await Task.sleep(for: .seconds(max(0, completedAt.timeIntervalSinceNow + 5)))
                            guard !Task.isCancelled else { return }
                            expiredRecord = record
                        } catch {
                            // A new refresh or leaving the list cancels the previous countdown.
                        }
                    }
            }
        }
    }
}

struct ModuleReloadStatusView: View {
    let state: ModuleLoadState?

    var body: some View {
        HStack(spacing: 5) {
            switch state {
            case .loading:
                ProgressView().controlSize(.small)
                Text("正在刷新…")
            case .succeeded:
                Label("刷新成功", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Label("刷新失败", systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
            case nil:
                Text("尚未刷新")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

struct ModuleDeveloperDetailsView: View {
    @ObservedObject var store: ModuleStore
    @ObservedObject var pages: ModulePageCache
    @AppStorage(HostConfiguration.resourceModePreferenceKey) private var resourceMode = ChildAppResourceMode.bundled
    let moduleID: String
    private var module: Module? { store.modules.first { $0.id == moduleID } }

    private func localSource(_ module: Module) -> String {
        store.isDownloaded(module) ? "下载包" : "宿主内置"
    }

    private func resourceSource(_ module: Module) -> ModuleResourceSource {
        switch pages.resourceSources[moduleID] {
        case nil, .failed:
            // Use the same target as the next load; no page has finished loading.
            return .loading(store.remoteEntryURL(for: module))
        case let source?: return source
        }
    }

    var body: some View {
        Form {
            if let module {
                if resourceMode != .debug {
                    Section {
                        HStack(spacing: 12) {
                            Text("下载状态")
                            Spacer(minLength: 8)
                            ModuleDownloadStatusView(state: store.downloadRecords[moduleID]?.state,
                                                     progress: store.downloadProgress[moduleID],
                                                     installed: store.isDownloaded(module))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        ModuleInformationRow(title: "最近下载时间", value: store.lastUpdatedAt(for: module).map {
                            $0.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(Locale(identifier: AppLanguage.current)))
                        } ?? AppLanguage.text("暂无记录"))
                        .accessibilityIdentifier("module-download-time")
                        if let record = store.downloadRecords[moduleID],
                           record.state == .failed || record.state == .deferred {
                            Text(AppLanguage.text(record.message))
                                .font(.footnote).foregroundStyle(.secondary)
                                .accessibilityIdentifier("module-download-result")
                        }
                    }
                    .hostSettingsRowBackground()
                } else {
                    Section {
                        HStack(spacing: 12) {
                            Text("刷新状态")
                            Spacer(minLength: 8)
                            ModuleReloadStatusView(state: pages.reloadRecords[moduleID]?.state)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        ModuleInformationRow(title: "最近刷新时间", value: pages.reloadRecords[moduleID]?.completedAt.map {
                            $0.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(Locale(identifier: AppLanguage.current)))
                        } ?? AppLanguage.text("暂无记录"))
                        .accessibilityIdentifier("module-refresh-time")
                        if let record = pages.reloadRecords[moduleID] {
                            Text(AppLanguage.text(record.message))
                                .font(.footnote).foregroundStyle(.secondary)
                                .accessibilityIdentifier("module-refresh-result")
                        }
                    }
                    .hostSettingsRowBackground()
                }
                Section {
                    let source = resourceSource(module)
                    let value = source.remoteURL == nil ? localSource(module) : "网页资源"
                    LabeledContent("应用来源", value: AppLanguage.text(value))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: AppLanguage.text("应用来源")))
                        .accessibilityValue(Text(verbatim: AppLanguage.text(value)))
                        .accessibilityIdentifier("module-resource-source")
                    if let address = source.remoteURL {
                        ModuleInformationRow(title: "目录版本", value: store.catalogVersion(for: module))
                        ModuleInformationRow(title: "资源地址", value: address.absoluteString)
                    } else {
                        ModuleInformationRow(title: "版本", value: module.version)
                        ModuleInformationRow(title: "文件名", value: store.isDownloaded(module)
                            ? (module.downloadUrl.flatMap(URL.init(string:))?.lastPathComponent ?? module.entry)
                            : module.entry)
                        if store.isDownloaded(module), let address = module.downloadUrl {
                            ModuleInformationRow(title: "下载地址", value: address)
                        }
                    }
                }
                .hostSettingsRowBackground()
            } else {
                Text("暂无已安装的应用").foregroundStyle(.secondary)
                    .hostSettingsRowBackground()
            }
        }
        .hostSettingsBackground()
        .navigationTitle(module?.name ?? moduleID)
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
