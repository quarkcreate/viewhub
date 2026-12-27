import Foundation

// MARK: - 远程协助引擎（路线 A：封装开源 RustDesk）

enum RemoteEngine {
    static let appCandidates = [
        "/Applications/RustDesk.app",
        "\(NSHomeDirectory())/Applications/RustDesk.app",
    ]

    static var rustDeskAppPath: String? {
        appCandidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    static var isInstalled: Bool { rustDeskAppPath != nil }

    /// 打开 RustDesk 主窗口（共享本机屏幕：显示本机 ID / 临时密码、允许远程控制）
    static func openRustDesk() -> String? {
        guard let app = rustDeskAppPath else {
            return L("RustDesk is not installed", "尚未安装 RustDesk")
        }
        let r = runProcess(toolPath("open"), ["-a", app])
        return r.status == 0 ? nil : prettyErr(r)
    }

    /// 连接对方：rustdesk --connect <id>（密码由 RustDesk 弹窗询问）
    static func connect(id: String) -> String? {
        let clean = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return L("Please enter the partner's ID", "请输入对方协助 ID") }
        guard let app = rustDeskAppPath else {
            return L("RustDesk is not installed", "尚未安装 RustDesk")
        }
        let exe = app + "/Contents/MacOS/RustDesk"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["--connect", clean]
        do {
            try p.run()
        } catch {
            return error.localizedDescription
        }
        return nil
    }

    /// 自动下载并安装官方 RustDesk（GitHub Releases，Apple Silicon / Intel 自动匹配）
    static func installRustDesk(progress: @escaping (String) -> Void) -> String? {
        progress(L("Fetching latest RustDesk release info…", "正在获取 RustDesk 最新版本信息…"))
        guard let apiURL = URL(string: "https://api.github.com/repos/rustdesk/rustdesk/releases/latest") else {
            return L("Bad release URL", "发布地址无效")
        }
        var req = URLRequest(url: apiURL)
        req.setValue("ViewHub", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        let sem = DispatchSemaphore(value: 0)
        var jsonData: Data?
        var fetchErr: String?
        URLSession.shared.dataTask(with: req) { data, _, err in
            jsonData = data
            fetchErr = err?.localizedDescription
            sem.signal()
        }.resume()
        sem.wait()
        if let fetchErr { return fetchErr }
        guard let data = jsonData,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = obj["assets"] as? [[String: Any]] else {
            return L("Failed to parse RustDesk release info", "解析 RustDesk 发布信息失败")
        }

        #if arch(arm64)
        let archTag = "aarch64"
        #else
        let archTag = "x86_64"
        #endif
        var dmgURL: String?
        for a in assets {
            let name = (a["name"] as? String ?? "").lowercased()
            if name.contains(archTag) && name.hasSuffix(".dmg"),
               let u = a["browser_download_url"] as? String {
                dmgURL = u
                break
            }
        }
        guard let urlStr = dmgURL, let url = URL(string: urlStr) else {
            return L("No RustDesk installer found for this Mac", "没有找到适合本机的 RustDesk 安装包")
        }

        progress(L("Downloading RustDesk…", "正在下载 RustDesk…"))
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("viewhub-rd-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dmgPath = tmpDir.appendingPathComponent("RustDesk.dmg")

        var dlReq = URLRequest(url: url)
        dlReq.setValue("ViewHub", forHTTPHeaderField: "User-Agent")
        dlReq.timeoutInterval = 600
        let sem2 = DispatchSemaphore(value: 0)
        var dlErr: String?
        URLSession.shared.downloadTask(with: dlReq) { loc, _, err in
            if let loc {
                do {
                    try FileManager.default.moveItem(at: loc, to: dmgPath)
                } catch { dlErr = error.localizedDescription }
            } else {
                dlErr = err?.localizedDescription ?? "download failed"
            }
            sem2.signal()
        }.resume()
        sem2.wait()
        if let dlErr { return dlErr }

        progress(L("Mounting installer…", "正在挂载安装包…"))
        let mount = tmpDir.appendingPathComponent("mnt")
        try? FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let att = runProcess(toolPath("hdiutil"), ["attach", "-nobrowse", "-quiet", "-mountpoint", mount.path, dmgPath.path], timeout: 120)
        defer { _ = runProcess(toolPath("hdiutil"), ["detach", "-quiet", mount.path], timeout: 60) }
        if att.status != 0 { return L("Failed to mount DMG: \(prettyErr(att))", "挂载 DMG 失败：\(prettyErr(att))") }

        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: mount.path),
              let appName = items.first(where: { $0.hasSuffix(".app") }) else {
            return L("RustDesk.app not found in installer", "安装包里没有找到 RustDesk.app")
        }
        progress(L("Installing to /Applications…", "正在安装到 /Applications…"))
        let dest = "/Applications/RustDesk.app"
        if fm.fileExists(atPath: dest) { try? fm.removeItem(atPath: dest) }
        let cp = runProcess(toolPath("ditto"), [mount.appendingPathComponent(appName).path, dest], timeout: 180)
        if cp.status != 0 { return L("Install failed: \(prettyErr(cp))", "安装失败：\(prettyErr(cp))") }
        progress(L("RustDesk installed", "RustDesk 已安装"))
        return isInstalled ? nil : L("RustDesk installed but app not found", "已安装但未找到 RustDesk.app")
    }
}
