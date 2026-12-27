import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let chuanOpenFiles = Notification.Name("viewhubOpenFiles")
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

enum ViewMode { case home, share, connect, transfer }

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

    // ViewHub
    @Published var mode: ViewMode = .home
    @Published var language: String
    @Published var rustDeskInstalled: Bool = RemoteEngine.isInstalled
    @Published var rustDeskBusy = false
    @Published var rustDeskStatus: String = ""
    @Published var partnerID: String = ""

    private var cfg: StoredConfig

    init() {
        let c = loadConfig()
        cfg = c
        language = c.language ?? "system"
        applyLanguage(c.language)
        let ts = resolvedTargets(c)
        targets = ts
        let saved = c.lastTarget.flatMap { id in ts.contains { $0.id == id } ? id : nil }
        selectedID = saved ?? ts.first?.id ?? ""
        destByTarget = c.destByTarget
        for t in ts { states[t.id] = .checking }
        absorbPending()
    }

    func t(_ en: String, _ zh: String) -> String { gUseChinese ? zh : en }

    func setLanguage(_ value: String) {
        language = value
        cfg.language = value
        saveConfig(cfg)
        applyLanguage(value)
        objectWillChange.send()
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

    // MARK: 远程协助（RustDesk）

    func openShareScreen() {
        if let err = RemoteEngine.openRustDesk() {
            rustDeskStatus = err
        } else {
            rustDeskStatus = t("RustDesk opened — find your ID and temporary password in its window",
                               "已打开 RustDesk —— 在它的窗口里查看本机 ID 和临时密码")
        }
    }

    func connectRemote() {
        rustDeskStatus = ""
        if let err = RemoteEngine.connect(id: partnerID) {
            rustDeskStatus = err
        } else {
            rustDeskStatus = t("Connecting to \(partnerID.trimmingCharacters(in: .whitespacesAndNewlines))… enter the password in RustDesk",
                               "正在连接 \(partnerID.trimmingCharacters(in: .whitespacesAndNewlines))… 请在 RustDesk 弹窗里输入密码")
        }
    }

    func installRustDesk() {
        guard !rustDeskBusy else { return }
        rustDeskBusy = true
        rustDeskStatus = t("Preparing…", "准备中…")
        DispatchQueue.global().async {
            let err = RemoteEngine.installRustDesk { msg in
                DispatchQueue.main.async { self.rustDeskStatus = msg }
            }
            DispatchQueue.main.async {
                self.rustDeskBusy = false
                self.rustDeskInstalled = RemoteEngine.isInstalled
                if let err { self.rustDeskStatus = "❌ " + err }
                else { self.rustDeskStatus = self.t("RustDesk installed — ready to share your screen", "RustDesk 已安装 —— 可以开始共享屏幕了") }
            }
        }
    }

    // MARK: 文件列表

    func absorbPending() {
        let pending = AppDelegate.pending
        if !pending.isEmpty {
            AppDelegate.pending.removeAll()
            if mode == .home { mode = .transfer }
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
        panel.title = t("Choose files to send", "选择要发送的文件")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = t("Add", "添加")
        if panel.runModal() == .OK { addItems(panel.urls) }
    }

    func pickFolder() {
        let panel = NSOpenPanel()
        panel.title = t("Choose folders to send", "选择要发送的文件夹")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = t("Add", "添加")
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
        appendLog(t("────────── Sending to \(target.shortName) (\(target.user)@\(host0)) ──────────",
                    "────────── 开始发送到 \(target.shortName)（\(target.user)@\(host0)） ──────────"))
        DispatchQueue.global().async {
            let sender = Sender(target: target) { line in
                DispatchQueue.main.async { [weak self] in self?.appendLog(line) }
            }
            _ = sender.send(items: toSend, destRaw: destRaw)
            DispatchQueue.main.async { [weak self] in
                self?.sending = false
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
            switch model.mode {
            case .home: homeView
            case .share: shareView
            case .connect: connectView
            case .transfer: transferView
            }
        }
        .padding(16)
        .frame(minWidth: 780, idealWidth: 820, minHeight: 640, idealHeight: 700)
        .onAppear { model.bootstrap() }
        .onReceive(NotificationCenter.default.publisher(for: .chuanOpenFiles)) { _ in model.absorbPending() }
        .sheet(isPresented: $model.showHelp) {
            HelpView().environmentObject(model)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "rectangle.inset.filled.and.person.filled")
                .font(.system(size: 26))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("ViewHub").font(.title2.bold())
                Text(model.t("Simple remote assistance — share your screen, connect to a partner, or send files",
                             "简单的远程协助 —— 共享屏幕、连接对方，或直接传文件"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Follow System / 跟随系统") { model.setLanguage("system") }
                Button("English") { model.setLanguage("en") }
                Button("简体中文") { model.setLanguage("zh") }
            } label: {
                Label(model.language == "zh" ? "简体中文" : (model.language == "en" ? "English" : model.t("Language", "语言")),
                      systemImage: "globe")
            }
            .fixedSize()
            Button { model.showHelp = true } label: { Label(model.t("Setup", "配置帮助"), systemImage: "questionmark.circle") }
        }
    }

    // MARK: Home

    private var homeView: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 8)
            HStack(spacing: 14) {
                BigCard(icon: "rectangle.on.rectangle.angled",
                        title: model.t("Share Screen", "共享屏幕"),
                        subtitle: model.t("Let someone view or control this Mac", "让对方查看或控制这台电脑"),
                        tint: .accentColor) { model.mode = .share }
                BigCard(icon: "computermouse",
                        title: model.t("Connect", "连接屏幕"),
                        subtitle: model.t("Enter their ID to view and control their screen", "输入对方 ID，查看并控制对方屏幕"),
                        tint: .green) { model.mode = .connect }
            }
            Button { model.mode = .transfer } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.up.doc.on.clipboard")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.t("Send Files", "传文件")).font(.headline)
                        Text(model.t("Direct SSH transfer with SHA-256 verification (advanced)", "SSH 直连传输 + SHA-256 校验（进阶）"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.25)))
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Share Screen

    private var shareView: some View {
        VStack(alignment: .leading, spacing: 14) {
            backRow
            Text(model.t("Share Screen", "共享屏幕")).font(.title3.bold())
            Text(model.t("Let another person view or control this Mac.", "让对方查看或控制这台电脑。"))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                step(1, model.t("RustDesk (free, open source) is used as the screen-sharing engine.",
                                "屏幕共享引擎使用免费开源的 RustDesk。"))
                step(2, model.t("Click the button below to open RustDesk. Its window shows this Mac's ID and temporary password — tell them to your partner.",
                                "点下面的按钮打开 RustDesk。窗口里会显示本机 ID 和临时密码，把它们告诉对方。"))
                step(3, model.t("Turn on \"Allow remote control\" in RustDesk if they should control the mouse and keyboard (off = view only).",
                                "如果希望对方控制鼠标键盘，在 RustDesk 里打开「允许远程控制」（关掉则只能观看）。"))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor).opacity(0.6)))

            if model.rustDeskInstalled {
                Button { model.openShareScreen() } label: {
                    Label(model.t("Open RustDesk — Share This Screen", "打开 RustDesk —— 共享本机屏幕"), systemImage: "rectangle.on.rectangle.angled")
                        .frame(minWidth: 260)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Text(model.t("RustDesk is not installed yet (about 40 MB, downloaded from its official GitHub release).",
                             "尚未安装 RustDesk（约 40 MB，自动从官方 GitHub Release 下载）。"))
                    .font(.callout).foregroundStyle(.secondary)
                Button { model.installRustDesk() } label: {
                    HStack(spacing: 8) {
                        if model.rustDeskBusy { ProgressView().controlSize(.small) }
                        Text(model.rustDeskBusy ? model.t("Installing…", "正在安装…") : model.t("Install RustDesk", "安装 RustDesk"))
                    }
                    .frame(minWidth: 220)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.rustDeskBusy)
            }
            if !model.rustDeskStatus.isEmpty {
                Text(model.rustDeskStatus).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
        }
    }

    // MARK: Connect

    private var connectView: some View {
        VStack(alignment: .leading, spacing: 14) {
            backRow
            Text(model.t("Connect", "连接屏幕")).font(.title3.bold())
            Text(model.t("View and control your partner's screen.", "查看并控制对方的屏幕。")).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Text(model.t("Partner ID", "对方协助 ID")).font(.headline)
                TextField(model.t("Enter the ID shown in their RustDesk window", "输入对方 RustDesk 窗口里显示的 ID"), text: $model.partnerID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: 320)
                Button { model.connectRemote() } label: {
                    Label(model.t("Connect", "连接"), systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.partnerID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !model.rustDeskInstalled {
                Text(model.t("RustDesk is not installed yet. Go to Share Screen to install it first.",
                             "尚未安装 RustDesk，请先到「共享屏幕」页安装。"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text(model.t("RustDesk will open and ask for the password shown on your partner's screen.",
                             "RustDesk 会打开并提示输入对方屏幕上的密码。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !model.rustDeskStatus.isEmpty {
                Text(model.rustDeskStatus).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
        }
    }

    // MARK: Transfer (advanced)

    private var transferView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { model.mode = .home } label: { Label(model.t("Back", "返回"), systemImage: "chevron.left") }
                Spacer()
                Button { model.refreshStatuses() } label: { Label(model.t("Refresh", "刷新连接"), systemImage: "arrow.clockwise") }
            }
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
    }

    private var backRow: some View {
        HStack {
            Button { model.mode = .home } label: { Label(model.t("Back", "返回"), systemImage: "chevron.left") }
            Spacer()
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.caption.bold())
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emptyTargetsView: some View {
        VStack(spacing: 14) {
            Image(systemName: "desktopcomputer.and.arrow.down")
                .font(.system(size: 40)).foregroundStyle(.secondary)
            Text(model.t("No target computers configured", "尚未配置目标电脑")).font(.title3.bold())
            Text(model.t("Targets for direct file transfer live in config.json. Click below to create a template and edit it, then click Reload.",
                         "直连传文件的目标机写在 config.json 里。点下面按钮会生成示例配置并打开，改好后点「重新读取配置」。"))
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button { model.openConfig(edit: true) } label: { Label(model.t("Edit config.json", "编辑 config.json"), systemImage: "square.and.pencil") }
                    .buttonStyle(.borderedProminent)
                Button { model.reloadConfig() } label: { Label(model.t("Reload config", "重新读取配置"), systemImage: "arrow.triangle.2.circlepath") }
            }
            Text(model.t("Config path: ", "配置文件路径：") + configURL().path)
                .font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var targetRow: some View {
        let t = model.currentTarget
        let st = model.state(for: t.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(model.t("Target", "目标电脑")).font(.headline)
                Picker("Target", selection: $model.selectedID) {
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
                Text(model.t("Folder", "目标文件夹")).font(.headline)
                TextField(model.t("Path relative to target home, or absolute path", "相对目标机主目录的路径，或绝对路径"), text: Binding(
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
                    Label(model.t("Presets", "常用位置"), systemImage: "folder")
                }
                .fixedSize()
            }
            Text(model.t("Actual path: \(full)  (relative to \(t.home); absolute paths starting with / also work; same-name files are overwritten, folders merged)",
                         "实际路径：\(full)　（相对路径以目标机主目录 \(t.home) 为基准；以 / 开头的绝对路径也认；同名文件覆盖、同名文件夹合并）"))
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
                        Text(model.t("Drop files or folders here", "把文件或文件夹拖到这里")).font(.headline).foregroundStyle(.secondary)
                        Text(model.t("Or use the buttons below to add them", "或点下面的按钮添加"))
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
                    Button { model.pickFiles() } label: { Label(model.t("Add Files…", "添加文件…"), systemImage: "doc.badge.plus") }
                    Button { model.pickFolder() } label: { Label(model.t("Add Folder…", "添加文件夹…"), systemImage: "folder.badge.plus") }
                    Spacer()
                    if !model.items.isEmpty {
                        Text(model.t("\(model.items.count) item(s)", "共 \(model.items.count) 项")).font(.callout).foregroundStyle(.secondary)
                        Button(model.t("Clear", "清空")) { model.clearItems() }
                    }
                }
                .padding(8)
            }
        }
        .frame(minHeight: 170, idealHeight: 210, maxHeight: 240)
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
                    Text(model.sending ? model.t("Sending…", "正在发送…") : model.t("Send to \(t.shortName)", "发送到 \(t.shortName)"))
                }
                .frame(minWidth: 190)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.items.isEmpty || model.sending)
            .keyboardShortcut(.return, modifiers: [.command])
            .help("⌘↩")
            if model.sending {
                Text(model.t("Transferring and verifying — keep this window open…", "正在传输并校验，请勿关闭窗口…")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text(model.items.isEmpty ? model.t("Add files first", "先添加文件") : "⌘↩").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var logArea: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(model.t("Log", "传输日志")).font(.headline)
                Spacer()
                Button(model.t("Copy", "复制日志")) { model.copyLog() }.buttonStyle(.link)
                Button(model.t("Clear", "清空")) { model.logs.removeAll() }.buttonStyle(.link)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if model.logs.isEmpty {
                            Text(model.t("Transfer progress and SHA-256 verification results appear here.",
                                         "日志会显示在这里：每传完一项，会自动比对本地与目标机的 SHA256。"))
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
            .frame(minHeight: 120, idealHeight: 150)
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

struct BigCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 34))
                    .foregroundStyle(tint)
                Text(title).font(.title3.bold())
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.3)))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 14))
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
            Text(isDir ? "Folder" : "File").font(.caption).foregroundStyle(.secondary)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Setup help (direct SSH transfer targets)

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
                Label(model.t("One-time setup for direct file transfer (optional — screen sharing works without it)",
                              "直连传文件的一次性配置（可选 —— 屏幕共享不需要它）"), systemImage: "key.horizontal")
                    .font(.headline)
                Spacer()
                Button(model.t("Close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    pubKeyBlock
                    windowsBlock
                    macbookBlock
                    Text(model.t("Tip: if you see a host key mismatch (target reinstalled), run ssh-keygen -R <target-ip> in Terminal, then click Refresh.",
                                 "提示：如果提示「主机密钥与本机记录不一致」（目标机重装过系统），在本机「终端」执行 ssh-keygen -R <目标IP> 再点「刷新连接」。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(16)
            }
        }
        .frame(width: 700, height: 600)
    }

    private var pubKeyBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.t("This Mac's public key", "本机公钥（发送端身份）")).font(.subheadline.bold())
            Text(localKey.isEmpty ? model.t("(No public key found — run ssh-keygen -t ed25519 first)", "（未找到本机公钥，请先执行 ssh-keygen -t ed25519 生成 ~/.ssh/id_ed25519）") : localKey)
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
            Text(model.t("① Windows target — enable OpenSSH Server and authorize this Mac",
                         "① Windows 目标机 —— 开启 OpenSSH 服务器并授权本机公钥")).font(.subheadline.bold())
            Text(model.t("Run the script below once in PowerShell as Administrator on the Windows PC:",
                         "在 Windows 上以【管理员身份】打开 PowerShell，运行下面脚本一次："))
                .font(.caption).foregroundStyle(.secondary)
            codeBlock(winScript)
            HStack(spacing: 8) {
                Button(model.t("Copy script", "复制脚本")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(winScript, forType: .string)
                    note("win", model.t("Copied to clipboard", "已复制到剪贴板"))
                }
                Button(model.t("Save to Desktop", "保存到桌面")) { saveToDesktop(winScript, name: "enable-openssh-windows.ps1", key: "win") }
                if let n = model.helpNotes["win"] { Text(n).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var macbookBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.t("② Mac target — authorize this Mac's public key", "② Mac 目标机 —— 授权本机公钥")).font(.subheadline.bold())
            Text(model.t("Run the command below once in Terminal on the target Mac (Remote Login must be on):",
                         "在目标 Mac 的「终端」里运行下面命令一次（需已开启远程登录）："))
                .font(.caption).foregroundStyle(.secondary)
            codeBlock(macScript)
            HStack(spacing: 8) {
                Button(model.t("Copy command", "复制命令")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(macScript, forType: .string)
                    note("mac", model.t("Copied to clipboard", "已复制到剪贴板"))
                }
                Button(model.t("Save to Desktop", "保存到桌面")) { saveToDesktop(macScript, name: "authorize-sender-on-mac.sh", key: "mac") }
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
            note(key, model.t("Saved to Desktop: \(name)", "已保存到桌面：\(name)"))
        } catch {
            note(key, model.t("Save failed: \(error.localizedDescription)", "保存失败：\(error.localizedDescription)"))
        }
    }
}
