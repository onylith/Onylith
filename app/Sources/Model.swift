// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// What the app remembers: conversations, settings, and where they live on disk.
import Foundation
import SwiftUI

enum Product {
    static let name = "Onylith"
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development version"
}

struct Attachment: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var text: String
    var cut = false          // only the first part fitted
    var recognised = false   // read from a picture or a scan
    init(id: UUID = UUID(), name: String, text: String, cut: Bool = false, recognised: Bool = false) { self.id = id; self.name = name; self.text = text; self.cut = cut; self.recognised = recognised }
    init(from d: Decoder) throws { let c = try d.container(keyedBy: CodingKeys.self); id = try c.or(.id, UUID()); name = try c.or(.name, "document"); text = try c.or(.text, ""); cut = try c.or(.cut, false); recognised = try c.or(.recognised, false) }
}
/// Files written by an older version lack the newer fields: a missing one gets its usual value.
extension KeyedDecodingContainer { func or<T: Decodable>(_ k: Key, _ usual: T) throws -> T { try decodeIfPresent(T.self, forKey: k) ?? usual } }

struct Message: Codable, Identifiable, Equatable {
    enum Role: String, Codable { case user, assistant }
    enum End: String, Codable { case done, stopped, length, failed }
    var id = UUID()
    var role: Role
    var text: String
    var thought = ""
    var files: [Attachment] = []
    var end: End?
    var problem: String?
    var model: String?
    var speed: Double?       // tokens per second
    var tokens: Int?
    var dropped = 0          // how many earlier messages did not fit any more
    var lost: [String] = []  // documents among them
    init(id: UUID = UUID(), role: Role, text: String, thought: String = "", files: [Attachment] = [], end: End? = nil, problem: String? = nil, model: String? = nil, speed: Double? = nil, tokens: Int? = nil) {
        self.id = id; self.role = role; self.text = text; self.thought = thought; self.files = files; self.end = end; self.problem = problem; self.model = model; self.speed = speed; self.tokens = tokens
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self); id = try c.or(.id, UUID()); role = try c.decode(Role.self, forKey: .role); text = try c.or(.text, ""); thought = try c.or(.thought, ""); files = try c.or(.files, [])
        end = (try? c.decodeIfPresent(End.self, forKey: .end)) ?? nil; problem = try c.decodeIfPresent(String.self, forKey: .problem); model = try c.decodeIfPresent(String.self, forKey: .model); speed = try c.decodeIfPresent(Double.self, forKey: .speed); tokens = try c.decodeIfPresent(Int.self, forKey: .tokens); dropped = try c.or(.dropped, 0); lost = try c.or(.lost, [])
    }
    /// The text the model gets: the documents first, then the question.
    var forModel: String {
        files.map { "Document \"\($0.name)\"\($0.cut ? " (only the beginning)" : ""):\n\"\"\"\n\($0.text)\n\"\"\"\n\n" }.joined() + text
    }
}

struct Conversation: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var created = Date()
    var changed = Date()
    var messages: [Message] = []
    var thinking = false
    var temporary = false    // never written to disk
    var out: [UUID] = []     // questions that no longer fit and are left out, with their answers; see Desk.pack
    var readThinking: Bool?  // was thinking on when the model last read this chat? See Desk.readsAgain
    init() {}
    init(from d: Decoder) throws { let c = try d.container(keyedBy: CodingKeys.self); id = try c.decode(UUID.self, forKey: .id); title = try c.or(.title, ""); created = try c.or(.created, Date()); changed = try c.or(.changed, Date()); messages = try c.or(.messages, []); thinking = try c.or(.thinking, false); temporary = try c.or(.temporary, false); out = try c.or(.out, []); readThinking = try c.decodeIfPresent(Bool.self, forKey: .readThinking) }
    var shownTitle: String { title.isEmpty ? (temporary ? "Temporary chat" : "New chat") : title }
}

enum Tone: String, CaseIterable, Identifiable {
    case precise, normal, creative
    var id: String { rawValue }
    var label: String { ["precise": "Precise", "normal": "Normal", "creative": "Creative"][rawValue]! }
    var temperature: Double { ["precise": 0.2, "normal": 0.7, "creative": 1.0][rawValue]! }
}

/// Folders. Order: ONYLITH_HOME (tests), a folder "Onylith-data" next to the app (portable), Application Support. Folders and files with the Dutch names of earlier versions stay in use, see `named`.
enum Place {
    /// A folder or file of the app. Versions from before the app was in English used Dutch names: where only the old one is there, it stays in use. Nothing is ever moved or deleted.
    static func named(_ name: String, was old: String, in u: URL, folder: Bool = true) -> URL {
        let new = u.appendingPathComponent(name, isDirectory: folder), before = u.appendingPathComponent(old, isDirectory: folder), f = FileManager.default
        return !f.fileExists(atPath: new.path) && f.fileExists(atPath: before.path) ? before : new
    }
    /// The data folder next to the app, there or not.
    static func beside(_ u: URL) -> URL { named("Onylith-data", was: "Onylith-gegevens", in: u) }
    static func travels(_ home: URL) -> Bool { ["Onylith-data", "Onylith-gegevens"].contains(home.lastPathComponent) }
    /// The data travels with the app, for instance on an external disk.
    static let portable = ProcessInfo.processInfo.environment["ONYLITH_HOME"] == nil && travels(home)
    static let home: URL = {
        if let p = ProcessInfo.processInfo.environment["ONYLITH_HOME"] { return URL(fileURLWithPath: p, isDirectory: true) }
        let beside = Place.beside(Bundle.main.bundleURL.deletingLastPathComponent())
        if FileManager.default.fileExists(atPath: beside.path) { return beside }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(Product.name, isDirectory: true)
    }()
    static var chats: URL { named("Chats", was: "Gesprekken", in: home) }
    static var prompts: URL { named("Prepared", was: "Voorbereid", in: home) }
    static var models: URL { named("Models", was: "Modellen", in: home) }
    static var log: URL { home.appendingPathComponent("engine.log") }
    static var settings: URL { named("settings.json", was: "instellingen.json", in: home, folder: false) }
    static func make(_ u: URL) throws {
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

struct Settings: Codable, Equatable {
    var welcomed = false
    var model = ""                    // folder name of the chosen model
    var modelFolder = ""              // empty: Place.models
    var instructions = ""
    var tone = Tone.normal.rawValue
    var showSpeed = false
    var textSize = 14.0
    var rememberPrompts = true        // the engine may keep read text on the SSD
    var preferMemory = true           // Qwen4 prefers experts that are in memory: faster, but the words can differ
    var idleMinutes = 15              // 0: keep the model in memory
    var server = false                // let other programs use the engine
    var port = 8080
    var key = ""

    init() {}
    /// Every field may be missing: a newer app must be able to read older settings.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self); let z = Settings()
        welcomed = try c.decodeIfPresent(Bool.self, forKey: .welcomed) ?? z.welcomed
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? z.model
        modelFolder = try c.decodeIfPresent(String.self, forKey: .modelFolder) ?? z.modelFolder
        instructions = try c.decodeIfPresent(String.self, forKey: .instructions) ?? z.instructions
        tone = try c.decodeIfPresent(String.self, forKey: .tone) ?? z.tone
        showSpeed = try c.decodeIfPresent(Bool.self, forKey: .showSpeed) ?? z.showSpeed
        textSize = min(24, max(11, try c.decodeIfPresent(Double.self, forKey: .textSize) ?? z.textSize))
        rememberPrompts = try c.decodeIfPresent(Bool.self, forKey: .rememberPrompts) ?? z.rememberPrompts
        preferMemory = try c.decodeIfPresent(Bool.self, forKey: .preferMemory) ?? z.preferMemory
        idleMinutes = try c.decodeIfPresent(Int.self, forKey: .idleMinutes) ?? z.idleMinutes
        server = try c.decodeIfPresent(Bool.self, forKey: .server) ?? z.server
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? z.port
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? z.key
    }
    static func load() -> Settings { (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: Place.settings))) ?? Settings() }
    func save() throws {
        try Place.make(Place.home)
        try JSONEncoder.pretty.encode(self).write(to: Place.settings, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Place.settings.path)   // holds the key
    }
    var folder: URL { modelFolder.isEmpty ? Place.models : URL(fileURLWithPath: modelFolder, isDirectory: true) }
}

extension JSONEncoder {
    static var pretty: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e }
}
extension JSONDecoder {
    static var dated: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

/// One file per conversation, written in one move, so a crash never leaves half a file.
struct ChatFiles {
    var folder = Place.chats
    func url(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }
    func save(_ c: Conversation) throws {
        guard !c.temporary else { return }
        try Place.make(folder)
        try JSONEncoder.pretty.encode(c).write(to: url(c.id), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(c.id).path)
    }
    /// Every file, also those this version cannot read.
    func all() -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" } }
    func delete(_ id: UUID) throws { if FileManager.default.fileExists(atPath: url(id).path) { try FileManager.default.removeItem(at: url(id)) } }
    /// Returns what could be read, and the names of files that could not: those are left alone.
    func load() -> (chats: [Conversation], unreadable: [String]) {
        var good: [Conversation] = [], bad: [String] = []
        for u in all() {
            if let d = try? Data(contentsOf: u), let c = try? JSONDecoder.dated.decode(Conversation.self, from: d) { good.append(c) } else { bad.append(u.lastPathComponent) }
        }
        return (good.sorted { $0.changed > $1.changed }, bad)
    }
}

/// Text the engine has already read is kept on the SSD, to answer faster next time. It contains the conversations, so deleting a conversation clears it.
enum Prepared {
    static var pending: URL { Place.named(".wipe-prepared", was: ".voorbereid-wissen", in: Place.home, folder: false) }
    /// Of no use in a backup, and private: Time Machine leaves this folder out.
    static func prepare() throws { try Place.make(Place.prompts); var u = Place.prompts, v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v) }
    static func wipe() {
        let f = FileManager.default
        guard let e = f.enumerator(at: Place.prompts, includingPropertiesForKeys: nil) else { return }
        for case let u as URL in e where ["kv", "tmp"].contains(u.pathExtension) { try? f.removeItem(at: u) }
    }
    static func bytes() -> Int64 {
        guard let e = FileManager.default.enumerator(at: Place.prompts, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var n: Int64 = 0; for case let u as URL in e { n += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }; return n
    }
}
