// - agent-chrome: each agent its own Chrome — a clone of one agent profile, driven over CDP

import Foundation

let help = """
agent-chrome — your own Chrome: a clone of the agent profile (its extensions, bookmarks, logins), driven over CDP

  agent-chrome open [<url>] [--desktop [--with <command>]]
                                          your Chrome, in the background; prints its CDP address
                                          --desktop: on a macOS Desktop of its own, the user sent back to theirs
                                          --with: a command started there too, detached — a window of yours beside Chrome
                                          open again: the same Chrome, <url> in a new tab
  agent-chrome close [--no-lock]          your Chrome closed, its clone and Desktop gone
                                          --no-lock: the screen not waited for — the user's own act, right after their click
  agent-chrome status                     every agent's Chrome
  agent-chrome login <url>                the agent profile itself, opened for the user to log in — for every agent from then on
  agent-chrome base [--force]             the agent profile made anew from the user's Chrome: extensions, bookmarks — its logins lost

  --who <name>   whose Chrome: $AGENT_CHROME_WHO, else "default"

Driving it — Playwright over CDP, never the user's mouse or keyboard:

  from playwright.sync_api import sync_playwright
  with sync_playwright() as playwright:
      page = playwright.chromium.connect_over_cdp("<address>").contexts[0].pages[-1]

Never bring a window or tab to the front — no `bring_to_front()`, no `new_page()`: either switches the user to your Desktop
  * a new tab: `agent-chrome open <url>`, in the background — the last of `contexts[0].pages`

A site asks to log in: the user logs in, never you — no password typed
  * for this run alone: in your window
  * for every agent: `agent-chrome login <url>`, then `close` and `open` again

"""

let home = FileManager.default.homeDirectoryForCurrentUser
let root = home.appendingPathComponent("Library/Application Support/agent-chrome")
let base = root.appendingPathComponent("base")
let userProfile = home.appendingPathComponent("Library/Application Support/Google/Chrome")
let chromeFlags = [
    "--no-first-run",
    "--no-default-browser-check",
    "--disable-backgrounding-occluded-windows",
    "--disable-renderer-backgrounding",
    "--disable-background-timer-throttling",
]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("agent-chrome: \(message)\n".data(using: .utf8)!)
    exit(1)
}

@discardableResult
func shell(_ arguments: [String]) -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    process.standardOutput = output
    try! process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

// - A profile cloned: APFS, instant, no space taken till it changes; another Chrome's locks dropped

func clone(_ source: URL, to target: URL) {
    try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard clonefile(source.path, target.path, 0) == 0 else { fail("\(source.path) not cloned: \(String(cString: strerror(errno)))") }
    for name in ["SingletonLock", "SingletonSocket", "SingletonCookie", "DevToolsActivePort"] {
        try? FileManager.default.removeItem(at: target.appendingPathComponent(name))
    }
}

// - An agent's Chrome: its clone, its CDP address once up

struct Run {
    let who: String
    var directory: URL { root.appendingPathComponent("runs/\(who)") }
    var desktopFile: URL { root.appendingPathComponent("runs/\(who).desktop") }

    var address: String? {
        guard let port = (try? String(contentsOf: directory.appendingPathComponent("DevToolsActivePort"), encoding: .utf8))?.split(separator: "\n").first,
              (try? Data(contentsOf: URL(string: "http://localhost:\(port)/json/version")!)) != nil
        else { return nil }
        return "http://localhost:\(port)"
    }

    func newTab(_ url: String, window: Bool = false) {
        // - In the background: a tab brought front would switch the user to its Desktop

        let version = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(string: "\(address!)/json/version")!)) as! [String: Any]
        let socket = URLSession.shared.webSocketTask(with: URL(string: version["webSocketDebuggerUrl"] as! String)!)
        socket.resume()
        let message = try! JSONSerialization.data(withJSONObject: ["id": 1, "method": "Target.createTarget", "params": ["url": url, "newWindow": window, "background": true]])
        let done = DispatchSemaphore(value: 0)
        socket.send(.string(String(decoding: message, as: UTF8.self))) { _ in socket.receive { _ in done.signal() } }
        done.wait()
        socket.cancel()
    }
}

// - Desktops: CGS for their ids, Mission Control's accessibility for adding and removing

@_silgen_name("CGSMainConnectionID") func CGSMainConnectionID() -> Int32
@_silgen_name("CGSCopyManagedDisplaySpaces") func CGSCopyManagedDisplaySpaces(_ connection: Int32) -> CFArray

func spaces() -> (current: Int, all: [Int]) {
    let display = (CGSCopyManagedDisplaySpaces(CGSMainConnectionID()) as! [[String: Any]])[0]
    return (
        (display["Current Space"] as! [String: Any])["ManagedSpaceID"] as! Int,
        (display["Spaces"] as! [[String: Any]]).map { $0["ManagedSpaceID"] as! Int }
    )
}

func missionControl(_ body: String) {
    // - Opened — again where a Desktop switch swallowed it — `body` run over its Desktops bar `bar`

    shell(["osascript", "-e", """
        tell application "System Events" to tell process "Dock"
            repeat 3 times
                if exists group "Mission Control" then exit repeat
                do shell script "open -b com.apple.exposelauncher"
                repeat 20 times
                    if exists group "Mission Control" then exit repeat
                    delay 0.1
                end repeat
            end repeat
            delay 0.5
            set bar to group "Spaces Bar" of group 1 of group "Mission Control"
            \(body)
        end tell
        """])
}

func goTo(_ space: Int) {
    // - ⌃← or ⌃→, as many Desktops as lie between

    let (current, all) = spaces()
    guard let to = all.firstIndex(of: space), let from = all.firstIndex(of: current) else { return }
    for _ in 0..<abs(to - from) {
        shell(["osascript", "-e", "tell application \"System Events\" to key code \(to < from ? 123 : 124) using control down"])
        Thread.sleep(forTimeInterval: 0.4)
    }
}

let held = ProcessInfo.processInfo.environment["AGENT_CHROME_HELD"] != nil

func underScreenLock(_ arguments: [String]) -> Never {
    // - Run again under mac-queue's screen lock

    setenv("AGENT_CHROME_HELD", "1", 1)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["mac-queue", "screen", "--who", "agent-chrome:\(who)", "--", CommandLine.arguments[0]] + arguments
    try! process.run()
    process.waitUntilExit()
    exit(process.terminationStatus)
}

// - The commands

func open(_ run: Run, url: String?, desktop: Bool, with command: String?) {
    // - Up already: a new tab

    if let address = run.address {
        if let url { run.newTab(url) }
        print(address)
        return
    }

    // - Its clone, a Desktop of its own where asked — the user's origin kept

    guard FileManager.default.fileExists(atPath: base.path) else { fail("no agent profile — `agent-chrome base`") }
    try? FileManager.default.removeItem(at: run.directory)
    clone(base, to: run.directory)
    let origin = spaces().current
    if desktop {
        missionControl("""
            click (first button of bar whose description is "add desktop")
            delay 0.5
            perform action "AXPress" of last button of list 1 of bar
            """)
        Thread.sleep(forTimeInterval: 1)  // the animation into it
        try! String(spaces().current).write(to: run.desktopFile, atomically: true, encoding: .utf8)
    }

    // - Chrome, its CDP port its own; no window at start — a started one takes the user's focus — its window opened in the background

    shell(["open", "-g", "-na", "Google Chrome", "--args", "--user-data-dir=\(run.directory.path)", "--remote-debugging-port=0", "--no-startup-window"] + chromeFlags)
    for _ in 0..<150 where run.address == nil { Thread.sleep(forTimeInterval: 0.2) }
    guard let address = run.address else { fail("Chrome not up in 30 s") }
    run.newTab(url ?? "about:blank", window: true)

    // - The user back on their Desktop

    if desktop {
        if let command {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", command]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try! process.run()
        }
        Thread.sleep(forTimeInterval: 1)  // the windows drawn there first
        goTo(origin)
    }
    print(address)
}

func close(_ run: Run) {
    // - Chrome quit, its clone gone

    let pattern = "MacOS/Google Chrome --user-data-dir=\(run.directory.path) "
    shell(["pkill", "-f", pattern])
    for _ in 0..<50 where !shell(["pgrep", "-f", pattern]).isEmpty { Thread.sleep(forTimeInterval: 0.2) }
    try? FileManager.default.removeItem(at: run.directory)

    // - Its Desktop removed, by id

    guard let id = (try? String(contentsOf: run.desktopFile, encoding: .utf8)).flatMap({ Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else { return }
    if let index = spaces().all.firstIndex(of: id) {
        missionControl("""
            perform action "AXRemoveDesktop" of button \(index + 1) of list 1 of bar
            delay 0.5
            key code 53
            """)
    }
    try? FileManager.default.removeItem(at: run.desktopFile)
}

func status() {
    let runs = root.appendingPathComponent("runs")
    for who in ((try? FileManager.default.contentsOfDirectory(atPath: runs.path)) ?? []).filter({ !$0.hasSuffix(".desktop") }).sorted() {
        let run = Run(who: who)
        let desktop = FileManager.default.fileExists(atPath: run.desktopFile.path) ? ", its own Desktop" : ""
        print("\(who): \(run.address ?? "down")\(desktop)")
    }
}

func makeBase(force: Bool) {
    if FileManager.default.fileExists(atPath: base.path) {
        guard force else { fail("the agent profile is there, its logins with it — `--force` to make it anew") }
        try! FileManager.default.removeItem(at: base)
    }
    clone(userProfile, to: base)
}

// - The command line

var arguments = Array(CommandLine.arguments.dropFirst())

func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    defer { arguments.removeSubrange(index...index + 1) }
    return arguments[index + 1]
}

let who = option("--who") ?? ProcessInfo.processInfo.environment["AGENT_CHROME_WHO"] ?? "default"
let command = option("--with")
let flags = Set(arguments.filter { $0.hasPrefix("--") })
let positional = arguments.filter { !$0.hasPrefix("--") }

switch positional.first {
case "open":
    if flags.contains("--desktop") && !held {
        underScreenLock(Array(CommandLine.arguments.dropFirst()))
    }
    open(Run(who: who), url: positional.dropFirst().first, desktop: flags.contains("--desktop"), with: command)
case "close":
    let run = Run(who: who)
    if FileManager.default.fileExists(atPath: run.desktopFile.path) && !held && !flags.contains("--no-lock") {
        underScreenLock(Array(CommandLine.arguments.dropFirst()))
    }
    close(run)
case "status":
    status()
case "login":
    guard let url = positional.dropFirst().first else { fail("agent-chrome login <url>") }
    shell(["open", "-na", "Google Chrome", "--args", "--user-data-dir=\(base.path)"] + chromeFlags + [url])
case "base":
    makeBase(force: flags.contains("--force"))
default:
    print(help, terminator: "")
}
