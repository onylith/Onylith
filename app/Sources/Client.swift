// Onylith (c) 2026. Source-available, NOT open source: no copying into other work, no AI training. See LICENSE; parts of others: THIRD_PARTY.md
// Talks to the engine: one question, a stream of small pieces back.
import Darwin
import Foundation

enum Limits {
    static let context = 16384
    static let answer = 4096                 // room kept for the answer (and thinking)
    static let fileTokens = 9000             // room for documents in one question
    /// A careful guess for documents; the engine counts exactly and tells when it is too much.
    static func tokens(_ s: String) -> Int { s.utf8.count / 3 + 4 }
}

struct Figures: Equatable { var prompt = 0, cached = 0, out = 0; var readSeconds = 0.0, writeSeconds = 0.0; var speed: Double { writeSeconds > 0 && out > 1 ? Double(out) / writeSeconds : 0 } }

enum Piece: Equatable { case text(String), thought(String), end(String), figures(Figures) }

enum ClientError: LocalizedError {
    case tooLong(have: Int, room: Int), refused(String), broken
    var errorDescription: String? {
        switch self {
        case .tooLong: "This is too long to read in one go. Make the document or the question shorter."
        case .refused(let m): m.contains("too large") ? "This is too large to read in one go. Make the document or the question shorter." : "The model could not process this question. Try again, or start a new chat."
        case .broken: "The model stopped before the answer was finished. Try again."
        }
    }
}

enum Client {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral          // nothing in caches or cookies
        c.connectionProxyDictionary = [:]                  // never through a proxy
        c.timeoutIntervalForRequest = 900; c.timeoutIntervalForResource = 7200
        return URLSession(configuration: c)
    }()
    static func healthy(_ port: Int, _ mark: String) async -> Bool {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!); r.timeoutInterval = 2
        guard let (d, a) = try? await session.data(for: r), (a as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["instance"] as? String == mark
    }
    /// Does anything answer on this port? A program that listens on all addresses does not stop us from opening the port next to it, so opening it proves too little.
    static func taken(_ port: Int) async -> Bool {
        await Task.detached {
            let s = socket(AF_INET, SOCK_STREAM, 0); guard s >= 0 else { return false }; defer { close(s) }
            var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = in_port_t(UInt16(port)).bigEndian; a.sin_addr.s_addr = UInt32(0x7f000001).bigEndian
            return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }
        }.value
    }
    static func body(_ messages: [[String: String]], think: Bool, temperature: Double, store: Bool, max: Int, reserve: Int) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["messages": messages, "stream": true, "stream_options": ["include_usage": true], "temperature": temperature, "store": store,
                                                    "max_tokens": max, "reserve": reserve, "chat_template_kwargs": ["enable_thinking": think]] as [String: Any])
    }
    static func ask(port: Int, key: String, body: Data) -> AsyncThrowingStream<Piece, Error> {
        AsyncThrowingStream { out in
            let t = Task {
                do {
                    var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!)
                    r.httpMethod = "POST"; r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                    let (bytes, answer) = try await session.bytes(for: r)
                    if (answer as? HTTPURLResponse)?.statusCode != 200 {
                        var d = Data(); for try await b in bytes { d.append(b); if d.count > 100_000 { break } }
                        throw problem(d)
                    }
                    var complete = false
                    var line = Data()      // not bytes.lines: that also ends a line at U+2028, U+2029 and U+0085, which may stand inside an answer
                    for try await b in bytes {
                        if b != 10 { line.append(b); continue }
                        if line.last == 13 { line.removeLast() }
                        let whole = line; line.removeAll(keepingCapacity: true); guard whole.starts(with: Data("data: ".utf8)) else { continue }
                        let rest = Data(whole.dropFirst(6)); if rest == Data("[DONE]".utf8) { complete = true; break }
                        for p in parse(rest) { out.yield(p) }
                    }
                    if !complete { throw ClientError.broken }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in t.cancel() }
        }
    }
    static func problem(_ d: Data) -> ClientError {
        let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], m = (j?["error"] as? [String: Any])?["message"] as? String ?? "unknown error"
        let n = m.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        return m.hasPrefix("the conversation is") && n.count == 2 ? .tooLong(have: n[0], room: n[1]) : .refused(m)
    }
    static func parse(_ d: Data) -> [Piece] {
        guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [] }
        var r: [Piece] = []
        for c in j["choices"] as? [[String: Any]] ?? [] {
            let x = c["delta"] as? [String: Any]
            if let t = x?["reasoning_content"] as? String, !t.isEmpty { r.append(.thought(t)) }
            if let t = x?["content"] as? String, !t.isEmpty { r.append(.text(t)) }
            if let e = c["finish_reason"] as? String { r.append(.end(e)) }
        }
        if let t = j["timings"] as? [String: Any], let u = j["usage"] as? [String: Any] {
            func n(_ k: String) -> Double { (t[k] as? NSNumber)?.doubleValue ?? 0 }
            r.append(.figures(Figures(prompt: (u["prompt_tokens"] as? NSNumber)?.intValue ?? 0, cached: Int(n("cache_n")), out: Int(n("predicted_n")), readSeconds: n("prompt_ms") / 1000, writeSeconds: n("predicted_ms") / 1000)))
        }
        return r
    }
}
