// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// The engine runs as a program of its own; this starts it, watches it and stops it.
import Foundation
import Darwin

struct ModelInfo: Identifiable, Equatable {
    var id: String            // folder name
    var folder: URL
    var name: String
    var summary: String
    var note: String
    var bytes: Int64
    var memory: Double        // GB in use while it works, measured on a 16 GB Mac; the models with experts take more on a larger one
    var family: String        // which tokenizer it needs
    static let known: [String: (name: String, summary: String, note: String, memory: Double)] = [
        "gemma26-heretic": ("Gemma 4 26B", "Quick and good at Dutch", "The best choice for everyday chats and for texts in Dutch.", 11.7),
        "qwen4-unbound": ("Qwen4 35B", "Smartest: math, code and long texts", "Larger than the memory of a Mac with 16 GB. It fetches part of itself from the SSD while it works.", 11.7),
        "ornith9-uncensored": ("Ornith 1.5 9B", "Easy on memory", "Leaves room for other apps. Good for code, less good at math.", 7.6),
        "mistral5-unbound": ("Mistral 5 Nano 95B", "By far the largest model", "Much larger than the memory, on most Macs it reads from the SSD all the time. Always thinks briefly before it answers. Reading long texts takes longer than with the other models.", 11.7),
        "minicpm5-unbound": ("MiniCPM5 15B", "Shortest wait, for English and code", "Weak at Dutch and math.", 9.4),
    ]
    /// Reads the folder; half copied models and helper models are left out.
    static func find(in folder: URL) -> [ModelInfo] {
        let f = FileManager.default, folder = folder.resolvingSymlinksInPath()      // a link to another disk is fine too
        let dirs = ((try? f.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        return dirs.compactMap { d -> ModelInfo? in
            let id = d.lastPathComponent
            guard !["-draft", "-flash", "-check"].contains(where: { id.hasSuffix($0) }), let data = try? Data(contentsOf: d.appendingPathComponent("index.json")),
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], f.fileExists(atPath: d.appendingPathComponent("fixed.bin").path) else { return nil }
            let text = (j["arch"] as? [String: Any])?["text"] as? String ?? "gemma"
            var n: Int64 = 0
            for u in (try? f.contentsOfDirectory(at: d, includingPropertiesForKeys: [.fileSizeKey])) ?? [] { n += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
            let k = known[id]
            return ModelInfo(id: id, folder: d, name: k?.name ?? id, summary: k?.summary ?? "Your own model", note: k?.note ?? "", bytes: n, memory: k?.memory ?? 0, family: text)
        }.sorted { rank($0.id) < rank($1.id) }
    }
    static func rank(_ id: String) -> Int { ["gemma26-heretic", "qwen4-unbound", "ornith9-uncensored", "mistral5-unbound", "minicpm5-unbound"].firstIndex(of: id) ?? 99 }
    var tokenizer: String { ["chatml4": "tokenizer-qwen4.bin", "chatml": "tokenizer-qwen.bin", "minicpm5": "tokenizer-minicpm5.bin", "mistral5": "tokenizer-mistral5.bin"][family] ?? "tokenizer.bin" }
    /// The small guessing model that belongs to it, if it is there.
    var helper: URL? {
        let base = id.contains("-") ? String(id[..<id.lastIndex(of: "-")!]) : id, up = folder.deletingLastPathComponent()
        for h in [id + "-draft", base + "-draft", base + "-flash"] { let u = up.appendingPathComponent(h); if FileManager.default.fileExists(atPath: u.appendingPathComponent("index.json").path) { return u } }
        return nil
    }
}

enum EngineError: LocalizedError {
    case noEngine, noTokenizer(String), stopped(String), portTaken(Int), slow
    var errorDescription: String? {
        switch self {
        case .noEngine: "A part of the app is missing. Install \(Product.name) again."
        case .noTokenizer(let n): "This model needs the file \(n), and that is not in the app. Install \(Product.name) again."
        case .stopped(let why): why
        case .portTaken(let p): "Port \(p) is already in use by another app. Choose another port in Settings > Other apps."
        case .slow: "Loading is taking longer than two minutes. Close other heavy apps and try again."
        }
    }
}

@MainActor final class Engine: ObservableObject {
    enum State: Equatable { case off, loading, ready, failed(String) }
    @Published private(set) var state = State.off
    @Published private(set) var model: ModelInfo?
    private(set) var port = 0
    private(set) var key = ""
    private var process: Process?
    private var starting: Task<Void, Error>?
    private var serial = 0

    /// Where the engine and its Metal source live: inside the app, or a folder given for tests.
    static let parts: URL = ProcessInfo.processInfo.environment["ONYLITH_PARTS"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Bundle.main.resourceURL!.appendingPathComponent("engine", isDirectory: true)

    struct Options: Equatable { var remember = true; var port = 0; var key = ""; var prefer = true }
    private(set) var options = Options()
    private var ending: Task<Void, Never>?

    /// Makes sure this model is ready. Two callers at once wait for the same start.
    func ensure(_ m: ModelInfo, _ o: Options) async throws {
        if m == model, o == options {
            if state == .ready { return }
            if starting != nil { return try await wait(serial) }
        }
        starting?.cancel()
        serial += 1; let mine = serial
        model = m; options = o; state = .loading
        starting = Task {
            do { try await self.launch(m, o, mine); if mine == serial { starting = nil } }
            catch { if mine == serial { starting = nil; state = error is CancellationError ? .off : .failed(error.localizedDescription) }; throw error }
        }
        try await wait(mine)
    }
    /// Waits for a start without holding on to it: whoever presses Stop is free at once, the loading itself goes on.
    private func wait(_ mine: Int) async throws {
        while mine == serial, state == .loading { try await Task.sleep(nanoseconds: 40_000_000) }
        try Task.checkCancellation(); guard mine == serial else { throw CancellationError() }
        if case .failed(let why) = state { throw EngineError.stopped(why) }; if state != .ready { throw CancellationError() }
    }

    private func launch(_ m: ModelInfo, _ o: Options, _ mine: Int) async throws {
        await end()                                    // two models at once do not fit in memory
        try Task.checkCancellation()
        let exe = Self.parts.appendingPathComponent("bin/engine"), words = Self.parts.appendingPathComponent(m.tokenizer)
        guard FileManager.default.isExecutableFile(atPath: exe.path) else { throw EngineError.noEngine }
        guard FileManager.default.fileExists(atPath: words.path) else { throw EngineError.noTokenizer(m.tokenizer) }
        if o.port > 0, await Client.taken(o.port) || !Self.free(o.port) { throw EngineError.portTaken(o.port) }
        try Task.checkCancellation()                   // the check above takes a moment
        port = o.port > 0 ? o.port : Self.anyPort()
        key = o.key.isEmpty ? UUID().uuidString : o.key
        try Place.make(Place.home); if o.remember { try Prepared.prepare() }
        FileManager.default.createFile(atPath: Place.log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let log = try FileHandle(forWritingTo: Place.log), p = Process()
        p.executableURL = exe; p.currentDirectoryURL = Self.parts
        p.arguments = ["serve", "--model", m.folder.path, "--tokenizer", words.path, "--draft", m.helper?.path ?? "off", "--port", "\(port)", "--ctx", "\(Limits.context(m.id))", "--parent", "\(getpid())"]
            + (o.remember ? ["--store", Place.prompts.appendingPathComponent(m.id).path, "--store-gb", "\(Limits.saved(m.id))"] : ["--store-gb", "0"])
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("ENGINE_") || $0.key == "ENGINE_MEMORY" }; env["ENGINE_KEY"] = key; if !o.prefer { env["ENGINE_LEAN"] = "0" }; let mark = UUID().uuidString; env["ENGINE_INSTANCE"] = mark; p.environment = env
        p.standardOutput = log; p.standardError = log; p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { [weak self] q in Task { @MainActor in self?.ended(q) } }
        try p.run(); try? log.close(); process = p
        let limit = Date().addingTimeInterval(120)
        while true {
            try Task.checkCancellation()
            if !p.isRunning { throw EngineError.stopped(Self.reason()) }
            if await Client.healthy(port, mark) { break }          // surely ours, not another program on this port
            if Date() > limit { await end(); throw EngineError.slow }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if mine == serial { state = .ready }
    }

    private func ended(_ p: Process) {
        guard p === process else { return }            // one we stopped ourselves
        process = nil
        if state == .ready { state = .failed(Self.reason()) }
    }

    /// Stops the engine and waits until its memory is free again.
    func end() async {
        if let p = process {
            process = nil; let before = ending
            ending = Task.detached {                    // not cancelled along with whoever asked for it
                await before?.value; if p.isRunning { p.terminate() }
                for i in 0..<200 where p.isRunning { if i == 60 { kill(p.processIdentifier, SIGKILL) }; try? await Task.sleep(nanoseconds: 50_000_000) }
            }
        }
        await ending?.value
    }
    func unload() async { serial += 1; starting?.cancel(); starting = nil; state = .off; await end() }
    /// When the app quits: no time to wait. The engine also watches the app itself (--parent).
    func quit() { if let p = process, p.isRunning { p.terminate() } }

    /// The last words of the engine, in words a person can act on.
    static func reason(_ text: String? = nil) -> String {
        let t = (text ?? (try? String(contentsOf: Place.log, encoding: .utf8)) ?? "").suffix(3000)
        if t.contains("another Onylith engine") { return "Another Onylith engine is running, and two do not fit in the memory of this Mac. Close the other one first (for example in Terminal), then try again." }
        if t.contains("not enough memory: this model") { return "Other programs hold too much memory. Close other AI programs, such as Ollama or LM Studio, or restart the Mac, and try again." }
        if t.contains("Insufficient Memory") || t.contains("OutOfMemory") { return "There is too little free memory. Close other apps, or choose a model that uses less memory, and try again." }
        if t.contains("cannot listen on port") { return "The port is already in use by another app." }
        if ["missing weight", "no experts.bin", "no ngram.bin", "no index.json", "missing tensor", "books.bin", "expert file"].contains(where: { t.contains($0) }) { return "The files of this model are not complete. Copy the model again." }
        if t.contains("the GPU does not answer") { return "The graphics chip is not responding. Restart the Mac and try again." }
        return "The model stopped unexpectedly. Try again. If it keeps going wrong, restart the Mac or choose another model."
    }

    static func anyPort() -> Int { bound(0) ?? 18088 }
    static func free(_ p: Int) -> Bool { bound(p) != nil }
    private static func bound(_ p: Int) -> Int? {
        let s = socket(AF_INET, SOCK_STREAM, 0); guard s >= 0 else { return nil }; defer { close(s) }
        var on: Int32 = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = in_port_t(UInt16(p)).bigEndian; a.sin_addr.s_addr = UInt32(0x7f000001).bigEndian
        var n = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, n) == 0 && listen(s, 1) == 0 && getsockname(s, $0, &n) == 0 } }
        return ok ? Int(UInt16(bigEndian: a.sin_port)) : nil
    }
}
