import Cocoa
import Carbon.HIToolbox

// ChemFoam Hotkeys — a tiny background helper (no Dock icon) with system-wide shortcuts:
//   ⌃⌥⌘R  Start / restart ChemFoam, then copy the any-network link to the clipboard
//   ⌃⌥⌘S  Stop ChemFoam
//   ⌃⌥⌘L  Copy the current link to the clipboard
// Global hotkeys use Carbon's RegisterEventHotKey, which needs no Accessibility permission.

setvbuf(stdout, nil, _IOLBF, 0)

let projectDir = ProcessInfo.processInfo.environment["CHEMFOAM_DIR"]
    ?? FileManager.default.currentDirectoryPath
let workQueue = DispatchQueue(label: "com.chemfoam.hotkeys.work")
var isBusy = false

// MARK: - Helpers

@discardableResult
func runScript(_ name: String, timeout: TimeInterval = 180) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    process.arguments = [projectDir + "/" + name]
    process.currentDirectoryURL = URL(fileURLWithPath: projectDir)
    // Output goes to a temp file (not a pipe): daemons started by start.sh must never be able to
    // hold our reader open, and we only wait for the script itself, with a hard timeout.
    let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("chemfoam-hotkeys-\(UUID().uuidString).log")
    FileManager.default.createFile(atPath: outURL.path, contents: nil)
    guard let outHandle = try? FileHandle(forWritingTo: outURL) else { return "" }
    defer { try? FileManager.default.removeItem(at: outURL) }
    process.standardOutput = outHandle
    process.standardError = outHandle
    process.standardInput = FileHandle.nullDevice
    do {
        try process.run()
    } catch {
        return "failed to run \(name): \(error.localizedDescription)"
    }
    let deadline = Date().addingTimeInterval(timeout)
    while process.isRunning && Date() < deadline { usleep(100_000) }
    if process.isRunning { process.terminate() }
    try? outHandle.close()
    return (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
}

struct Links {
    var internet: String?
    var lan: String?
    var running: Bool
}

func currentLinks() -> Links {
    let out = runScript("status.sh", timeout: 20)
    func find(_ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)),
              let range = Range(match.range, in: out) else { return nil }
        return String(out[range])
    }
    return Links(
        internet: find("https://[a-z0-9-]+\\.trycloudflare\\.com/\\?k=[0-9a-f]+"),
        lan: find("http://[0-9.]+:3000/\\?k=[0-9a-f]+"),
        running: out.contains("ACTIVE")
    )
}

func copyToClipboard(_ text: String) {
    DispatchQueue.main.sync {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

func notify(_ title: String, _ message: String, sound: String = "Glass") {
    print("[\(title)] \(message)")
    let esc = { (s: String) in s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
    let script = "display notification \"\(esc(message))\" with title \"\(esc(title))\" sound name \"\(sound)\""
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", script]
    try? p.run()
}

func openSettings(_ anchor: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["x-apple.systempreferences:com.apple.preference.security?\(anchor)"]
    try? p.run()
}

/// A new trycloudflare address takes a little while to resolve worldwide. Wait until it answers.
func waitUntilReachable(_ url: String, timeout: TimeInterval = 75) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = ["-s", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "8", url]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            p.waitUntilExit()
            let code = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if code == "200" { return true }
        }
        sleep(3)
    }
    return false
}

// MARK: - Actions

/// True when the ChemFoam host process is alive and its most recent capture attempt succeeded.
func hostIsHealthy() -> Bool {
    let check = Process()
    check.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    check.arguments = ["-x", "chemfoam-host"]
    check.standardOutput = FileHandle.nullDevice
    guard (try? check.run()) != nil else { return false }
    check.waitUntilExit()
    guard check.terminationStatus == 0 else { return false }
    let log = (try? String(contentsOfFile: "/tmp/chemfoam-host.log", encoding: .utf8)) ?? ""
    guard let started = log.range(of: "capture started", options: .backwards) else { return false }
    let failures = ["declined", "Failed to start capture", "Restart failed"].compactMap { log.range(of: $0, options: .backwards) }
    return failures.allSatisfy { $0.lowerBound < started.lowerBound }
}

func tunnelProcessAlive() -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    p.arguments = ["-f", "cloudflared tunnel --no-autoupdate --url http://localhost:"]
    p.standardOutput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

func isReachable(_ url: String) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    p.arguments = ["-s", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "6", url]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) == "200"
}

func startChemFoam() {
    // Already running and healthy → keep it (and its link) instead of restarting.
    // (A brand-new tunnel address can take a minute to resolve worldwide, so "healthy" means the
    // processes are alive — not that the address already answers.)
    let existing = currentLinks()
    print("[check] running=\(existing.running) internet=\(existing.internet != nil) lan=\(existing.lan != nil) hostHealthy=\(hostIsHealthy()) tunnelAlive=\(tunnelProcessAlive())")
    if existing.running, hostIsHealthy(), let link = existing.internet ?? existing.lan,
       existing.internet == nil || tunnelProcessAlive() {
        copyToClipboard(link)
        if existing.internet == nil || isReachable(link) {
            notify("ChemFoam is already running ✅", "Link copied to clipboard (unchanged).")
        } else {
            notify("ChemFoam is running ✅", "Link copied. It's brand new — waiting for it to go live…", sound: "Pop")
            if waitUntilReachable(link) {
                notify("ChemFoam is ready 🌍", "Any-network link copied to clipboard. Paste it on your other device.")
            }
        }
        return
    }

    notify("ChemFoam", "Starting…", sound: "Pop")
    // Started directly by this helper, so macOS checks Screen Recording / Accessibility against
    // "ChemFoam Hotkeys" (approve it once in System Settings → Privacy & Security).
    runScript("start.sh")

    // Wait for the server and the internet tunnel to come up
    var links = currentLinks()
    for _ in 0..<30 where !(links.running && links.internet != nil) {
        sleep(2)
        links = currentLinks()
    }
    guard links.running else {
        notify("ChemFoam", "Failed to start — run ./start.sh in Terminal to see why.", sound: "Basso")
        return
    }

    // Copy the NEW link right away (the previous one stops working after a restart)
    if let link = links.internet ?? links.lan { copyToClipboard(link) }

    // Confirm screen capture actually works
    var healthy = false
    for _ in 0..<12 {
        if hostIsHealthy() { healthy = true; break }
        sleep(1)
    }
    if !healthy {
        notify("ChemFoam can't see the screen",
               "Turn on “ChemFoam” in Screen & System Audio Recording (if it's already on, switch it off and on again), then press ⌃⌥⌘R.", sound: "Basso")
        openSettings("Privacy_ScreenCapture")
        return
    }

    let hostLog = (try? String(contentsOfFile: "/tmp/chemfoam-host.log", encoding: .utf8)) ?? ""
    if hostLog.contains("Accessibility Control Access: NOT GRANTED") {
        notify("ChemFoam needs Accessibility",
               "Viewing works, but to click/type turn on “ChemFoam” in Accessibility, then press ⌃⌥⌘S and ⌃⌥⌘R.", sound: "Basso")
        openSettings("Privacy_Accessibility")
    }
    if let internet = links.internet {
        notify("ChemFoam", "Running — new link copied. Waiting for it to go live…", sound: "Pop")
        if waitUntilReachable(internet) {
            notify("ChemFoam is ready 🌍", "Any-network link copied to clipboard. Paste it on your other device.")
        } else {
            notify("ChemFoam", "Running, link copied — it may take another minute to work from other networks.", sound: "Submarine")
        }
    } else {
        notify("ChemFoam is ready", "Same-Wi-Fi link copied (internet tunnel unavailable).")
    }
}

func stopChemFoam() {
    runScript("stop.sh", timeout: 30)
    notify("ChemFoam stopped", "Remote access is off.", sound: "Bottle")
}

func copyLink() {
    let links = currentLinks()
    guard links.running else {
        notify("ChemFoam", "Not running — press ⌃⌥⌘R to start.", sound: "Basso")
        return
    }
    if let link = links.internet ?? links.lan {
        copyToClipboard(link)
        if !hostIsHealthy() {
            notify("ChemFoam", "Link copied, but the Mac screen isn't being captured — press ⌃⌥⌘R.", sound: "Basso")
        } else {
            notify("ChemFoam", links.internet != nil ? "Any-network link copied to clipboard." : "Same-Wi-Fi link copied to clipboard.")
        }
    }
}

func perform(_ id: UInt32) {
    workQueue.async {
        guard !isBusy else {
            notify("ChemFoam", "Busy — please wait a moment.", sound: "Basso")
            return
        }
        isBusy = true
        defer { isBusy = false }
        switch id {
        case 1: startChemFoam()
        case 2: stopChemFoam()
        case 3: copyLink()
        default: break
        }
    }
}

// MARK: - Hotkey registration

var hotKeyRefs: [EventHotKeyRef?] = []

func registerHotKey(id: UInt32, keyCode: Int, label: String) {
    var ref: EventHotKeyRef?
    let hotKeyID = EventHotKeyID(signature: OSType(0x4348_464D), id: id) // 'CHFM'
    let modifiers = UInt32(cmdKey | optionKey | controlKey)
    let status = RegisterEventHotKey(UInt32(keyCode), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
    if status == noErr {
        hotKeyRefs.append(ref)
        print("Registered ⌃⌥⌘\(label)")
    } else {
        print("⚠️ Could not register ⌃⌥⌘\(label) (status \(status)) — another app may be using it")
    }
}

var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
    var hotKeyID = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    perform(hotKeyID.id)
    return noErr
}, 1, &eventSpec, nil, nil)

registerHotKey(id: 1, keyCode: kVK_ANSI_R, label: "R (start)")
registerHotKey(id: 2, keyCode: kVK_ANSI_S, label: "S (stop)")
registerHotKey(id: 3, keyCode: kVK_ANSI_L, label: "L (copy link)")

print("ChemFoam Hotkeys running for \(projectDir)")
// Never let macOS quietly quit this windowless background helper
ProcessInfo.processInfo.disableAutomaticTermination("ChemFoam hotkeys must stay registered")
ProcessInfo.processInfo.disableSuddenTermination()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon, no menu bar
app.run()
