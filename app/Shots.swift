// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// ONYLITH_HOME=<empty test folder> ... `--shots DIR`: opens the real window, walks through the app and saves a picture of each screen. Only in the test build.
import AppKit
import SwiftUI

@MainActor enum Shots {
    static func start(_ dir: String) { guard ProcessInfo.processInfo.environment["ONYLITH_HOME"] != nil else { print("set ONYLITH_HOME to a folder for tests"); exit(2) }; Task { @MainActor in try? await Task.sleep(nanoseconds: 1_200_000_000); await walk(URL(fileURLWithPath: dir)); exit(0) } }
    typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    static func save(_ w: NSWindow?, _ u: URL) {
        guard let w, let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), let i = unsafeBitCast(f, to: Grab.self)(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue() else { print("no picture", u.lastPathComponent); return }
        try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: u); print("saved", u.lastPathComponent, i.width, i.height)
    }
    static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    static func main() -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }
    static func walk(_ d: URL) async {
        try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); let desk = Boss.desk!; NSApp.activate()
        if ProcessInfo.processInfo.environment["README"] != nil {      // only the two pictures of the front page on GitHub
            let env = ProcessInfo.processInfo.environment; desk.settings.welcomed = true; desk.settings.modelFolder = env["ONYLITH_MODELS"] ?? desk.settings.modelFolder; desk.settings.model = env["ONYLITH_MODEL"] ?? desk.settings.model; desk.settings.tone = "precise"
            main()?.setContentSize(NSSize(width: 1080, height: 700)); desk.chats = sample.filter { ["VAT on three invoices", "Name for a new collection"].contains($0.title) }; desk.new(); let id = desk.open!; desk.drafts[id] = .init(text: env["README"]!); desk.send(id)
            let yes: @convention(block) (AnyObject) -> Bool = { _ in true }      // drawn as the window in front, without taking the keyboard from whoever is at work
            for n in ["hasKeyAppearance", "hasMainAppearance", "_hasActiveAppearance", "_hasActiveControls", "isKeyWindow", "isMainWindow"] { if let m = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(n)) { method_setImplementation(m, imp_implementationWithBlock(yes)) } }
            for n in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] { NotificationCenter.default.post(name: n, object: main()) }
            for _ in 0..<600 where desk.busy != nil { await wait(0.1) }
            for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] { NSApp.appearance = NSAppearance(named: look); await wait(1.2); save(main(), d.appendingPathComponent("app-\(name).png")) }
            print("speed", desk.current?.messages.last?.speed ?? 0); await desk.engine.unload(); return
        }
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: look); await wait(0.6); func shot(_ n: String, _ w: NSWindow? = nil) async { await wait(0.7); save(w ?? main(), d.appendingPathComponent("\(name)-\(n).png")) }
            desk.settings.welcomed = false; await wait(0.8); await shot("1-welcome", main()?.attachedSheet); desk.settings.welcomed = true; await wait(0.6)
            desk.chats = Self.sample; desk.open = desk.chats[0].id; await shot("2-chat")
            desk.new(); await shot("3-start"); if let id = desk.open { desk.drafts[id] = .init(text: "Can you summarize this quote?\nAnd check whether the VAT is right?", files: [Attachment(name: "quote-peeters-bakery-2026.pdf", text: "x"), Attachment(name: "photo of the receipt.jpg", text: "y", recognised: true), Attachment(name: "annual report.docx", text: "z", cut: true)]); desk.change(id) { $0.thinking = true }; await shot("4-documents"); desk.change(id) { $0.thinking = false }; desk.drafts[id] = nil }
            desk.open = desk.chats.first { $0.title.hasPrefix("VAT") }?.id; await shot("5-table"); desk.open = desk.chats.first { $0.title.hasPrefix("Problem") }?.id; await shot("6-error"); if let m = desk.chats.first(where: { $0.title.hasPrefix("Email") })?.id { desk.open = m; desk.settings.textSize = 18; desk.edit(m); await shot("6-edit-large"); desk.cancelEdit(m); desk.settings.textSize = 14 }
            main()?.setContentSize(NSSize(width: 760, height: 480)); desk.open = desk.chats.first { $0.title.hasPrefix("VAT") }?.id; await shot("7-small"); if let m = desk.open { desk.edit(m); await shot("7-small-edit"); desk.cancelEdit(m) }; if let q = desk.models.first(where: { $0.id.hasPrefix("qwen4") }) { let was = desk.settings.model; desk.settings.model = q.id; desk.new(); let id = desk.open!; desk.change(id) { $0.title = "Annual report"; $0.messages = [Message(role: .user, text: "What are the main points?", files: [Attachment(name: "annual-report.pdf", text: String(repeating: "word ", count: 250_000))]), Message(role: .assistant, text: "There are three main points.", end: .done, model: q.name)]; $0.readThinking = false; $0.thinking = true }; await shot("7-small-think"); desk.delete(id); desk.settings.model = was }; main()?.setContentSize(NSSize(width: 1080, height: 740))
        }
        NSApp.appearance = NSAppearance(named: .aqua); let m = desk.settings.modelFolder; desk.settings.modelFolder = "/none"; await wait(0.6); save(main(), d.appendingPathComponent("light-8-no-model.png")); desk.new(); await wait(0.8); save(main(), d.appendingPathComponent("light-8-no-model-empty.png")); if let o = Offer.all.first { desk.fetcher.pose(o, .running, 12_340_000_000, 47_000_000); await wait(0.5); save(main(), d.appendingPathComponent("light-8-fetching.png")); desk.fetcher.pose(o, .failed(Fetcher.Trouble.room(21_000_000_000).errorDescription!), 0, 0); await wait(0.5); save(main(), d.appendingPathComponent("light-8-stopped.png")); NSApp.appearance = NSAppearance(named: .darkAqua); desk.fetcher.pose(o, .waiting("The Internet connection appears to be offline"), 12_340_000_000, 0); await wait(0.6); save(main(), d.appendingPathComponent("dark-8-waiting.png")); NSApp.appearance = NSAppearance(named: .aqua); desk.fetcher.pose(o, .idle, 0, 0) }; desk.open = desk.chats.first { $0.title.hasPrefix("VAT") }?.id; desk.settings.modelFolder = m; desk.settings.server = true
        for i in 0..<4 { let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(first: i).environmentObject(desk))); w.title = "Settings"; w.makeKeyAndOrderFront(nil); await wait(1.0); save(w, d.appendingPathComponent("light-9-settings\(i).png")); w.close() }
        desk.settings.server = false; await desk.engine.unload()
        if ProcessInfo.processInfo.environment["LIVE"] != nil {      // the redrawing while a real answer comes in: does it cost speed, does it follow the text?
            desk.chats = []; desk.new(); let id = desk.open!; desk.settings.tone = "precise"; desk.drafts[id] = .init(text: "Write a long article about the history of the bicycle, with subheadings, a list and a table."); desk.send(id)
            for i in 0..<3 { await wait(i == 0 ? 9 : 5); save(main(), d.appendingPathComponent("live-\(i).png")) }; while desk.busy != nil { await wait(0.1) }; await wait(1); save(main(), d.appendingPathComponent("live-end.png")); print("speed", desk.current!.messages.last!.speed ?? 0, "tokens", desk.current!.messages.last!.tokens ?? 0); await desk.engine.unload()
        }
    }
    static let sample: [Conversation] = {
        func c(_ t: String, _ days: Double, _ m: [Message], temporary: Bool = false) -> Conversation { var c = Conversation(); c.title = t; c.changed = Date().addingTimeInterval(-days * 86400); c.messages = m; c.temporary = temporary; return c }
        let mail = "Of course. Here is a version that is **honest** and still friendly:\n\n> Dear Mrs Peeters,\n> Unfortunately your order is delayed by a week.\n\n## Why this works\n\n1. You name the problem right away.\n2. You give a new date.\n   - preferably a fixed day\n   - no \"as soon as possible\"\n3. You offer something small.\n\nIf you want to send it automatically, you can do it like this:\n\n```python\nfor customer in customers:\n    send(customer.email, subject=\"New delivery date\")\n```"
        return [c("Email about a late delivery", 0, [Message(role: .user, text: "Write a friendly email to a customer in which I explain that the delivery will come a week later.", files: [Attachment(name: "order-1042.pdf", text: "Order")]), Message(role: .assistant, text: mail, thought: "The customer is already waiting. So be honest first.", end: .done, model: "Gemma 4 26B", speed: 54, tokens: 210)]),
                c("VAT on three invoices", 0.01, [Message(role: .user, text: "Calculate the VAT on 100, 250 and 80 euros."), Message(role: .assistant, text: "With 21% VAT:\n\n| Amount | VAT | Total |\n|---|---|---|\n| €100.00 | €21.00 | €121.00 |\n| €250.00 | €52.50 | €302.50 |\n| €80.00 | €16.80 | **€96.80** |\n\nTogether that is €90.30 VAT.", end: .length, model: "Qwen4 35B", speed: 50, tokens: 90)]),
                c("Problem with memory", 1, [Message(role: .user, text: Desk.summarize), Message(role: .assistant, text: "", end: .failed, problem: Engine.reason("Insufficient Memory"))]),
                c("Name for a new collection", 3, [Message(role: .user, text: "a"), Message(role: .assistant, text: "b", end: .stopped)]), c("Holiday planning for the Ardennes with the children in the Easter holidays", 12, [Message(role: .user, text: "a")]), c("", 0, [], temporary: true)]
    }()
}
