import Foundation
import CryptoKit

// MARK: - 目标电脑定义

struct TargetSpec: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var shortName: String
    var os: String            // "windows" | "mac"
    var user: String
    var endpoints: [String]   // 依次尝试的主机（Tailscale IP / 局域网 IP）
    var keyPath: String
    var home: String          // 目标机主目录（posix 风格）
    var defaultDest: String
    var presets: [String]
    var hideOnHostPrefix: String? = nil   // 本机主机名以此开头时不显示该目标（避免在自己身上显示“发给自己”）
}

enum Targets {
    /// 目标电脑由本机 config.json 的 `targets` 定义（不在仓库里保存任何真实地址/用户名/公钥）。
    /// 首次使用见「配置帮助」或 docs/config.example.json。
    static let all: [TargetSpec] = []
}

// MARK: - 配置（记住上次目标、每个目标上次选的文件夹；也可覆盖 endpoints/user）

struct StoredConfig: Codable {
    var lastTarget: String?
    var destByTarget: [String: String]
    var endpointOverrides: [String: [String]]?
    var userOverrides: [String: String]?
    var keyPathOverrides: [String: String]?
    var targets: [TargetSpec]?
    var language: String?          // "system"（默认）| "en" | "zh"
}

func chuanDir() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    let dir = base.appendingPathComponent("ViewHub", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func configURL() -> URL { chuanDir().appendingPathComponent("config.json") }

/// 旧版目录（ChuanFile）的配置，用于自动迁移
func legacyConfigURL() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    return base.appendingPathComponent("ChuanFile", isDirectory: true).appendingPathComponent("config.json")
}

func loadConfig() -> StoredConfig {
    if let data = try? Data(contentsOf: configURL()),
       let c = try? JSONDecoder().decode(StoredConfig.self, from: data) {
        return c
    }
    if let data = try? Data(contentsOf: legacyConfigURL()),
       let c = try? JSONDecoder().decode(StoredConfig.self, from: data) {
        saveConfig(c)
        return c
    }
    return StoredConfig(lastTarget: nil, destByTarget: [:])
}

// MARK: - 语言（英文默认，简体中文可切换）

/// 全局界面语言：true = 简体中文，false = English
var gUseChinese: Bool = detectSystemChinese()

func detectSystemChinese() -> Bool {
    let env = ProcessInfo.processInfo.environment
    if let v = env["VIEWHUB_LANG"]?.lowercased() {
        if v.hasPrefix("zh") { return true }
        if v.hasPrefix("en") { return false }
    }
    if let langs = UserDefaults.standard.stringArray(forKey: "AppleLanguages"), let first = langs.first {
        return first.lowercased().hasPrefix("zh")
    }
    let lang = (env["LANG"] ?? env["LC_ALL"] ?? "").lowercased()
    return lang.hasPrefix("zh")
}

/// 双语文本：英文在前、中文在后
func L(_ en: String, _ zh: String) -> String { gUseChinese ? zh : en }

/// 根据 config.language 应用语言设置（"system" / "en" / "zh"）
func applyLanguage(_ setting: String?) {
    switch (setting ?? "system").lowercased() {
    case "zh": gUseChinese = true
    case "en": gUseChinese = false
    default: gUseChinese = detectSystemChinese()
    }
}

/// 读取本机公钥（默认 ~/.ssh/id_ed25519.pub），用于生成「配置帮助」里的授权脚本
func localPubKey(keyPath: String = "~/.ssh/id_ed25519") -> String {
    let pubPath = expandTilde(keyPath.hasSuffix(".pub") ? keyPath : keyPath + ".pub")
    return ((try? String(contentsOfFile: pubPath, encoding: .utf8)) ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

func configTemplate() -> StoredConfig {
    StoredConfig(lastTarget: nil, destByTarget: [:], targets: [
        TargetSpec(id: "win-pc",
                   name: "Windows 电脑",
                   shortName: "Windows",
                   os: "windows",
                   user: "Administrator",
                   endpoints: ["100.64.0.10"],
                   keyPath: "~/.ssh/id_ed25519",
                   home: "C:/Users/Administrator",
                   defaultDest: "Desktop/",
                   presets: ["Desktop/", "Downloads/", "Documents/"]),
        TargetSpec(id: "other-mac",
                   name: "另一台 Mac",
                   shortName: "Mac",
                   os: "mac",
                   user: "shortusername",
                   endpoints: ["100.64.0.11", "other-mac.local"],
                   keyPath: "~/.ssh/id_ed25519",
                   home: "/Users/shortusername",
                   defaultDest: "Downloads/",
                   presets: ["Downloads/", "Desktop/", "Documents/"]),
    ])
}

func saveConfig(_ c: StoredConfig) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let d = try? enc.encode(c) { try? d.write(to: configURL(), options: .atomic) }
}

func resolvedTargets(_ cfg: StoredConfig) -> [TargetSpec] {
    let localHost = ProcessInfo.processInfo.hostName.lowercased()
    return (cfg.targets ?? Targets.all).compactMap { spec in
        if let p = spec.hideOnHostPrefix, localHost.hasPrefix(p.lowercased()) { return nil }
        var t = spec
        if let u = cfg.userOverrides?[t.id], !u.isEmpty {
            t.user = u
            t.home = t.os == "windows" ? "C:/Users/\(u)" : "/Users/\(u)"
        }
        if let e = cfg.endpointOverrides?[t.id], !e.isEmpty { t.endpoints = e }
        if let k = cfg.keyPathOverrides?[t.id], !k.isEmpty { t.keyPath = k }
        return t
    }
}

// MARK: - 路径与转义

func expandTilde(_ p: String) -> String {
    if p == "~" { return NSHomeDirectory() }
    if p.hasPrefix("~/") { return NSHomeDirectory() + "/" + p.dropFirst(2) }
    return p
}

func cleanPosix(_ p: String) -> String {
    var s = p
    var drive = ""
    if let r = s.range(of: "^[A-Za-z]:", options: .regularExpression) {
        drive = String(s[..<r.upperBound])
        s.removeSubrange(s.startIndex..<r.upperBound)
    }
    var parts: [String] = []
    for comp in s.split(separator: "/", omittingEmptySubsequences: true) {
        if comp == "." { continue }
        if comp == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
        parts.append(String(comp))
    }
    return drive + "/" + parts.joined(separator: "/")
}

/// 把用户填写的目标文件夹解析为目标机的绝对 posix 风格路径（无尾部 /）
func normalizeDest(_ raw: String, target: TargetSpec) -> String {
    var d = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if d.isEmpty { d = target.defaultDest }
    if target.os == "windows" {
        d = d.replacingOccurrences(of: "\\", with: "/")
        if d.hasPrefix("/") {
            let chars = Array(d)
            // /C:/Users → C:/Users ；其他 /xxx → C:/xxx
            if chars.count >= 3 && chars[1].isLetter && chars[2] == ":" {
                d = String(d.dropFirst())
            } else {
                d = "C:" + d
            }
        }
        if d.range(of: "^[A-Za-z]:", options: .regularExpression) != nil { return cleanPosix(d) }
        return cleanPosix(target.home + "/" + d)
    } else {
        if d == "~" { return target.home }
        if d.hasPrefix("~/") { d = String(d.dropFirst(2)) }
        if d.hasPrefix("/") { return cleanPosix(d) }
        return cleanPosix(target.home + "/" + d)
    }
}

func shQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
func psQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }
/// sftp 批量模式（-b）的参数转义：外层双引号无效，且带盘符的 "C:/…" 在引号里也不被识别，
/// 所以统一改用反斜杠转义空白/引号，并把 Windows 盘符路径写成 /C:/… 形式。
func sftpQuote(_ s: String) -> String {
    var p = s
    if p.range(of: "^[A-Za-z]:/", options: .regularExpression) != nil { p = "/" + p }
    var out = ""
    for ch in p {
        if ch == "\\" || ch == "\"" || ch.isWhitespace { out.append("\\") }
        out.append(ch)
    }
    return out
}

// MARK: - 进程执行

struct RunResult {
    let status: Int32
    let out: String
    let err: String
    let timedOut: Bool
}

func toolPath(_ name: String) -> String {
    for dir in ["/usr/bin", "/bin", "/usr/sbin", "/sbin", "/opt/homebrew/bin"] {
        let p = dir + "/" + name
        if FileManager.default.isExecutableFile(atPath: p) { return p }
    }
    return "/usr/bin/" + name
}

func runProcess(_ exe: String, _ args: [String], stdin: String? = nil, timeout: TimeInterval = 120) -> RunResult {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent("chuanfile-\(UUID().uuidString)")
    try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    let outURL = tmp.appendingPathComponent("out")
    let errURL = tmp.appendingPathComponent("err")
    fm.createFile(atPath: outURL.path, contents: nil)
    fm.createFile(atPath: errURL.path, contents: nil)
    guard let outFH = try? FileHandle(forWritingTo: outURL), let errFH = try? FileHandle(forWritingTo: errURL) else {
        return RunResult(status: -1, out: "", err: "无法创建临时文件", timedOut: false)
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    env["LC_ALL"] = "en_US.UTF-8"
    env["LANG"] = "zh_CN.UTF-8"
    p.environment = env
    p.standardOutput = outFH
    p.standardError = errFH
    let inPipe: Pipe? = stdin != nil ? Pipe() : nil
    if let inPipe { p.standardInput = inPipe }
    do { try p.run() } catch {
        try? outFH.close(); try? errFH.close()
        return RunResult(status: -1, out: "", err: "启动失败：\(error.localizedDescription)", timedOut: false)
    }
    if let inPipe, let stdin {
        inPipe.fileHandleForWriting.write(stdin.data(using: .utf8) ?? Data())
        try? inPipe.fileHandleForWriting.close()
    }
    let lock = NSLock()
    var timedOut = false
    let timer = DispatchWorkItem {
        if p.isRunning {
            lock.lock(); timedOut = true; lock.unlock()
            p.terminate()
        }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
    p.waitUntilExit()
    timer.cancel()
    try? outFH.close(); try? errFH.close()
    let outData = (try? Data(contentsOf: outURL)) ?? Data()
    let errData = (try? Data(contentsOf: errURL)) ?? Data()
    lock.lock(); let to = timedOut; lock.unlock()
    return RunResult(status: p.terminationStatus,
                     out: String(decoding: outData, as: UTF8.self),
                     err: String(decoding: errData, as: UTF8.self),
                     timedOut: to)
}

func prettyErr(_ r: RunResult) -> String {
    if r.timedOut { return "操作超时" }
    var lines: [String] = []
    for l in (r.err + "\n" + r.out).split(whereSeparator: \.isNewline) {
        let s = l.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { continue }
        if s.hasPrefix("Warning: Permanently added") { continue }
        lines.append(s)
    }
    let s = lines.joined(separator: " | ")
    if s.isEmpty { return "退出码 \(r.status)" }
    return s.count > 400 ? String(s.prefix(400)) + "…" : s
}

// MARK: - SSH / SFTP 封装

func sshCommonArgs(target: TargetSpec) -> [String] {
    let key = expandTilde(target.keyPath)
    return ["-i", key,
            "-o", "IdentitiesOnly=yes",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=8",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=4",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "UserKnownHostsFile=\(NSHomeDirectory())/.ssh/known_hosts"]
}

func sshRun(target: TargetSpec, host: String, command: [String], stdin: String? = nil, timeout: TimeInterval = 60) -> RunResult {
    runProcess(toolPath("ssh"), sshCommonArgs(target: target) + ["\(target.user)@\(host)"] + command, stdin: stdin, timeout: timeout)
}

func encodedPSCommand(_ script: String) -> String {
    var data = script.data(using: .utf16LittleEndian) ?? Data()
    if data.starts(with: [0xFF, 0xFE]) { data = data.dropFirst(2) }
    return "powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + data.base64EncodedString()
}

func portOpen(host: String, port: Int = 22, timeout: Double = 2.0) -> Bool {
    let t = String(Int(timeout))
    let r = runProcess(toolPath("nc"), ["-z", "-G", t, "-w", t, host, String(port)], timeout: timeout + 2)
    return r.status == 0
}

// MARK: - 连接状态

enum TargetState: Equatable {
    case checking
    case online(String)
    case authFailed(host: String, reason: String)
    case offline
}

func checkTarget(_ target: TargetSpec) -> TargetState {
    for host in target.endpoints {
        guard portOpen(host: host) else { continue }
        let r = sshRun(target: target, host: host, command: ["exit 0"], timeout: 15)
        if r.status == 0 { return .online(host) }
        return .authFailed(host: host, reason: prettyErr(r))
    }
    return .offline
}

func hintText(target: TargetSpec, state: TargetState) -> String {
    switch state {
    case .checking:
        return L("Checking connection…", "正在检测连接…")
    case .online(let h):
        return L("Connected · \(h) · SSH key ready", "已连接 · \(h) · SSH 免密就绪")
    case .authFailed(let h, let reason):
        let low = reason.lowercased()
        if low.contains("host key") || low.contains("known_hosts") || low.contains("identification has changed") {
            return L("\(h) host key does not match this Mac (reinstalled?). Run in Terminal: ssh-keygen -R \(h), then click Refresh",
                     "\(h) 的主机密钥与本机记录不一致（可能重装过系统）。请在本机终端执行：ssh-keygen -R \(h) 后点「刷新连接」")
        }
        if target.os == "windows" {
            return L("\(h):22 reachable, but SSH auth failed — run the setup script in PowerShell (Admin) on Windows (see Help)",
                     "\(h):22 已通，但 SSH 认证失败 —— 需在 Windows 上用管理员 PowerShell 运行一次授权脚本（点「配置帮助」）")
        }
        return L("\(h):22 reachable, but this Mac's public key is not authorized on \(target.shortName) — run the one-time authorize command there (see Help)",
                 "\(h):22 已通，但本机公钥未被 \(target.shortName) 授权 —— 需在 \(target.shortName) 的终端里运行一次授权命令（点「配置帮助」）")
    case .offline:
        let eps = target.endpoints.joined(separator: " / ")
        if target.os == "windows" {
            return L("Cannot reach \(target.shortName) (\(eps):22) — check Tailscale is online and OpenSSH Server is enabled (see Help)",
                     "连不上 \(target.shortName)（\(eps):22）—— 确认 Tailscale 在线、目标机已开启 OpenSSH 服务器（点「配置帮助」）")
        }
        return L("Cannot reach \(target.shortName) (tried \(eps):22) — make sure it is online (Tailscale or same LAN) and this Mac's key is authorized (see Help)",
                 "连不上 \(target.shortName)（尝试了 \(eps):22）—— 确认电脑已开机联网（Tailscale 或同一局域网）并已授权本机公钥（点「配置帮助」）")
    }
}

// MARK: - 本地/远程 SHA256 清单

struct ManifestEntry { let key: String; let size: Int64; let hash: String }
struct Manifest { var entries: [ManifestEntry] }
struct TransferError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ m: String) { message = m }
}

func sha256Hex(ofFile url: URL) -> String? {
    guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? fh.close() }
    var hasher = SHA256()
    while true {
        let d: Data?
        do { d = try fh.read(upToCount: 1 << 20) } catch { return nil }
        guard let chunk = d, !chunk.isEmpty else { break }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// key = 相对「目标文件夹」的路径，例如 dirA/sub/file.txt（文件项则为 file.txt）
func localManifest(for item: URL) throws -> Manifest {
    let fm = FileManager.default
    let item = item.standardizedFileURL
    let name = item.lastPathComponent
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: item.path, isDirectory: &isDir) else {
        throw TransferError("本地文件不存在：\(item.path)")
    }
    var files: [(URL, String)] = []
    if isDir.boolValue {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let en = fm.enumerator(at: item, includingPropertiesForKeys: keys, options: []) else {
            throw TransferError("无法读取文件夹：\(item.path)")
        }
        let prefix = item.path.hasSuffix("/") ? item.path : item.path + "/"
        for case let u as URL in en {
            let v = try? u.resourceValues(forKeys: Set(keys))
            if v?.isSymbolicLink == true { continue }
            guard v?.isRegularFile == true else { continue }
            let full = u.standardizedFileURL.path
            guard full.hasPrefix(prefix) else { continue }
            files.append((u, name + "/" + String(full.dropFirst(prefix.count))))
        }
    } else {
        files.append((item, name))
    }
    files.sort { $0.1 < $1.1 }
    var entries: [ManifestEntry] = []
    for (u, key) in files {
        guard let h = sha256Hex(ofFile: u) else { throw TransferError("读取失败：\(u.path)") }
        let size = Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        entries.append(ManifestEntry(key: key, size: size, hash: h))
    }
    return Manifest(entries: entries)
}

func parseHashLines(_ out: String, windows: Bool, destFull: String) -> Manifest {
    var entries: [ManifestEntry] = []
    let destPrefix = (windows ? destFull.lowercased() : destFull) + "/"
    for raw in out.split(whereSeparator: \.isNewline) {
        let line = String(raw)
        guard line.count >= 66 else { continue }
        let hEnd = line.index(line.startIndex, offsetBy: 64)
        let hash = String(line[..<hEnd]).lowercased()
        guard hash.allSatisfy({ $0.isHexDigit }) else { continue }
        let pathStart = line.index(hEnd, offsetBy: 2)
        guard pathStart < line.endIndex || line.count == 66 else { continue }
        var p = String(line[pathStart...]).replacingOccurrences(of: "\\", with: "/")
        if p.hasPrefix("./") { p.removeFirst(2) }
        if windows {
            let lp = p.lowercased()
            guard lp.hasPrefix(destPrefix) else { continue }
            p = String(p.dropFirst(destPrefix.count))
        }
        entries.append(ManifestEntry(key: p, size: 0, hash: hash))
    }
    return Manifest(entries: entries)
}

struct VerifyResult {
    let ok: Bool
    let fileCount: Int
    let totalSize: Int64
    let problems: [String]
}

/// 以本地清单为准逐项比对（目标文件夹是合并覆盖，可能原本就有别的文件，不算失败）
func compareManifests(local: Manifest, remote: Manifest, caseInsensitive: Bool) -> VerifyResult {
    func norm(_ k: String) -> String { caseInsensitive ? k.lowercased() : k }
    var rmap: [String: String] = [:]
    for e in remote.entries { rmap[norm(e.key)] = e.hash }
    var problems: [String] = []
    var total: Int64 = 0
    for e in local.entries {
        total += e.size
        guard let rh = rmap[norm(e.key)] else { problems.append(L("missing on target: \(e.key)", "目标机缺少：\(e.key)")); continue }
        if rh != e.hash { problems.append(L("content differs: \(e.key)", "内容不一致：\(e.key)")) }
    }
    return VerifyResult(ok: problems.isEmpty, fileCount: local.entries.count, totalSize: total, problems: problems)
}

func fmtSize(_ bytes: Int64) -> String {
    let b = Double(bytes)
    if b < 1024 { return "\(bytes) B" }
    if b < 1024 * 1024 { return String(format: "%.1f KB", b / 1024) }
    if b < 1024 * 1024 * 1024 { return String(format: "%.1f MB", b / 1024 / 1024) }
    return String(format: "%.2f GB", b / 1024 / 1024 / 1024)
}

// MARK: - 发送流程

final class Sender {
    let target: TargetSpec
    let log: (String) -> Void

    init(target: TargetSpec, log: @escaping (String) -> Void) {
        self.target = target
        self.log = log
    }

    func send(items: [URL], destRaw: String) -> Bool {
        let started = Date()
        guard !items.isEmpty else { log(L("❌ Nothing to send", "❌ 没有要发送的文件")); return false }

        // 1. 找可达端点并确认免密
        guard let host = target.endpoints.first(where: { portOpen(host: $0) }) else {
            log("❌ " + hintText(target: target, state: .offline))
            return false
        }
        let probe = sshRun(target: target, host: host, command: ["exit 0"], timeout: 15)
        if probe.status != 0 {
            log("❌ " + hintText(target: target, state: .authFailed(host: host, reason: prettyErr(probe))))
            return false
        }
        let destFull = normalizeDest(destRaw, target: target)
        log(L("→ Target: \(target.shortName) · \(target.user)@\(host) · Folder: \(destFull)", "→ 目标：\(target.shortName) · \(target.user)@\(host) · 目标文件夹：\(destFull)"))

        // 2. 确保目标文件夹存在
        if let err = ensureDest(host: host, destFull: destFull) {
            log(L("❌ Failed to create target folder: \(err)", "❌ 创建目标文件夹失败：\(err)"))
            return false
        }

        // 3. 逐个发送并校验
        var okCount = 0
        for item in items {
            if sendOne(item: item, host: host, destFull: destFull) { okCount += 1 }
        }
        let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
        if okCount == items.count {
            log(L("🎉 All done: \(okCount)/\(items.count) item(s) verified, \(elapsed)s", "🎉 全部完成：\(okCount)/\(items.count) 项校验一致，总耗时 \(elapsed)s"))
            return true
        }
        log(L("⚠️ Finished: \(okCount) succeeded, \(items.count - okCount) failed, \(elapsed)s", "⚠️ 发送结束：成功 \(okCount) 项，失败 \(items.count - okCount) 项，耗时 \(elapsed)s"))
        return false
    }

    private func ensureDest(host: String, destFull: String) -> String? {
        if target.os == "windows" {
            let p = destFull.replacingOccurrences(of: "/", with: "\\")
            let ps = "New-Item -ItemType Directory -Force -Path \(psQuote(p)) | Out-Null"
            let r = sshRun(target: target, host: host, command: [encodedPSCommand(ps)], timeout: 30)
            return r.status == 0 ? nil : prettyErr(r)
        } else {
            let r = sshRun(target: target, host: host, command: ["sh", "-s"], stdin: "mkdir -p \(shQuote(destFull)) || exit 3\n", timeout: 30)
            return r.status == 0 ? nil : prettyErr(r)
        }
    }

    private func sendOne(item: URL, host: String, destFull: String) -> Bool {
        let t0 = Date()
        let name = item.lastPathComponent
        let local: Manifest
        do {
            local = try localManifest(for: item)
        } catch {
            log("❌ \(name)：\(error.localizedDescription)")
            return false
        }
        let totalBytes = local.entries.reduce(Int64(0)) { $0 + $1.size }
        log(L("⬆️ Sending \(name) (\(local.entries.count) file(s), \(fmtSize(totalBytes)))…", "⬆️ 发送 \(name)（\(local.entries.count) 个文件，\(fmtSize(totalBytes))）…"))

        // sftp 批量：cd 目标文件夹 → put -r（同名合并覆盖）
        let batch = "cd \(sftpQuote(destFull))\nput -r \(sftpQuote(item.standardizedFileURL.path))\n"
        let timeout = 180 + Double(totalBytes) / 200_000.0   // 预留 ≥180s，约按 200KB/s 下限估算
        let r = runProcess(toolPath("sftp"), sshCommonArgs(target: target) + ["-b", "-", "\(target.user)@\(host)"],
                           stdin: batch, timeout: timeout)
        if r.status != 0 {
            log(L("❌ Send failed: \(name): \(prettyErr(r))", "❌ 发送失败：\(name)：\(prettyErr(r))"))
            return false
        }

        log(L("🔍 Computing SHA256 on target and comparing…", "🔍 目标机计算 SHA256 并比对…"))
        let (remote, err) = remoteManifest(host: host, destFull: destFull, itemName: name)
        guard let remote else {
            log(L("❌ Remote verification failed: \(name): \(err)", "❌ 远程校验失败：\(name)：\(err)"))
            return false
        }
        let vr = compareManifests(local: local, remote: remote, caseInsensitive: target.os == "windows")
        let elapsed = String(format: "%.1f", Date().timeIntervalSince(t0))
        if vr.ok {
            log(L("✅ Verified: \(name) — \(vr.fileCount) file(s), \(fmtSize(vr.totalSize)), \(elapsed)s", "✅ 校验一致：\(name) — \(vr.fileCount) 个文件，\(fmtSize(vr.totalSize))，耗时 \(elapsed)s"))
            return true
        } else {
            log(L("⚠️ Verification mismatch: \(name) (\(elapsed)s)", "⚠️ 校验不一致：\(name)（耗时 \(elapsed)s）"))
            for p in vr.problems.prefix(15) { log("   · \(p)") }
            if vr.problems.count > 15 { log("   · …另有 \(vr.problems.count - 15) 处不一致") }
            return false
        }
    }

    private func remoteManifest(host: String, destFull: String, itemName: String) -> (Manifest?, String) {
        if target.os == "windows" {
            var winRoot = (destFull + "/" + itemName).replacingOccurrences(of: "/", with: "\\")
            while winRoot.hasSuffix("\\") && winRoot.count > 3 { winRoot.removeLast() }
            let ps = """
            $ErrorActionPreference = 'Stop'
            [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
            $root = \(psQuote(winRoot))
            try {
              if (Test-Path -LiteralPath $root -PathType Leaf) { $files = @(Get-Item -LiteralPath $root -Force) }
              else { $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force) }
            } catch { [Console]::Error.WriteLine($_.Exception.Message); exit 3 }
            foreach ($f in $files) {
              $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
              Write-Output ($h + '  ' + $f.FullName.Replace('\\', '/'))
            }
            """
            let r = sshRun(target: target, host: host, command: [encodedPSCommand(ps)], timeout: 1800)
            if r.status != 0 { return (nil, prettyErr(r)) }
            return (parseHashLines(r.out, windows: true, destFull: destFull), "")
        } else {
            let script = "cd \(shQuote(destFull)) || exit 3\nfind \(shQuote(itemName)) -type f -exec shasum -a 256 {} +\n"
            let r = sshRun(target: target, host: host, command: ["sh", "-s"], stdin: script, timeout: 1800)
            if r.status != 0 { return (nil, prettyErr(r)) }
            let m = parseHashLines(r.out, windows: false, destFull: destFull)
            if m.entries.isEmpty == false || r.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (m, "")
            }
            return (nil, "无法解析校验输出：\(r.out.prefix(200))")
        }
    }
}

// MARK: - 一次性配置脚本内容（与 setup/ 目录同步）

func windowsEnableScript(pubKey: String) -> String {
    let key = pubKey.isEmpty ? "__PUBKEY__" : pubKey
    return """
    # 在 Windows 上以【管理员身份】打开 PowerShell，运行本脚本一次：
    # 开启 OpenSSH 服务器，并授权本机（发送端）免密登录
    $ErrorActionPreference = 'Stop'
    $pubKey = '\(key)'

    # 1) 安装并启动 OpenSSH Server
    $cap = Get-WindowsCapability -Online | Where-Object { $_.Name -like 'OpenSSH.Server*' } | Select-Object -First 1
    if ($cap.State -ne 'Installed') { Add-WindowsCapability -Online -Name $cap.Name | Out-Null }
    Set-Service -Name sshd -StartupType Automatic
    Start-Service sshd

    # 2) 防火墙放行 22 端口
    if (-not (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)) {
      New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
    }

    # 3) 把发送端公钥写入管理员授权文件（管理员账号读 administrators_authorized_keys）
    $dir = Join-Path $env:ProgramData 'ssh'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $ak = Join-Path $dir 'administrators_authorized_keys'
    if ((-not (Test-Path $ak)) -or (-not (Select-String -Path $ak -SimpleMatch $pubKey -Quiet))) {
      Add-Content -Path $ak -Value $pubKey -Encoding ascii
    }
    icacls $ak /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null

    Get-Service sshd | Format-List Name,Status,StartType
    Get-NetTCPConnection -State Listen -LocalPort 22 -ErrorAction SilentlyContinue | Format-Table LocalAddress,LocalPort
    Write-Host '完成：Windows 已可免密接收文件。'
    """
}

func macAuthorizeScript(pubKey: String) -> String {
    let key = pubKey.isEmpty ? "__PUBKEY__" : pubKey
    return """
    #!/bin/sh
    # 在接收端 Mac 的「终端」里运行一次（不需要管理员权限）：授权发送端（本机）免密登录
    mkdir -p ~/.ssh && chmod 700 ~/.ssh
    KEY='\(key)'
    touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
    grep -qF "$KEY" ~/.ssh/authorized_keys || echo "$KEY" >> ~/.ssh/authorized_keys
    echo "已授权免密登录本机（authorized_keys）"
    """
}
