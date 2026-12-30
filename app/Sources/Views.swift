// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @EnvironmentObject var desk: Desk
    @State private var search = ""
    @State private var gone: UUID?          // waiting for "yes, delete"
    @State private var renaming: UUID?
    @State private var newName = ""
    var body: some View {
        NavigationSplitView {
            Sidebar(search: $search, gone: $gone, rename: { c in newName = c.shownTitle; renaming = c.id }).navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 360)
        } detail: {
            Group {
                if desk.models.isEmpty && desk.current?.messages.isEmpty ?? true { NoModels() }
                else if let c = desk.current { ChatView(chat: c, engine: desk.engine).id(c.id) }
                else { ContentUnavailableView { Label("No chat open", systemImage: "bubble.left.and.bubble.right") } actions: { Button("New chat") { desk.new() }.buttonStyle(.borderedProminent).tint(Look.fill) } }
            }.toolbar { ToolbarItem(placement: .navigation) { ModelMenu() }
                ToolbarItem(placement: .primaryAction) { Button { desk.new() } label: { Label("New chat", systemImage: "square.and.pencil") }.help("New chat (⌘N)") } }
        }
        .navigationTitle(desk.current?.shownTitle ?? Product.name)
        .confirmationDialog("Delete this chat?", isPresented: Binding(get: { gone != nil }, set: { if !$0 { gone = nil } }), presenting: gone) { id in
            Button("Delete", role: .destructive) { desk.delete(id) }; Button("Cancel", role: .cancel) {}
        } message: { id in Text("\"\(desk.chats.first { $0.id == id }?.shownTitle ?? "")\" will be erased from this Mac. This cannot be undone.") }
        .alert("Name of the chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName); Button("Save") { if let r = renaming { let n = newName.trimmingCharacters(in: .whitespacesAndNewlines); if !n.isEmpty { desk.change(r) { $0.title = n } } } }; Button("Cancel", role: .cancel) {}
        }
        .alert("Please note", isPresented: Binding(get: { desk.alert != nil }, set: { if !$0 { desk.alert = nil } })) { Button("OK") {} } message: { Text(desk.alert ?? "") }
        .sheet(isPresented: Binding(get: { !desk.settings.welcomed }, set: { if !$0 { desk.settings.welcomed = true } })) { Welcome() }
        .focusedSceneValue(\.deleteChat, desk.current.map { c in { gone = c.id } })
        .frame(minWidth: 760, minHeight: 480)
    }
}

// MARK: - the list of conversations
struct Sidebar: View {
    @EnvironmentObject var desk: Desk
    @Binding var search: String; @Binding var gone: UUID?
    let rename: (Conversation) -> Void
    var body: some View {
        let found = desk.found(search)
        List(selection: $desk.open) {
            ForEach(Self.groups(found), id: \.0) { name, list in
                Section(name) {
                    ForEach(list) { c in
                        HStack(spacing: 8) {
                            if c.temporary { Image(systemName: "eye.slash").foregroundStyle(Look.soft).accessibilityLabel("Temporary") }
                            Text(c.shownTitle).lineLimit(1); Spacer(minLength: 4)
                            if desk.busy == c.id { ProgressView().controlSize(.small).accessibilityLabel("Answer is being written") }
                        }.padding(.vertical, 3).tag(c.id).help(c.shownTitle)
                        .contextMenu { Button("Rename…") { rename(c) }; Button("Save as a file…") { desk.export(c) }.disabled(c.messages.isEmpty); Divider(); Button("Delete…", role: .destructive) { gone = c.id } }
                    }
                }
            }
        }
        .onDeleteCommand { gone = desk.open }
        .overlay { if found.isEmpty { if search.isEmpty { Text("No chats yet").foregroundStyle(Look.soft) } else { ContentUnavailableView.search(text: search) } } }
        .searchable(text: $search, placement: .sidebar, prompt: "Search chats")
    }
    static func groups(_ all: [Conversation], now: Date = Date()) -> [(String, [Conversation])] {
        let k = Calendar.current, today = k.startOfDay(for: now)
        func name(_ d: Date) -> String { let n = k.dateComponents([.day], from: k.startOfDay(for: d), to: today).day ?? 0; return n <= 0 ? "Today" : n == 1 ? "Yesterday" : n <= 7 ? "Past week" : n <= 30 ? "Past month" : "Older" }
        var r: [(String, [Conversation])] = []
        for c in all.sorted(by: { $0.changed > $1.changed }) { let n = name(c.changed); if r.last?.0 == n { r[r.count - 1].1.append(c) } else { r.append((n, [c])) } }
        return r
    }
}

// MARK: - choosing a model
struct ModelMenu: View {
    @EnvironmentObject var desk: Desk
    var body: some View { ModelMenuBody(engine: desk.engine) }
}
private struct ModelMenuBody: View {
    @EnvironmentObject var desk: Desk
    @ObservedObject var engine: Engine
    var state: (String, String, Color) {
        if desk.model == nil { return ("", "questionmark.circle", Look.soft) }
        if engine.model != desk.model { return ("resting", "moon.zzz", Look.soft) }
        switch engine.state { case .off: return ("resting", "moon.zzz", Look.soft); case .loading: return ("loading", "hourglass", Look.soft); case .ready: return ("ready", "checkmark.circle.fill", Look.accent); case .failed: return ("problem", "exclamationmark.triangle.fill", Look.warn) }
    }
    var body: some View {
        Menu {
            Picker("Model", selection: Binding(get: { desk.model?.id ?? "" }, set: { id in if let m = desk.models.first(where: { $0.id == id }) { desk.choose(m) } })) {
                ForEach(desk.models) { m in Text("\(m.name)\n\(Text(m.summary).font(.caption))").tag(m.id) }
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            if case .failed(let why) = engine.state { Text(why); Button("Try again") { desk.load() }.disabled(desk.busy != nil) }
            else if engine.state == .ready { Button("Unload from memory") { desk.unload() }.disabled(desk.busy != nil) } else { Button("Load now") { desk.load() }.disabled(desk.busy != nil || engine.state == .loading) }
        } label: {
            HStack(spacing: 6) { Image(systemName: state.1).foregroundStyle(state.2).accessibilityHidden(true); Text((desk.model?.name ?? "No model") + (state.0.isEmpty || state.0 == "ready" ? "" : " (\(state.0))")).fontWeight(.medium) }
        }
        .accessibilityLabel("Model: \(desk.model?.name ?? "none"), \(state.0)").help("Choose the model that answers")
        .disabled(desk.models.isEmpty)
    }
}

struct NoModels: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        ContentUnavailableView {
            Label("\(Product.name) needs a model", systemImage: "shippingbox")
        } description: { Text("A model is what answers your questions. It is large, so it comes separately from the app.") }
        actions: { VStack(spacing: 14) { FirstOffer(fetcher: desk.fetcher); Text("This model is uncensored: it also answers where other assistants refuse. What you do with an answer is your responsibility.").font(.callout).foregroundStyle(Look.soft).frame(width: 480).fixedSize(horizontal: false, vertical: true); Text("Do you already have a model? Choose the folder it is in.").foregroundStyle(Look.soft).padding(.top, 6); HStack { FolderButton(fetcher: desk.fetcher, title: "Choose a folder…"); Button("Open the models folder") { try? Place.make(desk.settings.folder); NSWorkspace.shared.open(desk.settings.folder) }; Button("Search again") { desk.refreshModels() } }.buttonStyle(.bordered).fixedSize() }.fixedSize() }
    }
}
/// One card in the empty window: the model to begin with, or the one that is on its way. The others are in Settings.
struct FirstOffer: View {
    @EnvironmentObject var desk: Desk
    @ObservedObject var fetcher: Fetcher
    var body: some View {
        let all = desk.offers, o = all.first { $0 == fetcher.offer && fetcher.state != .idle } ?? all.first { Fetcher.begun($0, desk.settings.folder) > 0 } ?? all.first
        if let o { FetchCard(fetcher: fetcher, offer: o).multilineTextAlignment(.leading).frame(width: 480) }
        if all.count > 1 { SettingsLink { Text("Smaller models: Settings, then Models") }.buttonStyle(.link) }
    }
}
struct FolderButton: View {
    @EnvironmentObject var desk: Desk
    @ObservedObject var fetcher: Fetcher      // not while a model is on its way into the present folder
    let title: String
    @State private var wrong: String?          // shown where the button is, also in a sheet or in Settings
    var body: some View {
        Button(title) {
            let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Choose"; p.message = "Choose the folder that contains the models"
            guard p.runModal() == .OK, let u = p.url, !fetcher.active else { return }
            let up = u.deletingLastPathComponent()          // someone may point at one model itself
            if !ModelInfo.find(in: u).isEmpty { desk.settings.modelFolder = u.path } else if ModelInfo.find(in: up).contains(where: { $0.folder.lastPathComponent == u.lastPathComponent }) { desk.settings.modelFolder = up.path; desk.settings.model = u.lastPathComponent }
            else { wrong = u.lastPathComponent }
        }.disabled(fetcher.active).alert("No model found", isPresented: Binding(get: { wrong != nil }, set: { if !$0 { wrong = nil } })) { Button("OK") {} } message: { Text("\"\(wrong ?? "")\" does not contain a model that \(Product.name) can use. Choose the folder that contains the folders of the models.") }
    }
}

// MARK: - one conversation
struct ChatView: View {
    @EnvironmentObject var desk: Desk
    let chat: Conversation; @ObservedObject var engine: Engine
    @State private var follow = true
    @State private var over = false
    var busy: Bool { desk.busy == chat.id }
    var body: some View {
        VStack(spacing: 0) {
            if chat.messages.isEmpty && !busy { Start(chat: chat) } else { transcript }
            trouble
            Composer(chat: chat)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay { if over { RoundedRectangle(cornerRadius: 14).strokeBorder(Look.accent, style: StrokeStyle(lineWidth: 2, dash: [8])).background(.background.opacity(0.85)).overlay { Label("Drop to add", systemImage: "doc.badge.plus").font(.title3) }.padding(12).allowsHitTesting(false) } }
        .dropDestination(for: URL.self) { u, _ in let f = u.filter(\.isFileURL); desk.add(f, to: chat.id); return !f.isEmpty } isTargeted: { over = $0 }
    }
    @ViewBuilder private var trouble: some View {
        if desk.models.isEmpty { bar("No model was found. You can read this chat, but not ask anything yet.") { FolderButton(fetcher: desk.fetcher, title: "Choose a folder…") } }
        else if desk.busy == nil, case .failed(let why) = engine.state, chat.messages.last?.end != .failed { bar(why) { Button("Try again") { desk.load() } } }
    }
    private func bar(_ t: String, @ViewBuilder _ b: () -> some View) -> some View { HStack(spacing: 12) { Notice(t, "exclamationmark.triangle", warn: true, bar: true).lineLimit(4); Spacer(minLength: 0); b() }.padding(12).background(Look.card, in: RoundedRectangle(cornerRadius: 10)).frame(maxWidth: Look.column).padding(.horizontal, 28).padding(.bottom, 4) }
    private var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(chat.messages) { m in
                        if m.role == .user { Mine(message: m, last: m.id == lastQuestion && !busy, chat: chat.id) } else { Answer(message: m, last: m.id == chat.messages.last?.id && !busy, chat: chat.id) }
                    }
                    if !busy, chat.messages.last?.role == .user { HStack { Notice("This question has no answer yet.", "ellipsis.bubble"); Button("Ask again") { desk.again(chat.id) }.disabled(desk.busy != nil || desk.model == nil) } }
                    if busy { LiveAnswer(live: desk.live, size: desk.settings.textSize) { if follow { reader.scrollTo("end", anchor: .bottom) } } }
                    Color.clear.frame(height: 1).id("end")
                }.frame(maxWidth: Look.column).padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 8).frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset).font(.system(size: desk.settings.textSize))
            .onScrollGeometryChange(for: [CGFloat].self) { g in [g.contentOffset.y, g.contentSize.height, g.contentSize.height - g.visibleRect.maxY] } action: { a, b in
                if b[2] < 40 { follow = true } else if b[0] < a[0] - 1, abs(b[1] - a[1]) < 1 { follow = false }        // the reader scrolled up
            }
            .onChange(of: chat.messages.count) { follow = true; DispatchQueue.main.async { reader.scrollTo("end", anchor: .bottom) } }
            .overlay(alignment: .bottom) { if !follow { Button { follow = true; reader.scrollTo("end", anchor: .bottom) } label: { Label("To the end", systemImage: "arrow.down").font(.callout).padding(.horizontal, 12).padding(.vertical, 7).background(.regularMaterial, in: Capsule()).overlay { Capsule().strokeBorder(Look.line) } }.buttonStyle(.plain).padding(.bottom, 8) } }
        }
    }
    private var lastQuestion: UUID? { chat.messages.last { $0.role == .user }?.id }
}

struct Mine: View {
    @EnvironmentObject var desk: Desk
    let message: Message, last: Bool, chat: UUID
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(message.files) { FileChip(file: $0) }
            Text(message.text).lineSpacing(4).textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 10).background(Look.mine, in: RoundedRectangle(cornerRadius: 16))
            if last { Button { desk.edit(chat) } label: { Label("Edit", systemImage: "pencil").font(.callout) }.buttonStyle(QuietButton()).disabled(desk.busy != nil || desk.editing[chat] != nil).help("Put this question back in the text field") }
        }.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 80).accessibilityElement(children: .contain).accessibilityLabel("Your question")
    }
}

struct Answer: View {
    @EnvironmentObject var desk: Desk
    let message: Message, last: Bool, chat: UUID
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if message.dropped > 0 { Notice("This chat is too long to read in one go. " + (message.lost.isEmpty ? "Older questions and answers were not read here." : "No longer read: \(message.lost.joined(separator: ", ")). Add \(message.lost.count == 1 ? "it" : "them") again if you want to ask more about \(message.lost.count == 1 ? "it" : "them")."), "clock.arrow.circlepath", warn: !message.lost.isEmpty) }
            if !message.thought.isEmpty { Thought(text: message.thought, running: false) }
            if !message.text.isEmpty { MarkdownView(text: message.text, size: desk.settings.textSize).equatable() }
            switch message.end {
            case .failed: Notice(message.problem ?? "Something went wrong.", "exclamationmark.triangle", warn: true)
            case .stopped: Notice("You stopped this answer.", "stop.circle")
            case .length: HStack { Notice("The answer was too long and was stopped here.", "scissors"); if last { Button("Continue") { desk.goOn(chat) }.disabled(desk.busy != nil) } }
            default: EmptyView()
            }
            HStack(spacing: 2) {
                if !message.text.isEmpty { CopyButton(text: message.text, what: "answer", rich: true) }
                if last { Button { desk.again(chat) } label: { Label(message.end == .failed ? "Try again" : "Redo", systemImage: "arrow.clockwise").font(.callout) }.buttonStyle(QuietButton()).disabled(desk.busy != nil).help("Have the question answered again") }
                if desk.settings.showSpeed, let s = message.speed, s > 0 { Text([message.model, "\(s.formatted(.number.precision(.fractionLength(0)))) tokens per second"].compactMap { $0 }.joined(separator: " · ")).font(.callout).foregroundStyle(Look.soft).padding(.leading, 8) }
            }.padding(.leading, -8)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .contain).accessibilityLabel("Answer")
    }
}

struct LiveAnswer: View {
    @ObservedObject var live: Live; let size: CGFloat
    let grown: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !live.message.thought.isEmpty { Thought(text: live.message.thought, running: live.phase == .thinking) }
            if !live.message.text.isEmpty { MarkdownView(text: live.message.text, size: size).equatable().environment(\.writing, true) }
            else if live.phase != .thinking { TimelineView(.periodic(from: .now, by: 1)) { t in HStack(spacing: 10) { ProgressView().controlSize(.small); Text(words(t.date)).foregroundStyle(Look.soft) } } }
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .contain).accessibilityLabel("Answer, being written").onChange(of: live.message) { grown() }.onChange(of: live.phase) { grown() }
    }
    private func words(_ now: Date) -> String {
        switch live.phase {
        case .loading: return "The model is loading…"
        case .reading(let s): return Desk.reading(s)
        case .thinking: return "Thinking…"; case .writing: return "Writing…"
        }
    }
}

struct Thought: View {
    let text: String, running: Bool
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 7) { if running { ProgressView().controlSize(.mini) } else { Image(systemName: "lightbulb").accessibilityHidden(true) }; Text(running ? "Thinking" : "Thought"); Image(systemName: "chevron.right").font(.caption2.bold()).rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true) }.font(.callout)
            }.buttonStyle(QuietButton()).padding(.leading, -8).accessibilityValue(open ? "expanded" : "collapsed").accessibilityHint("Shows or hides the train of thought")
            if open { Text(text).font(.callout).lineSpacing(3).foregroundStyle(Look.soft).textSelection(.enabled).padding(.leading, 12).overlay(alignment: .leading) { Rectangle().fill(Look.line).frame(width: 2) } }
        }
    }
}

struct Notice: View {
    let text: String, symbol: String; var warn = false, bar = false
    init(_ t: String, _ s: String, warn: Bool = false, bar: Bool = false) { text = t; symbol = s; self.warn = warn; self.bar = bar }
    var body: some View { Label(text, systemImage: symbol).font(.callout).foregroundStyle(warn ? Look.warn : Look.soft).textSelection(.enabled).frame(minWidth: bar ? 260 : nil, alignment: .leading).fixedSize(horizontal: false, vertical: !bar) }      // bar: outside a scrolling part, where a text that insists on its height would push the window out of shape
}

struct FileChip: View {
    let file: Attachment; var remove: (() -> Void)?
    @State private var show = false
    var body: some View {
        HStack(spacing: 8) {
            Button { show = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: file.recognised ? "text.viewfinder" : "doc.text").foregroundStyle(Look.accent).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) { Text(file.name).lineLimit(1).truncationMode(.middle); if file.cut { Text("Only the beginning fits").font(.caption).foregroundStyle(Look.warn) } else if file.recognised { Text("Text read from an image").font(.caption).foregroundStyle(Look.soft) } }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("View the text that was read")
            if let remove { Button(action: remove) { Image(systemName: "xmark").font(.caption.bold()).frame(width: 22, height: 22).contentShape(Rectangle()) }.buttonStyle(QuietButton()).accessibilityLabel("Remove \(file.name)") }
        }.padding(.horizontal, 10).padding(.vertical, 7).background(Look.card, in: RoundedRectangle(cornerRadius: 9)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Look.line) }.frame(maxWidth: 280, alignment: .leading).fixedSize(horizontal: true, vertical: false)
        .popover(isPresented: $show) { ScrollView { Text(file.text).textSelection(.enabled).font(.callout).padding(16).frame(maxWidth: .infinity, alignment: .leading) }.frame(width: 460, height: 380) }
    }
}

// MARK: - typing
struct Composer: View {
    @EnvironmentObject var desk: Desk
    let chat: Conversation
    @State private var height: CGFloat = 36
    @State private var picking = false
    var body: some View {
        let d = desk.drafts[chat.id] ?? .init(), busyHere = desk.busy == chat.id, reading = (desk.reading[chat.id] ?? 0) > 0
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                if desk.editing[chat.id] != nil { HStack { Notice("You are editing your previous question. Its answer is replaced when you click Ask.", "pencil", bar: true).lineLimit(3); Spacer(); Button("Cancel") { desk.cancelEdit(chat.id) }.keyboardShortcut(.cancelAction) }.padding(.horizontal, 6).padding(.top, 2) }
                if !busyHere, let t = desk.readsAgain(chat) { HStack { Notice(t, "clock", warn: true, bar: true).lineLimit(3); Spacer() }.padding(.horizontal, 6).padding(.top, 2) }
                if !d.files.isEmpty || reading {
                    ScrollView(.horizontal, showsIndicators: false) { HStack {
                        ForEach(d.files) { f in FileChip(file: f) { desk.drafts[chat.id]?.files.removeAll { $0.id == f.id } } }
                        if reading { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading document…").foregroundStyle(Look.soft) }.padding(8) }
                    } }
                }
                InputField(text: Binding(get: { d.text }, set: { desk.drafts[chat.id, default: .init()].text = $0 }), height: $height, hint: chat.messages.isEmpty ? "Ask a question or drag a document here" : "Ask a follow-up question", size: desk.settings.textSize, send: { desk.send(chat.id) }, files: { desk.add($0, to: chat.id) }).frame(height: height)
                HStack(spacing: 8) {
                    Button { picking = true } label: { Label("Document", systemImage: "paperclip") }.buttonStyle(QuietButton()).help("Add a PDF, Word file, text or image (⌘O)").keyboardShortcut("o")
                    Button { desk.change(chat.id) { $0.thinking.toggle() } } label: { Label("Think", systemImage: chat.thinking ? "lightbulb.fill" : "lightbulb") }.buttonStyle(QuietButton(on: chat.thinking)).accessibilityAddTraits(chat.thinking ? [.isToggle, .isSelected] : .isToggle).accessibilityValue(chat.thinking ? "on" : "off").help("Let the model think first. Better for difficult questions, but slower.")
                    Spacer()
                    if busyHere { Button { desk.stop() } label: { Label("Stop", systemImage: "stop.fill") }.keyboardShortcut(".", modifiers: .command).help("Stop the answer (⌘.)") }
                    else { Button { desk.send(chat.id) } label: { Label("Ask", systemImage: "arrow.up").fontWeight(.semibold) }.buttonStyle(.borderedProminent).tint(Look.fill).disabled(!desk.canSend(chat.id)).help("Send (Return). New line: Shift-Return") }
                }
            }.padding(10).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Look.line) }.shadow(color: .black.opacity(0.06), radius: 8, y: 2)
            Label(foot(busyHere), systemImage: chat.temporary ? "eye.slash" : "lock").font(.callout).foregroundStyle(Look.soft)
        }.frame(maxWidth: Look.column).padding(.horizontal, 28).padding(.top, 6).padding(.bottom, 12).frame(maxWidth: .infinity)
        .fileImporter(isPresented: $picking, allowedContentTypes: Documents.kinds, allowsMultipleSelection: true) { if case .success(let u) = $0 { desk.add(u, to: chat.id) } }
    }
    private func foot(_ here: Bool) -> String {
        if desk.busy != nil && !here { return "\(Product.name) is still writing an answer in another chat." }
        return chat.temporary ? "Temporary: this chat is not saved." : "Everything stays on this Mac. AI can make mistakes, so check important things."
    }
}

struct Start: View {
    @EnvironmentObject var desk: Desk
    let chat: Conversation
    static let ideas: [(String, String, String)] = [
        ("envelope", "Write an email", "Write a friendly email to a customer in which I explain that the delivery will come a week later. Offer something to make up for it."),
        ("doc.text.magnifyingglass", "Summarize a document", ""),
        ("text.badge.checkmark", "Improve a text", "Improve the spelling and style of this text, without changing the content:\n\n"),
        ("list.bullet.clipboard", "Make a plan", "Make a step-by-step plan with a timeline for "),
    ]
    @State private var picking = false
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text(chat.temporary ? "Temporary chat" : "What can I help with?").font(.title.weight(.semibold))
                    Text(chat.temporary ? "This chat is not saved anywhere and disappears when you close the window." : "Your questions and documents do not leave this Mac.").foregroundStyle(Look.soft)
                }
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    ForEach([0, 2], id: \.self) { r in GridRow { ForEach(r..<r + 2, id: \.self) { i in let x = Self.ideas[i]
                        Button { if x.2.isEmpty { picking = true } else { let had = desk.drafts[chat.id]?.text ?? ""; desk.drafts[chat.id, default: .init()].text = x.2 + had } } label: { HStack(spacing: 10) { Image(systemName: x.0).font(.title3).foregroundStyle(Look.accent).frame(width: 26).accessibilityHidden(true); Text(x.1).fontWeight(.medium) } }.buttonStyle(CardButton())
                    } } }
                }.frame(maxWidth: 520)
            }.padding(28).frame(maxWidth: .infinity).containerRelativeFrame(.vertical, alignment: .center) { h, _ in max(h, 340) }
        }.fileImporter(isPresented: $picking, allowedContentTypes: Documents.kinds, allowsMultipleSelection: true) { if case .success(let u) = $0 { desk.add(u, to: chat.id) } }
    }
}

struct Welcome: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) var dismiss
    static let points = [("lock.shield", "Everything stays here", "Your questions, documents and answers do not leave this Mac. You need no account, and only need the internet to download a model."), ("doc.text", "Work with your own documents", "Drag a PDF, Word file or photo of a letter into the window and ask questions about it."), ("exclamationmark.bubble", "Keep thinking for yourself", "A language model can be wrong and still sound certain. Check figures, names and advice.")]
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true); VStack(alignment: .leading, spacing: 2) { Text("Welcome to \(Product.name)").font(.title.bold()); Text("Your own assistant, on your own Mac").foregroundStyle(Look.soft) } }
            ForEach(Self.points, id: \.0) { p in HStack(alignment: .top, spacing: 14) { Image(systemName: p.0).font(.title2).foregroundStyle(Look.accent).frame(width: 32).accessibilityHidden(true); VStack(alignment: .leading, spacing: 3) { Text(p.1).font(.headline); Text(p.2).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true) } } }
            if desk.models.isEmpty { Notice("The next screen helps you to get a model: the part that answers your questions.", "shippingbox") }
            else { Picker("Start with", selection: $desk.settings.model) { ForEach(desk.models) { Text("\($0.name): \($0.summary)").tag($0.id) } } }
            HStack { Spacer(); Button("Get started") { desk.settings.welcomed = true; dismiss(); if desk.chats.isEmpty { desk.new() }; desk.load() }.buttonStyle(.borderedProminent).tint(Look.fill).controlSize(.large).keyboardShortcut(.defaultAction) }
        }.padding(30).frame(width: 540).onAppear { if desk.settings.model.isEmpty, let m = desk.models.first { desk.settings.model = m.id } }
    }
}
