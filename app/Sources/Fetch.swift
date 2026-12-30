// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Fetching a model, only when the user presses the button. The same way of working as tools/get_model.py, so either can finish what the other began:
// models.json says exactly which files belong to a model (size and SHA-256); everything is collected in .get-NAME; a folder moves to its place only when it is whole and undamaged.
import CryptoKit
import Foundation

struct Offer: Identifiable, Equatable {
    struct Piece: Equatable { var path: String; var size: Int64; var sha: String }
    var id: String, main: String, repo: String, revision: String, license: String, pieces: [Piece]
    var bytes: Int64 { pieces.reduce(0) { $0 + $1.size } }
    var folders: [String] { Set(pieces.map { $0.path.components(separatedBy: "/")[0] }).sorted() }
    /// The list that came with the app. Nothing at all when one line of it is not as it should be.
    static let all: [Offer] = Bundle.main.url(forResource: "models", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.map(read) ?? []
    static let first = "qwen4"      // the one to begin with
    static func read(_ d: Data) -> [Offer] {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Any]] else { return [] }
        var r: [Offer] = []
        for (id, x) in j where x["trial"] as? Bool != true {      // a trial model is only for `./onylith get`
            guard let main = x["main"] as? String, let repo = x["repo"] as? String, let rev = x["revision"] as? String, let f = x["files"] as? [String: [Any]], !f.isEmpty else { return [] }
            var p: [Piece] = []
            for (path, v) in f {
                guard path.wholeMatch(of: #/[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+/#) != nil, !path.contains(".."), v.count == 2, let n = (v[0] as? NSNumber)?.int64Value, n > 0, let s = v[1] as? String, s.wholeMatch(of: #/[0-9a-f]{64}/#) != nil else { return [] }
                p.append(Piece(path: path, size: n, sha: s))
            }
            r.append(Offer(id: id, main: main, repo: repo, revision: rev, license: x["license"] as? String ?? "", pieces: p.sorted { ($0.size, $0.path) < ($1.size, $1.path) }))      // small ones first: a problem shows at once
        }
        return r.sorted { ($0.id == first ? "" : $0.id) < ($1.id == first ? "" : $1.id) }
    }
}

@MainActor final class Fetcher: ObservableObject {
    enum State: Equatable { case idle, checking, running, waiting(String), failed(String), done }
    @Published private(set) var state = State.idle
    @Published private(set) var offer: Offer?
    @Published private(set) var got: Int64 = 0
    @Published private(set) var speed = 0.0               // bytes per second, over the last ten seconds
    let host: String; var pause: Double                   // seconds before the first new try; the tests make it short
    var finished: ((Offer) -> Void)?
    private var job: Task<Void, Never>?, turn = 0          // turn: only the last start may change what the screen shows
    private var marks: [(Date, Int64)] = []
    nonisolated static let spare: Int64 = 5_000_000_000   // stays free for macOS and for saved prompts

    init(host: String = "https://huggingface.co", pause: Double = 2) { self.host = host; self.pause = pause }
    var active: Bool { switch state { case .checking, .running, .waiting: true; default: false } }
    var left: Double? { speed > 1e4 ? Double((offer?.bytes ?? 0) - got) / speed : nil }

    nonisolated static func work(_ o: Offer, _ own: URL) -> URL { own.appendingPathComponent(".get-" + o.main, isDirectory: true) }
    nonisolated static func here(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? -1 }
    nonisolated static func complete(_ folder: String, _ own: URL) -> Bool { here(own.appendingPathComponent(folder + "/index.json")) >= 0 }
    /// Is the whole model there? A model without its draft model still has something to fetch.
    nonisolated static func have(_ o: Offer, _ own: URL) -> Bool { o.folders.allSatisfy { complete($0, own) } }
    /// What an earlier try left behind, in bytes.
    nonisolated static func begun(_ o: Offer, _ own: URL) -> Int64 {
        let w = work(o, own); return o.pieces.reduce(0) { n, p in let whole = here(w.appendingPathComponent(p.path)); return n + max(0, whole >= 0 ? whole : here(w.appendingPathComponent(p.path + ".part"))) }
    }
    static func discard(_ o: Offer, _ own: URL) throws {
        let w = work(o, own); guard FileManager.default.fileExists(atPath: w.path) else { return }
        let lock = Darwin.open(own.path, O_RDONLY | O_CLOEXEC); defer { if lock >= 0 { close(lock) } }; guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Trouble.taken }; try FileManager.default.removeItem(at: w)
    }

    func start(_ o: Offer, into own: URL) {
        guard !active else { return }
        offer = o; state = .checking; got = 0; speed = 0; marks = []; turn += 1
        let before = job, host = host, first = pause, mine = turn
        job = Task {
            await before?.value                                      // an earlier one may still be closing its file
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Downloading a model"); defer { ProcessInfo.processInfo.endActivity(awake) }
            do {
                try await Worker(offer: o, own: own, host: host, pause: first) { [weak self] n in Task { @MainActor in self?.news(n, mine) } }.run()
                try Task.checkCancellation(); guard mine == turn else { return }; got = o.bytes; state = .done; finished?(o)
            } catch { guard mine == turn else { return }; state = Task.isCancelled || error is CancellationError ? .idle : .failed((error as? Trouble)?.errorDescription ?? error.localizedDescription) }
        }
    }
    func stop() { job?.cancel(); if active { state = .idle } }
    func settle() async { await job?.value }
    #if CHECKS
    func pose(_ o: Offer, _ s: State, _ n: Int64, _ v: Double) { offer = o; state = s; got = n; speed = v }      // for the pictures
    #endif

    enum News { case checking, at(Int64), waiting(String) }
    private func news(_ n: News, _ from: Int) {
        guard from == turn, active, job?.isCancelled == false else { return }      // news from just before the user pressed Pause
        switch n {
        case .checking: state = .checking
        case .waiting(let why): state = .waiting(why); marks = []; speed = 0
        case .at(let n):
            if state != .running { state = .running }; got = n
            marks.append((Date(), n)); while let f = marks.first, marks.count > 2, marks.last!.0.timeIntervalSince(f.0) > 10 { marks.removeFirst() }
            if let a = marks.first, let b = marks.last, b.0.timeIntervalSince(a.0) > 1 { speed = max(0, Double(b.1 - a.1) / b.0.timeIntervalSince(a.0)) }
        }
    }

    enum Trouble: LocalizedError, Equatable {
        case taken, room(Int64), incomplete(String), damaged(String), gone(Int), write(String), connection(String)
        var errorDescription: String? {
            switch self {
            case .taken: "This model is already being downloaded, in another window or in Terminal. Wait until that is done, or stop it there."
            case .room(let n): "There is not enough room on the disk. Free up another \(size(n)), then try again."
            case .incomplete(let f): "The folder \"\(f)\" is already there, but it is not complete. Move it away or delete it, then try again."
            case .damaged(let f): "\(f) arrived damaged twice. Try again later."
            case .gone(let c): "The model could not be found on the server (error \(c)). Perhaps there is a newer version of \(Product.name)."
            case .write(let why): "The model could not be written to the disk: \(why)"
            case .connection(let why): "The connection keeps failing (\(why)). What is already here is kept, so you can go on later."
            }
        }
        private func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    }
}

/// Does the work, away from the screen.
private struct Worker: Sendable {
    let offer: Offer, own: URL, host: String, pause: Double, tell: @Sendable (Fetcher.News) -> Void
    typealias Trouble = Fetcher.Trouble

    func run() async throws {
        let f = FileManager.default, work = Fetcher.work(offer, own)
        do { try f.createDirectory(at: own, withIntermediateDirectories: true) } catch { throw Trouble.write(error.localizedDescription) }
        let lock = Darwin.open(own.path, O_RDONLY | O_CLOEXEC); guard lock >= 0 else { throw Trouble.write(String(cString: strerror(errno))) }; defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Trouble.taken }      // the same lock as ./onylith get
        let todo = offer.pieces.filter { !Fetcher.complete($0.path.components(separatedBy: "/")[0], own) }, folders = Set(todo.map { $0.path.components(separatedBy: "/")[0] })
        for d in folders where f.fileExists(atPath: own.appendingPathComponent(d).path) { throw Trouble.incomplete(d) }
        // Which version this half download belongs to. Without that, or with another one, a file that seemed finished is checked again: the same size says little.
        let mark = work.appendingPathComponent("revision")
        do {
            if !todo.isEmpty { try f.createDirectory(at: work, withIntermediateDirectories: true); var w = work, v = URLResourceValues(); v.isExcludedFromBackup = true; try? w.setResourceValues(v) }
            if !todo.isEmpty, (try? String(contentsOf: mark, encoding: .utf8)) != offer.revision {
                for p in todo { let u = work.appendingPathComponent(p.path); if Fetcher.here(u) >= 0, rename(u.path, u.path + ".part") != 0 { throw Trouble.write(String(cString: strerror(errno))) } }
                try offer.revision.write(to: mark, atomically: true, encoding: .utf8)
            }
        } catch let e as Trouble { throw e } catch { throw Trouble.write(error.localizedDescription) }
        var total = offer.bytes - todo.reduce(0) { $0 + $1.size }, need: Int64 = 0      // what is there counts as fetched
        func short() -> Int64 {      // bytes too few on this disk for all that is still to come
            need = 0; for p in todo { let u = work.appendingPathComponent(p.path); if Fetcher.here(u) != p.size { need += p.size - min(p.size, max(0, Fetcher.here(URL(fileURLWithPath: u.path + ".part")))) } }
            guard let free = (try? f.attributesOfFileSystem(forPath: own.path))?[.systemFreeSize] as? NSNumber else { return 0 }; return need + Fetcher.spare - free.int64Value
        }
        for p in todo where Fetcher.here(work.appendingPathComponent(p.path)) == p.size { total += p.size }
        let few = short(); if few > 0 { throw Trouble.room(few) }
        for p in todo {
            let u = work.appendingPathComponent(p.path); if Fetcher.here(u) == p.size { continue }
            do { try f.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true) } catch { throw Trouble.write(error.localizedDescription) }
            do { try await fetch(p, to: u, base: total) } catch Trouble.room { throw Trouble.room(max(1_000_000, short())) }; total += p.size; tell(.at(total))
        }
        do {
            for d in folders.sorted(by: { ($0 == offer.main ? 1 : 0, $0) < ($1 == offer.main ? 1 : 0, $1) }) {      // the draft model first, so that the model never stands there without it
                var u = own.appendingPathComponent(d, isDirectory: true); try f.moveItem(at: work.appendingPathComponent(d), to: u)
                var v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v)      // many gigabytes that can always be fetched again
            }
            try? f.removeItem(at: work)
        } catch { throw Trouble.write(error.localizedDescription) }
    }

    private func fetch(_ p: Offer.Piece, to: URL, base: Int64) async throws {
        let part = URL(fileURLWithPath: to.path + ".part"); var fails = 0, again = 0, before = max(0, Fetcher.here(part)), sum: (SHA256, Int64)?
        while true {
            try Task.checkCancellation()
            do {
                let pull = Pull(piece: p, url: address(p), part: part, known: sum, tell: { tell($0 < 0 ? .checking : .at(base + $0)) }); defer { sum = pull.reached }
                try await pull.run()
                if rename(part.path, to.path) != 0 { throw Trouble.write(String(cString: strerror(errno))) }; return
            } catch Pull.Stop.damaged {
                try? FileManager.default.removeItem(at: part); before = 0; sum = nil; again += 1; if again > 1 { throw Trouble.damaged(p.path) }
            } catch Pull.Stop.connection(let why) {
                let n = max(0, Fetcher.here(part)); fails = n > before ? 1 : fails + 1; before = n      // as long as something comes in, it keeps trying
                if fails > 8 { throw Trouble.connection(why) }
                let s = min(60, pause * pow(2, Double(fails - 1))); tell(.waiting(why)); try await Task.sleep(nanoseconds: UInt64(s * 1e9))
            }
        }
    }
    private func address(_ p: Offer.Piece) -> URL { URL(string: "\(host)/\(offer.repo)/resolve/\(offer.revision)/\(p.path)")! }
}

/// One request: goes on where the file stops, writes and adds up as it comes in.
private final class Pull: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Stop: Error { case damaged, connection(String) }
    private let piece: Offer.Piece, url: URL, part: URL, tell: (Int64) -> Void
    private var sum = SHA256(), n: Int64 = 0, fd: Int32 = -1, told = Date.distantPast, why: Error?, done: CheckedContinuation<Void, Error>?, end: Result<Void, Error>?, lock = NSLock()
    private let known: (SHA256, Int64)?      // the sum so far, from the try before this one: then the file does not have to be read again
    var reached: (SHA256, Int64)? { n > 0 ? (sum, n) : nil }
    init(piece: Offer.Piece, url: URL, part: URL, known: (SHA256, Int64)?, tell: @escaping (Int64) -> Void) { self.known = known; self.piece = piece; self.url = url; self.part = part; self.tell = tell }
    deinit { if fd >= 0 { close(fd) } }
    private func wrong() -> Fetcher.Trouble { errno == ENOSPC ? .room(piece.size - n) : .write(String(cString: strerror(errno))) }

    func run() async throws {
        fd = Darwin.open(part.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644); guard fd >= 0 else { throw wrong() }
        if lseek(fd, 0, SEEK_END) > piece.size { ftruncate(fd, 0) }; lseek(fd, 0, SEEK_SET)
        if let known, Fetcher.here(part) == known.1 { sum = known.0; n = known.1; lseek(fd, 0, SEEK_END) }
        var b = [UInt8](repeating: 0, count: 1 << 22), last = Date()
        while true { try Task.checkCancellation(); let k = read(fd, &b, b.count); if k < 0 { throw wrong() }; if k == 0 { break }; sum.update(data: b[0..<k]); n += Int64(k); if Date().timeIntervalSince(last) > 0.5 { last = Date(); tell(-1) } }      // what is already here
        if n < piece.size {
            var q = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60); q.setValue("onylith", forHTTPHeaderField: "User-Agent"); q.setValue("identity", forHTTPHeaderField: "Accept-Encoding"); if n > 0 { q.setValue("bytes=\(n)-", forHTTPHeaderField: "Range") }
            let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.urlCache = nil; c.timeoutIntervalForResource = 7 * 86400; let line = OperationQueue(); line.maxConcurrentOperationCount = 1
            let s = URLSession(configuration: c, delegate: self, delegateQueue: line), t = s.dataTask(with: q); defer { s.finishTasksAndInvalidate() }
            try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in lock.lock(); let e = end; if e == nil { done = k }; lock.unlock(); if let e { k.resume(with: e) } else { t.resume() } } } onCancel: { t.cancel() }
        }
        fsync(fd)      // the contents before the name
        if sum.finalize().map({ String(format: "%02x", $0) }).joined() != piece.sha { throw Stop.damaged }
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler go: @escaping (URLSession.ResponseDisposition) -> Void) {
        let h = r as? HTTPURLResponse, code = h?.statusCode ?? 0
        if [401, 403, 404, 410].contains(code) { why = Fetcher.Trouble.gone(code); go(.cancel); return }
        guard code == 200 || code == 206 else { why = Stop.connection("error \(code)"); go(.cancel); return }
        if n > 0 && code == 200 { ftruncate(fd, 0); lseek(fd, 0, SEEK_SET); sum = SHA256(); n = 0 }      // this server cannot go on halfway
        else if n > 0, h?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(n)-") != true { why = Stop.connection("the server sent another part than asked"); go(.cancel); return }
        go(.allow)
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        guard why == nil else { return }
        let d = d.prefix(Int(min(Int64(d.count), piece.size - n))); if d.isEmpty { return }      // never more than belongs to it
        let whole = d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in var at = 0; while at < b.count { let k = write(fd, b.baseAddress! + at, b.count - at); if k <= 0 { return false }; at += k }; return true }
        guard whole else { why = wrong(); t.cancel(); return }
        sum.update(data: d); n += Int64(d.count); if Date().timeIntervalSince(told) > 0.25 { told = Date(); tell(n) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        let r: Result<Void, Error>
        if let why { r = .failure(why) } else if (e as? URLError)?.code == .cancelled { r = .failure(CancellationError()) }
        else if let e { r = .failure(Stop.connection(e.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: ".")))) }
        else if n < piece.size { r = .failure(Stop.connection("the connection was broken")) } else { r = .success(()) }
        lock.lock(); let k = done; done = nil; end = r; lock.unlock(); k?.resume(with: r)      // it can end before anyone waits for it
    }
}
