import Foundation

func usage() {
    print("""
    用法：
      viewhub-cli status
          检测各目标电脑的连接状态
      viewhub-cli send <target-id> <folder> <local paths>...
          目标ID 来自配置文件 ~/Library/Application Support/ChuanFile/config.json 的 targets
          命令行发送（与桌面小工具同一套逻辑：sftp 上传 + 两端 SHA256 比对）
    """)
}

let arguments = CommandLine.arguments
let cfg = loadConfig()
applyLanguage(cfg.language ?? ProcessInfo.processInfo.environment["VIEWHUB_LANG"])
let resolved = resolvedTargets(cfg)

if arguments.count < 2 {
    usage()
    exit(1)
}

switch arguments[1] {
case "status":
    if resolved.isEmpty {
        print(L("No target computers configured: add targets to ~/Library/Application Support/ViewHub/config.json (see docs/config.example.json)",
                "尚未配置目标电脑：请在 ~/Library/Application Support/ViewHub/config.json 的 targets 里添加目标（见 docs/config.example.json）"))
        exit(1)
    }
    let sem = DispatchSemaphore(value: 0)
    let lock = NSLock()
    for t in resolved {
        DispatchQueue.global().async {
            let st = checkTarget(t)
            lock.lock()
            print("[\(t.id)] \(t.name)\n    \(hintText(target: t, state: st))")
            lock.unlock()
            sem.signal()
        }
    }
    for _ in resolved { sem.wait() }
    sem.signal()
case "send":
    guard arguments.count >= 5, let spec = resolved.first(where: { $0.id == arguments[2] }) else {
        usage()
        exit(1)
    }
    let items = arguments[4...].map { URL(fileURLWithPath: $0).standardizedFileURL }
    let sender = Sender(target: spec) { print($0) }
    let ok = sender.send(items: Array(items), destRaw: arguments[3])
    exit(ok ? 0 : 2)
default:
    usage()
    exit(1)
}
