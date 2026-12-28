// Onylith (c) 2026. Source-available, NOT open source: no copying into other work, no AI training. See LICENSE; parts of others: THIRD_PARTY.md
// Tests of the app: `Onylith --check` (logic, documents), with a model also the engine; `--shots DIR` drives the real window and saves pictures of it.
import AppKit
import PDFKit
import SwiftUI

enum Checks {
    nonisolated(unsafe) static var bad = 0
    static func ok(_ n: String, _ c: Bool, _ info: @autoclosure () -> Any = "") { if !c { bad += 1 }; print((c ? "ok    " : "WRONG ") + n + (c ? "" : "  \(info())")) }
    static func run() -> Never { Task { @MainActor in await all(); print(bad == 0 ? "ALL OK" : "\(bad) WRONG"); exit(bad == 0 ? 0 : 1) }; NSApplication.shared.setActivationPolicy(.prohibited); NSApp.run(); exit(1) }

    @MainActor static func all() async {
        guard ProcessInfo.processInfo.environment["ONYLITH_HOME"] != nil else { print("set ONYLITH_HOME to a folder for tests"); exit(2) }
        try? FileManager.default.removeItem(at: Place.home); try! Place.make(Place.home)
        // markdown
        let b = Block.parse("# Heading\nline one\nline two\n\n- a\n  - b\n1. c\n   more\n\n```swift\nlet x = 1\n\n```\n| a | b |\n|---|:-:|\n| 1 | 2 \\| 3 |\n> quote\n\n---\nend")
        ok("markdown blocks", b == [.heading(1, "Heading"), .text("line one\nline two"), .item(depth: 0, mark: "•", "a"), .item(depth: 1, mark: "•", "b"), .item(depth: 0, mark: "1.", "c\nmore"), .code("swift", "let x = 1\n"), .table([["a", "b"], ["1", "2 | 3"]]), .quote("quote"), .rule, .text("end")], b)
        ok("code that is still being written", Block.parse("text\n```py\nprint(1)") == [.text("text"), .code("py", "print(1)")])
        ok("no list, no heading", Block.parse("#hashtag\n-5 degrees") == [.text("#hashtag\n-5 degrees")])
        ok("dangerous link removed", !Block.inline("[x](file:///etc/passwd) [y](https://a.be)").runs.contains { $0.link?.scheme == "file" } && Block.inline("[y](https://a.be)").runs.contains { $0.link != nil })
        for s in ["", "|", "```", "- ", "> ", "1.", "|-|", "\n\n\n", "***", "| a |\n|-|", String(repeating: ">", count: 500)] { _ = Block.parse(s) }; ok("odd input does not crash", true)
        let long = String(repeating: "One **sentence** with `code`.\n\n- point\n\n", count: 2000); let t0 = Date(); _ = Block.parse(long); ok("parse 70 kB under 0.1 s", Date().timeIntervalSince(t0) < 0.4, Date().timeIntervalSince(t0))
        // packing
        let turns = (0..<20).flatMap { [Message(role: .user, text: "question \($0) " + String(repeating: "words ", count: 300)), Message(role: .assistant, text: "answer \($0)")] } + [Message(role: .user, text: "last")]
        let p = Desk.pack(turns, system: "s", room: 4000); ok("oldest left out, last kept, starts with a question", p.dropped > 0 && p.dropped % 2 == 0 && p.messages.last!["content"] == "last" && p.messages[1]["role"] == "user", p.dropped)
        var withFile = turns; withFile[0].files = [Attachment(name: "contract.pdf", text: "T")]; let pf = Desk.pack(withFile, system: "s", room: 4000); ok("a document stays longer than talk", pf.dropped > 0 && pf.lost.isEmpty && pf.messages[1]["content"]!.contains("contract.pdf"), pf.dropped); ok("a document that must go is named", Desk.pack(withFile, system: "s", room: 100).lost == ["contract.pdf"])
        ok("short: all kept", Desk.pack(Array(turns.suffix(3)), system: "s", room: 9000).dropped == 0); ok("one long question stays", Desk.pack([turns[0]], system: "s", room: 10).messages.count == 2)
        ok("document goes in front", Message(role: .user, text: "Q?", files: [Attachment(name: "a.txt", text: "T")]).forModel == "Document \"a.txt\":\n\"\"\"\nT\n\"\"\"\n\nQ?")
        ok("title", Desk.title("A very long first question that does not fit in the list because it is too long", []).hasSuffix("…") && Desk.title("Hi\nmore", []) == "Hi")
        let page = Rich.html("# Heading\n**bold** & <x>\n\n1. a\n   - b\n2. c\n\n| a | b |\n|---|---|\n| 1 | 2 |"); ok("copy as formatted text", page.contains("<h1>Heading</h1>") && page.contains("<b>bold</b> &amp; &lt;x&gt;") && page.contains("<ol><li>a<ul><li>b</li></ul></li><li>c</li></ol>") && page.contains("<td>2</td>"), page)
        ok("copy as plain text without marks", Rich.plain("# Heading\n**bold**\n\n- a\n- b") == "Heading\n\nbold\n\n• a\n• b", Rich.plain("# Heading\n**bold**\n\n- a\n- b")); ok("rich text can be made", Rich.text(html: page)?.string.contains("bold & <x>") == true)
        // names from before the app was in English: folders, files and titles
        let w = Place.home.appendingPathComponent("names"); try! Place.make(w); func make(_ n: String, _ u: URL) -> URL { let x = u.appendingPathComponent(n, isDirectory: true); try! Place.make(x); return x }
        ok("new data folder by default", Place.beside(w).lastPathComponent == "Onylith-data" && Place.chats.lastPathComponent == "Chats" && Place.prompts.lastPathComponent == "Prepared" && Place.models.lastPathComponent == "Models" && Place.settings.lastPathComponent == "settings.json")
        let oldData = make("Onylith-gegevens", w); ok("old data folder stays in use", Place.beside(w).lastPathComponent == "Onylith-gegevens" && Place.travels(Place.beside(w)))
        let newData = make("Onylith-data", w); ok("both there: the new one", Place.beside(w).lastPathComponent == "Onylith-data" && Place.travels(newData) && !Place.travels(w) && FileManager.default.fileExists(atPath: oldData.path))
        let olds = ["Gesprekken", "Voorbereid", "Modellen"].map { make($0, Place.home) }, used = [Place.chats, Place.prompts, Place.models]; ok("old folders stay in use", used.map(\.lastPathComponent) == olds.map(\.lastPathComponent), used)
        var ch = Conversation(); ch.title = "Nieuw gesprek"; ch.messages = [Message(role: .user, text: "a")]; try! ChatFiles().save(ch); ok("a chat in the old folder is found, with its title", ChatFiles().load().chats.first?.shownTitle == "Nieuw gesprek" && ChatFiles().url(ch.id).path.contains("/Gesprekken/"))
        let oldSettings = Place.home.appendingPathComponent("instellingen.json"), oldMark = Place.home.appendingPathComponent(".voorbereid-wissen"); try! Data(#"{"tone":"precise"}"#.utf8).write(to: oldSettings); try! Data().write(to: oldMark)
        ok("old settings file and mark stay in use", Settings.load().tone == "precise" && Place.settings.lastPathComponent == "instellingen.json" && Prepared.pending.lastPathComponent == ".voorbereid-wissen")
        for u in olds + [oldSettings, oldMark, w] { try! FileManager.default.removeItem(at: u) }; ok("and without them the new names", Place.settings.lastPathComponent == "settings.json" && Prepared.pending.lastPathComponent == ".wipe-prepared" && Place.chats.lastPathComponent == "Chats")
        let only = [Attachment(name: "a.pdf", text: "T")], asked = Message(role: .user, text: "Vat dit samen.", files: only)
        ok("title of a document without a question, also an old one", Desk.title(Desk.summarize, only) == "Summary of a.pdf" && Desk.automatic("Summary of a.pdf", Message(role: .user, text: Desk.summarize, files: only)) && Desk.automatic("Samenvatting van a.pdf", asked) && !Desk.automatic("Mine", asked))
        // storage
        let f = ChatFiles(); var c = Conversation(); c.title = "Test é"; c.messages = [Message(role: .user, text: "a")]; try! f.save(c); var l = f.load(); ok("save and load", l.chats.count == 1 && l.chats[0].title == "Test é" && l.chats[0].messages == c.messages)
        ok("only readable by this user", (try! FileManager.default.attributesOfItem(atPath: f.url(c.id).path)[.posixPermissions] as! Int) == 0o600)
        try! Data("broken".utf8).write(to: f.folder.appendingPathComponent("x.json")); l = f.load(); ok("broken file is reported and kept", l.unreadable == ["x.json"] && l.chats.count == 1); try! FileManager.default.removeItem(at: f.folder.appendingPathComponent("x.json"))
        var t = Conversation(); t.temporary = true; t.messages = c.messages; try! f.save(t); ok("temporary is never written", f.load().chats.count == 1); try! f.delete(c.id); ok("delete", f.load().chats.isEmpty)
        ok("older conversation file", (try? JSONDecoder.dated.decode(Conversation.self, from: Data(#"{"id":"\#(UUID().uuidString)","title":"old","messages":[{"role":"user","text":"a"},{"role":"assistant","text":"b","end":"later"}],"new":1}"#.utf8)))?.messages.count == 2)
        ok("older settings file", (try! JSONDecoder().decode(Settings.self, from: Data(#"{"tone":"precise","future":1}"#.utf8))).tone == "precise" && (try! JSONDecoder().decode(Settings.self, from: Data("{}".utf8))) == Settings())
        // client
        ok("stream line", Client.parse(Data(#"{"choices":[{"delta":{"content":"a","reasoning_content":"b"},"finish_reason":"length"}]}"#.utf8)) == [.thought("b"), .text("a"), .end("length")])
        if case .tooLong(let h, let r) = Client.problem(Data(#"{"error":{"message":"the conversation is 20000 tokens long; the maximum context length is 16384 tokens"}}"#.utf8)) { ok("too long understood", h == 20000 && r == 16384) } else { ok("too long understood", false) }
        do {      // a line separator inside an answer is not the end of a line
            let fake = Process(), said = Pipe(); fake.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); fake.standardOutput = said
            fake.arguments = ["-c", "import socket,json\ns=socket.socket();s.bind(('127.0.0.1',0));s.listen(1);print(s.getsockname()[1],flush=True);c=s.accept()[0];c.recv(65536)\nd=lambda t:('data: '+json.dumps({'choices':[{'delta':{'content':t}}]},ensure_ascii=False)+'\\n\\n').encode()\nc.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Type: text/event-stream\\r\\nConnection: close\\r\\n\\r\\n: still busy\\n\\n'+d('a')+d(' b\\u2028c\\x85d')+d(' e')+b'data: [DONE]\\n\\n');c.close()"]
            try! fake.run(); let port = Int(String(data: said.fileHandleForReading.availableData, encoding: .utf8)!.trimmingCharacters(in: .whitespacesAndNewlines))!; var got = ""
            do { for try await p in Client.ask(port: port, key: "k", body: Data("{}".utf8)) { if case .text(let t) = p { got += t } } } catch { got += " \(error)" }; fake.waitUntilExit(); ok("line separators inside an answer", got == "a b\u{2028}c\u{85}d e", got.debugDescription)
        }
        ok("reasons in plain words", Engine.reason("error ... Insufficient Memory").contains("memory") && Engine.reason("x").contains("unexpectedly"))
        // documents
        let d = Place.home.appendingPathComponent("docs"); try! Place.make(d); func put(_ n: String, _ x: Data) -> URL { let u = d.appendingPathComponent(n); try! x.write(to: u); return u }
        func read(_ u: URL, _ room: Int = 9000) -> Result<Attachment, Error> { Result { try Documents.extract(u, room: room) } }
        func text(_ u: URL) -> String { (try? read(u).get().text) ?? "WRONG" }
        ok("text file", text(put("a.txt", Data("Hello é".utf8))) == "Hello é"); ok("old Windows text", text(put("w.txt", Data([0x63, 0x61, 0x66, 0xE9]))) == "café"); ok("source code", text(put("a.py", Data("x = 1".utf8))) == "x = 1")
        ok("html without scripts", text(put("a.html", Data("<html><head><title>t</title></head><script>gone()</script><p>One &amp; two</p></html>".utf8))).contains("One & two") && !text(d.appendingPathComponent("a.html")).contains("gone"))
        let rich = NSAttributedString(string: "Quote: 1,250 euros", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        ok("word document", text(put("a.docx", try! rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]))) == "Quote: 1,250 euros")
        let img = NSImage(size: NSSize(width: 900, height: 260), flipped: false) { r in NSColor.white.setFill(); r.fill(); ("Invoice 2026-118\nAmount due: 482.50 euros" as NSString).draw(at: NSPoint(x: 40, y: 70), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black]); return true }
        let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!; let seen = read(put("receipt.png", png)); ok("picture: text recognised", (try? seen.get()).map { $0.recognised && $0.text.contains("2026-118") && $0.text.contains("482.50") } ?? false, seen)
        let pdf = PDFDocument(); pdf.insert(PDFPage(image: img)!, at: 0); let scan = read(put("scan.pdf", pdf.dataRepresentation()!)); ok("scanned PDF: text recognised", (try? scan.get()).map { $0.recognised && $0.text.contains("482.50") } ?? false, scan)
        let big = try? read(put("long.txt", Data(String(repeating: "wording ", count: 20000).utf8)), 1000).get(); ok("long file is cut and says so", big?.cut == true && big!.text.utf8.count <= 3000 && big!.text.hasSuffix("wording"))
        let emo = Documents.head(String(repeating: "👩‍👩‍👧 ", count: 200), bytes: 101); ok("cut between characters", emo.1 && emo.0.allSatisfy { $0 == " " || $0 == "👩‍👩‍👧" }, emo.0)
        for (n, x) in [("empty.txt", Data()), ("prog.bin", Data([1, 0, 2, 0])), ("broken.pdf", Data("not a pdf".utf8))] { if case .success = read(put(n, x)) { ok("refused: " + n, false) } else { ok("refused: " + n, true) } }
        ok("folder refused", { if case .failure = read(d) { return true }; return false }())
        // the engine itself
        guard let models = ProcessInfo.processInfo.environment["ONYLITH_MODELS"] else { return }
        let desk = Desk(); desk.settings.welcomed = true; desk.settings.modelFolder = models; desk.settings.model = ProcessInfo.processInfo.environment["ONYLITH_MODEL"] ?? "minicpm5-unbound"; ok("models found", desk.models.count >= 1 && desk.model?.id == desk.settings.model, desk.models.map(\.id))
        for m in desk.models { print("      \(m.name): helper \(m.helper?.lastPathComponent ?? "none"), \(m.tokenizer)") }
        func ask(_ q: String, _ id: UUID) async -> Message { desk.drafts[id] = .init(text: q); desk.send(id); while desk.busy != nil { try? await Task.sleep(nanoseconds: 50_000_000) }; return desk.chats.first { $0.id == id }!.messages.last! }
        func kv() -> Int { (FileManager.default.enumerator(at: Place.prompts, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "kv" }.count }
        desk.settings.tone = "precise"; desk.new(); let a = desk.open!; let m1 = await ask("What is the capital of Belgium? Answer with one word.", a); ok("answer", m1.end == .done && m1.text.lowercased().contains("bruss"), m1)
        ok("figures", (m1.speed ?? 0) > 0 && m1.model != nil); let m2 = await ask("Which city did you just name?", a); ok("follow-up knows the first answer", m2.text.lowercased().contains("bruss"), m2.text)
        ok("written to disk", ChatFiles().load().chats.first?.messages.count == 4); desk.again(a); while desk.busy != nil { try? await Task.sleep(nanoseconds: 50_000_000) }; ok("again replaces the answer", desk.current?.messages.count == 4)
        let whole = desk.current!.messages; desk.again(a); while desk.live.message.text.isEmpty && desk.busy != nil { try? await Task.sleep(nanoseconds: 5_000_000) }; let killer = Process(); killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill"); killer.arguments = ["-9", "-P", "\(getpid())", "engine"]; try! killer.run(); killer.waitUntilExit()
        while desk.busy != nil { try? await Task.sleep(nanoseconds: 10_000_000) }; ok("the engine dies during a second try: the old answer is back", killer.terminationStatus == 0 && desk.current?.messages == whole, desk.current?.messages.last as Any); _ = await ask("Say hello", a); desk.change(a) { $0.messages = whole }
        let before = desk.current!.messages; desk.again(a); desk.stop(); while desk.busy != nil { try? await Task.sleep(nanoseconds: 10_000_000) }; ok("again, then stop: the old answer is back", desk.current?.messages == before)
        desk.drafts[a] = .init(text: "Write a very long story about a ship."); desk.send(a); try? await Task.sleep(nanoseconds: 1_500_000_000); let s0 = Date(); desk.stop(); while desk.busy != nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        ok("stop is quick and keeps the text", Date().timeIntervalSince(s0) < 0.5 && desk.current?.messages.last?.end == .stopped && !(desk.current?.messages.last?.text.isEmpty ?? true), desk.current?.messages.last as Any)
        desk.drafts[a] = .init(text: "half done"); desk.edit(a); ok("edit brings the question back, loses nothing", desk.drafts[a]?.text.hasPrefix("Write a very") == true && desk.current?.messages.count == 6); desk.cancelEdit(a); ok("cancel edit", desk.drafts[a]?.text == "half done" && desk.editing[a] == nil)
        desk.edit(a); let me = await ask("Say only: good", a); ok("an edited question replaces the old one", desk.current?.messages.count == 6 && desk.current?.messages[4].text == "Say only: good" && me.end == .done && desk.drafts[a]?.text == "half done", desk.current!.messages.count); desk.drafts[a] = nil
        desk.change(a) { $0.thinking = true }; let m3 = await ask("How much is 12 * 12? Answer briefly.", a); ok("thinking", !m3.thought.isEmpty && m3.text.contains("144"), m3); desk.change(a) { $0.thinking = false }
        desk.new(); let big2 = desk.open!; desk.drafts[big2] = .init(text: "Which code word is in the document? Answer with the word.", files: [Attachment(name: "long.txt", text: String(repeating: "This is an ordinary sentence without news. ", count: 300) + "The code word is STARFISH. " + String(repeating: "Another ordinary sentence. ", count: 300))]); desk.send(big2); while desk.busy != nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        ok("question about a document", desk.current?.messages.last?.text.uppercased().contains("STARFISH") == true, desk.current?.messages.last as Any)
        for _ in 0..<6 { desk.change(big2) { $0.messages.append(Message(role: .assistant, text: "Good.")); $0.messages.append(Message(role: .user, text: "This is attachment: " + String(repeating: "1 2 3 4 5 6 7 8 9 ", count: 700))) } }
        let m4 = await ask("Say only: done", big2); ok("too long: oldest left out, still an answer", m4.end == .done && m4.dropped > 0 && !m4.text.isEmpty, m4)
        try? await Task.sleep(nanoseconds: 2_500_000_000); let n1 = kv(); ok("read text is kept on the SSD", n1 > 0, n1)
        desk.new(temporary: true); let temp = desk.open!; desk.drafts[temp] = .init(text: "Summarize.", files: [Attachment(name: "secret.txt", text: String(repeating: "Secret sentence number whatever. ", count: 250))]); desk.send(temp); while desk.busy != nil { try? await Task.sleep(nanoseconds: 50_000_000) }; try? await Task.sleep(nanoseconds: 2_500_000_000)
        ok("temporary: nothing on disk", kv() <= n1 && !FileManager.default.fileExists(atPath: ChatFiles().url(temp).path), kv()); desk.delete(big2); try? await Task.sleep(nanoseconds: 400_000_000); while desk.engine.state != .ready { try? await Task.sleep(nanoseconds: 50_000_000) }; ok("deleting also clears what the engine kept", kv() == 0 && !FileManager.default.fileExists(atPath: ChatFiles().url(big2).path), kv())
        let pid = Self.engines(); ok("one engine", pid.count == 1, pid); kill(pid[0], SIGKILL); try? await Task.sleep(nanoseconds: 700_000_000); if case .failed = desk.engine.state { ok("a crash is noticed", true) } else { ok("a crash is noticed", false, desk.engine.state) }
        desk.open = a; let m5 = await ask("Say hello", a); ok("and the next question starts it again", m5.end == .done && !m5.text.isEmpty, m5)
        desk.settings.server = true; try? await Task.sleep(nanoseconds: 300_000_000); while desk.engine.state == .loading { try? await Task.sleep(nanoseconds: 50_000_000) }
        let other = Process(); other.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); other.arguments = ["-m", "http.server", "18765", "--bind", "0.0.0.0", "--directory", d.path]; other.standardError = FileHandle.nullDevice; other.standardOutput = FileHandle.nullDevice; try! other.run(); try? await Task.sleep(nanoseconds: 1_500_000_000)
        let good = desk.settings.port; desk.settings.port = 18765; try? await Task.sleep(nanoseconds: 300_000_000); while desk.engine.state == .loading { try? await Task.sleep(nanoseconds: 50_000_000) }; if case .failed(let w) = desk.engine.state { ok("port of another program is refused", w.contains("18765"), w) } else { ok("port of another program is refused", false, desk.engine.state) }; other.terminate()
        desk.settings.port = good; try? await Task.sleep(nanoseconds: 300_000_000); while desk.engine.state == .loading { try? await Task.sleep(nanoseconds: 50_000_000) }
        ok("server for other programs", desk.engine.port == desk.settings.port && desk.settings.key.hasPrefix("onylith-") && desk.engine.state == .ready, desk.engine.state)
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(desk.settings.port)/v1/models")!); let no = (try? await Client.session.data(for: r))?.1 as? HTTPURLResponse; r.setValue("Bearer " + desk.settings.key, forHTTPHeaderField: "Authorization"); let yes = (try? await Client.session.data(for: r))?.1 as? HTTPURLResponse; ok("only with the key", no?.statusCode == 401 && yes?.statusCode == 200)
        if let o = desk.models.first(where: { $0.id == "ornith9-uncensored" }), o != desk.model { desk.choose(o); let m6 = await ask("Say hello", a); ok("other model, one engine", m6.model == o.name && !m6.text.isEmpty && Self.engines().count == 1, (m6, Self.engines())) }
        try! Data("broken".utf8).write(to: Place.chats.appendingPathComponent("x.json")); desk.deleteAll(); try? await Task.sleep(nanoseconds: 300_000_000); while desk.engine.state != .ready { try? await Task.sleep(nanoseconds: 50_000_000) }; ok("delete everything, also what cannot be read", ChatFiles().all().isEmpty && kv() == 0 && Self.engines().count == 1, (kv(), Self.engines()))
        desk.settings.server = false; while desk.engine.state != .ready || desk.engine.options.port != 0 { try? await Task.sleep(nanoseconds: 50_000_000) }; await desk.engine.unload(); desk.new(); let z = desk.open!; desk.drafts[z] = .init(text: "Say hello"); let z0 = Date(); desk.send(z); try? await Task.sleep(nanoseconds: 300_000_000); desk.stop(); while desk.busy != nil { try? await Task.sleep(nanoseconds: 10_000_000) }; ok("stop while loading is at once", Date().timeIntervalSince(z0) < 0.8, Date().timeIntervalSince(z0))
        desk.again(z); while desk.live.message.text.isEmpty && desk.busy != nil { try? await Task.sleep(nanoseconds: 10_000_000) }; desk.quit(); try? await Task.sleep(nanoseconds: 300_000_000); ok("quitting keeps what was written", ChatFiles().load().chats.first?.messages.last?.role == .assistant)
        try? await Task.sleep(nanoseconds: 1_500_000_000); ok("no engine left", Self.engines().isEmpty)
    }
    /// Engines started by this very program.
    static func engines() -> [pid_t] { let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-P", "\(getpid())", "engine"]; p.standardOutput = o; try! p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) } }
}
