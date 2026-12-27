import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let chuanOpenFiles = Notification.Name("chuanOpenFiles")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var pending: [URL] = []

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        AppDelegate.pending.append(contentsOf: filenames.map { URL(fileURLWithPath: $0) })
        NotificationCenter.default.post(name: .chuanOpenFiles, object: nil)
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct LogItem: Identifiable {
    enum Kind { case info, ok, warn, error }
    let id = UUID()
    let text: String
    let kind: Kind
}

@MainActor
final class AppModel: ObservableObject {
    @Published var targets: [TargetSpec]
    @Published var selectedID: String {
        didSet {
            cfg.lastTarget = selectedID
            saveConfig(cfg)
        }
    }
    @Published var destByTarget: [String: String]
    @Published var items: [URL] = []
    @Published var logs: [LogItem] = []
    @Published var sending = false
    @Published var states: [String: TargetState] = [:]
    @Published var dropTargeted = false
    @Published var showHelp = false
    @Published var helpNotes: [String: String] = [:]

    private var cfg: StoredConfig

    init() {
        let c = loadConfig()
        cfg = c
        let ts = resolvedTargets(c)
        targets = ts
        let saved = c.lastTarget.flatMap { id in ts.contains { $0.id == id } ? id : nil }
        selectedID = saved ?? ts.first?.id ?? ""
        destByTarget = c.destByTarget
        for t in ts { states[t.id] = .checking }
        absorbPending()
    }

    var currentTarget: TargetSpec {
        targets.first { $0.id == selectedID } ?? targets[0]
    }

    /// 重新读取 config.json 并刷新目标列表与连接状态
    func reloadConfig() {
        let c = loadConfig()
        cfg = c
        targets = resolvedTargets(c)
        if !targets.contains(where: { $0.id == selectedID }) {
            selectedID = targets.first?.id ?? ""
        }
        destByTarget = c.destByTarget
        states = [:]
        for t in targets { states[t.id] = .checking }
        refreshStatuses()
    }

    /// 打开配置文件夹；若还没有 config.json 则先写入示例模板
    func openConfig(edit: Bool) {
        if !FileManager.default.fileExists(atPath: configURL().path) {
            saveConfig(configTemplate())
            reloadConfig()
        }
        if edit { NSWorkspace.shared.open(configURL()) } else { NSWorkspace.shared.open(chuanDir()) }
    }

    func state(for id: String) -> TargetState {
        states[id] ?? .checking
    }

    func dest(for id: String) -> String {
        if let d = destByTarget[id] { return d }
        return targets.first { $0.id == id }?.defaultDest ?? ""
    }

    func setDest(_ s: String, for id: String) {
        destByTarget[id] = s
        cfg.destByTarget = destByTarget
        saveConfig(cfg)
    }

    func bootstrap() {
        absorbPending()
        reloadConfig()
    }

    func refreshStatuses() {
        for t in targets { states[t.id] = .checking }
        for t in targets {
            let spec = t
            DispatchQueue.global().async {
                let st = checkTarget(spec)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.targets.contains(where: { $0.id == spec.id }) else { return }
                    self.states[spec.id] = st
                }
            }
        }
    }

    // MARK: 文件列表

    func absorbPending() {
        let pending = AppDelegate.pending
        if !pending.isEmpty {
            AppDelegate.pending.removeAll()
            addItems(pending)
        }
    }

    func addItems(_ urls: [URL]) {
        let fm = FileManager.default
        for u in urls {
            let su = u.standardizedFileURL
            guard fm.fileExists(atPath: su.path) else { continue }
            if !items.contains(su) { items.append(su) }
        }
    }

    func removeItem(_ url: URL) { items.removeAll { $0 == url } }
    func clearItems() { items.removeAll() }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.title = "选择要发送的文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        if panel.runModal() == .OK { addItems(panel.urls) }
    }

    func pickFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择要发送的文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        if panel.runModal() == .OK { addItems(panel.urls) }
    }

    func handleDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { self.addItems([url]) } }
                }
            } else {
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    DispatchQueue.main.async { self.addItems([url]) }
                }
            }
        }
    }

    // MARK: 日志与发送

    func appendLog(_ text: String) {
        let kind: LogItem.Kind
        if text.hasPrefix("✅") || text.hasPrefix("🎉") { kind = .ok }
        else if text.hasPrefix("⚠️") { kind = .warn }
        else if text.hasPrefix("❌") { kind = .error }
        else { kind = .info }
        logs.append(LogItem(text: text, kind: kind))
        if logs.count > 2000 { logs.removeFirst(logs.count - 2000) }
    }

    func send() {
        guard !sending, !items.isEmpty else { return }
        let target = currentTarget
        let destRaw = dest(for: target.id)
        let toSend = items
        let host0 = target.endpoints.first ?? ""
        sending = true
        appendLog("────────── 开始发送到 \(target.shortName)（\(target.user)@\(host0)） ──────────")
        DispatchQueue.global().async {
            let sender = Sender(target: target) { line in
                DispatchQueue.main.async { [weak self] in self?.appendLog(line) }
            }
            _ = sender.send(items: toSend, destRaw: destRaw)
            DispatchQueue.main.async { [weak self] in
                self?.sending = false
                // 发送后顺手刷新连接状态
                self?.refreshStatuses()
            }
        }
    }

    func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logs.map(\.text).joined(separator: "\n"), forType: .string)
    }
}

// MARK: - 主界面

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.targets.isEmpty {
                emptyTargetsView
            } else {
                targetRow
                destRow
                itemsArea
                sendRow
                logArea
            }
        }
        .padding(16)
        .frame(minWidth: 780, idealWidth: 820, minHeight: 640, idealHeight: 700)
        .onAppear { model.bootstrap() }
        .onReceive(NotificationCenter.default.publisher(for: .chuanOpenFiles)) { _ in model.absorbPending() }
        .sheet(isPresented: $model.showHelp) {
            HelpView().environmentObject(model)
        }
        .onChange(of: model.selectedID) { _ in
            // 切换目标时刷新其状态
            let id = model.selectedID
            if model.state(for: id) == .offline || model.state(for: id) == .checking {
                model.refreshStatuses()
            }
        }
    }

    private var emptyTargetsView: some View {
        VStack(spacing: 14) {
            Image(systemName: "desktopcomputer.and.arrow.down")
                .font(.system(size: 40)).foregroundStyle(.secondary)
            Text("尚未配置目标电脑").font(.title3.bold())
            Text("在配置文件里填写要传文件的目标机（IP / 用户名 / 主目录）。\n点下面的按钮会生成一份示例 config.json 并打开，改好后点「刷新连接」。")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button { model.openConfig(edit: true) } label: { Label("编辑 config.json", systemImage: "square.and.pencil") }
                    .buttonStyle(.borderedProminent)
                Button { model.refreshStatuses() } label: { Label("刷新连接", systemImage: "arrow.clockwise") }
                Button { model.reloadConfig() } label: { Label("重新读取配置", systemImage: "arrow.triangle.2.circlepath") }
            }
            Text("配置文件路径：\(configURL().path)")
                .font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "arrow.up.doc.on.clipboard")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("跨机传文件").font(.title2.bold())
                Text("把文件/文件夹传到其他电脑 · 走 Tailscale / 局域网 + SSH 密钥免密，传完自动 SHA256 校验")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.showHelp = true } label: { Label("配置帮助", systemImage: "questionmark.circle") }
            Button { model.refreshStatuses() } label: { Label("刷新连接", systemImage: "arrow.clockwise") }
        }
    }

    private var targetRow: some View {
        let t = model.currentTarget
        let st = model.state(for: t.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("目标电脑").font(.headline)
                Picker("目标电脑", selection: $model.selectedID) {
                    ForEach(model.targets) { t in Text(t.name).tag(t.id) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 560)
            }
            HStack(spacing: 8) {
                Circle().fill(stateColor(st)).frame(width: 9, height: 9)
                Text(hintText(target: t, state: st))
                    .font(.callout)
                    .foregroundStyle(st == .checking ? .secondary : .primary)
                    .textSelection(.enabled)
                if st == .checking { ProgressView().controlSize(.small) }
            }
        }
    }

    private func stateColor(_ st: TargetState) -> Color {
        switch st {
        case .checking: return .gray
        case .online: return .green
        case .authFailed: return .orange
        case .offline: return .red
        }
    }

    private var destRow: some View {
        let t = model.currentTarget
        let full = normalizeDest(model.dest(for: t.id), target: t)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("目标文件夹").font(.headline)
                TextField("相对目标机主目录的路径，或绝对路径", text: Binding(
                    get: { model.dest(for: model.selectedID) },
                    set: { model.setDest($0, for: model.selectedID) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                Menu {
                    ForEach(t.presets, id: \.self) { p in
                        Button(p) { model.setDest(p, for: model.selectedID) }
                    }
                } label: {
                    Label("常用位置", systemImage: "folder")
                }
                .fixedSize()
            }
            Text("实际路径：\(full)　（相对路径以目标机主目录 \(t.home) 为基准；以 / 开头的绝对路径也认；同名文件覆盖、同名文件夹合并）")
                .font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private var itemsArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(model.dropTargeted ? Color.accentColor.opacity(0.10) : Color(nsColor: .controlBackgroundColor).opacity(0.4))
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .foregroundStyle(model.dropTargeted ? Color.accentColor : Color.secondary.opacity(0.45))
            VStack(spacing: 0) {
                if model.items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.down.on.square")
                            .font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("把文件或文件夹拖到这里").font(.headline).foregroundStyle(.secondary)
                        Text("也可以把文件拖到桌面上的「跨机传文件」图标上，或点下面的按钮添加")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(model.items, id: \.self) { url in
                                ItemRow(url: url) { model.removeItem(url) }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                Divider().padding(.horizontal, 10)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Divider()
                HStack(spacing: 8) {
                    Button { model.pickFiles() } label: { Label("添加文件…", systemImage: "doc.badge.plus") }
                    Button { model.pickFolder() } label: { Label("添加文件夹…", systemImage: "folder.badge.plus") }
                    Spacer()
                    if !model.items.isEmpty {
                        Text("共 \(model.items.count) 项").font(.callout).foregroundStyle(.secondary)
                        Button("清空") { model.clearItems() }
                    }
                }
                .padding(8)
            }
        }
        .frame(minHeight: 190, idealHeight: 230, maxHeight: 260)
        .onDrop(of: [UTType.fileURL], isTargeted: $model.dropTargeted) { providers in
            model.handleDrop(providers)
            return true
        }
    }

    private var sendRow: some View {
        let t = model.currentTarget
        return HStack(spacing: 12) {
            Button { model.send() } label: {
                HStack(spacing: 8) {
                    if model.sending {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                    Text(model.sending ? "正在发送…" : "发送到 \(t.shortName)")
                }
                .frame(minWidth: 190)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.items.isEmpty || model.sending)
            .keyboardShortcut(.return, modifiers: [.command])
            .help("⌘↩ 发送")

            if model.sending {
                Text("正在传输并校验，请勿关闭窗口…").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text(model.items.isEmpty ? "先添加文件" : "⌘↩ 快速发送").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var logArea: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("传输日志").font(.headline)
                Spacer()
                Button("复制日志") { model.copyLog() }.buttonStyle(.link)
                Button("清空") { model.logs.removeAll() }.buttonStyle(.link)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if model.logs.isEmpty {
                            Text("日志会显示在这里：每传完一项，会自动比对本地与目标机的 SHA256。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(model.logs) { l in
                            Text(l.text)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(logColor(l.kind))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(l.id)
                        }
                        Color.clear.frame(height: 1).id("log-bottom")
                    }
                    .padding(10)
                }
                .onChange(of: model.logs.count) { _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("log-bottom", anchor: .bottom) }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
            .frame(minHeight: 150, idealHeight: 190)
        }
    }

    private func logColor(_ k: LogItem.Kind) -> Color {
        switch k {
        case .info: return .primary
        case .ok: return .green
        case .warn: return .orange
        case .error: return .red
        }
    }
}

struct ItemRow: View {
    let url: URL
    let onRemove: () -> Void

    var body: some View {
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        HStack(spacing: 8) {
            Image(systemName: isDir ? "folder.fill" : "doc.fill")
                .foregroundStyle(isDir ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent).font(.body).lineLimit(1).truncationMode(.middle)
                Text(url.deletingLastPathComponent().path).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(isDir ? "文件夹" : "文件").font(.caption).foregroundStyle(.secondary)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("移除")
        }
    }
}

// MARK: - 配置帮助

struct HelpView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var localKey: String {
        let keyPath = model.targets.isEmpty ? "~/.ssh/id_ed25519" : model.currentTarget.keyPath
        return localPubKey(keyPath: keyPath)
    }
    private var winScript: String { windowsEnableScript(pubKey: localKey) }
    private var macScript: String { macAuthorizeScript(pubKey: localKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("一次性配置（每个目标电脑各做一次，之后全自动免密）", systemImage: "key.horizontal")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    pubKeyBlock
                    windowsBlock
                    macbookBlock
                    Text("提示：如果提示「主机密钥与本机记录不一致」（目标机重装过系统），在本机「终端」执行 ssh-keygen -R <目标IP> 再点「刷新连接」。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(16)
            }
        }
        .frame(width: 700, height: 600)
    }

    private var pubKeyBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("本机公钥（发送端身份）").font(.subheadline.bold())
            Text(localKey.isEmpty ? "（未找到本机公钥，请先执行 ssh-keygen -t ed25519 生成 ~/.ssh/id_ed25519）" : localKey)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var windowsBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("① Windows 目标机 —— 开启 OpenSSH 服务器并授权本机公钥").font(.subheadline.bold())
            Text("在 Windows 上以【管理员身份】打开 PowerShell，运行下面脚本一次（或把脚本存到桌面，传到目标机后右键「使用 PowerShell 运行」）：")
                .font(.caption).foregroundStyle(.secondary)
            codeBlock(winScript)
            HStack(spacing: 8) {
                Button("复制脚本") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(winScript, forType: .string)
                    note("win", "已复制到剪贴板")
                }
                Button("保存到桌面") { saveToDesktop(winScript, name: "enable-openssh-windows.ps1", key: "win") }
                if let n = model.helpNotes["win"] { Text(n).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var macbookBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("② Mac 目标机 —— 授权本机公钥").font(.subheadline.bold())
            Text("在目标 Mac 的「终端」里运行下面命令一次；并确认它已登录 Tailscale（或与发送端在同一局域网）：")
                .font(.caption).foregroundStyle(.secondary)
            codeBlock(macScript)
            HStack(spacing: 8) {
                Button("复制命令") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(macScript, forType: .string)
                    note("mac", "已复制到剪贴板")
                }
                Button("保存到桌面") { saveToDesktop(macScript, name: "authorize-sender-on-mac.sh", key: "mac") }
                if let n = model.helpNotes["mac"] { Text(n).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func codeBlock(_ s: String) -> some View {
        ScrollView {
            Text(s)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .frame(height: 150)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
    }

    private func note(_ key: String, _ value: String) {
        model.helpNotes[key] = value
    }

    private func saveToDesktop(_ content: String, name: String, key: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").appendingPathComponent(name)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            note(key, "已保存到桌面：\(name)")
        } catch {
            note(key, "保存失败：\(error.localizedDescription)")
        }
    }
}
