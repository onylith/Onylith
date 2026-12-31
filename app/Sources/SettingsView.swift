// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
import SwiftUI

struct SettingsView: View {
    @State var first = 0
    var body: some View {
        TabView(selection: $first) {
            General().tabItem { Label("General", systemImage: "gearshape") }.tag(0)
            Models().tabItem { Label("Models", systemImage: "cube") }.tag(1)
            Privacy().tabItem { Label("Privacy", systemImage: "lock.shield") }.tag(2)
            Others().tabItem { Label("Other apps", systemImage: "network") }.tag(3)
        }.frame(width: 600, height: 520).tint(Look.fill)
    }
}

private struct General: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        Form {
            Section { TextEditor(text: $desk.settings.instructions).font(.body).frame(height: 110).accessibilityLabel("Custom instructions") ; Foot("The model knows this in every chat. For example: \"I have a web shop in Belgium. Keep it short and address customers informally.\"") } header: { Text("Custom instructions") }
            Section {
                Picker("Answers", selection: $desk.settings.tone) { ForEach(Tone.allCases) { Text($0.label).tag($0.rawValue) } }.pickerStyle(.segmented)
                Picker("Text size", selection: $desk.settings.textSize) { Text("Small").tag(12.0); Text("Normal").tag(14.0); Text("Large").tag(17.0); Text("Extra large").tag(20.0); if ![12, 14, 17, 20].contains(desk.settings.textSize) { Text("Custom size").tag(desk.settings.textSize) } }
                Toggle("Show model and speed below an answer", isOn: $desk.settings.showSpeed)
            Foot("Precise is better for facts and figures; Creative gives more variation.") }
        }.formStyle(.grouped)
    }
}

private struct Models: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        Form {
            Section {
                if desk.models.isEmpty { Text("No models found yet.").foregroundStyle(Look.soft) }
                ForEach(desk.models) { m in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(m.name).fontWeight(.medium); Text(m.summary + (m.note.isEmpty ? "" : ". " + m.note)).font(.callout).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true)
                            Text("\(ByteCountFormatter.string(fromByteCount: m.bytes, countStyle: .file)) on disk" + (m.memory > 0 ? (m.memory > 11 && Machine.memory > 17 ? ", 12 GB of memory or more, up to about two thirds of what this Mac has" : ", about \(m.memory.formatted(.number.precision(.fractionLength(0...1)))) GB of memory") : "")).font(.caption).foregroundStyle(Look.soft)
                        }; Spacer()
                        if m == desk.model { Label("Selected", systemImage: "checkmark").foregroundStyle(Look.accent) } else { Button("Use") { desk.choose(m) }.accessibilityLabel("Use \(m.name)") }
                    }.padding(.vertical, 2)
                }
            Foot("These models are uncensored: they also answer where other assistants refuse. What you do with an answer is your responsibility.") }
            if !desk.offers.isEmpty { Section { ForEach(desk.offers) { FetchCard(fetcher: desk.fetcher, offer: $0, framed: false) } } header: { Text("Download") } }
            Section {
                LabeledContent("Folder") { HStack { Text(desk.settings.folder.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled); FolderButton(fetcher: desk.fetcher, title: "Change…") } }
                Picker("Unload from memory", selection: $desk.settings.idleMinutes) { Text("after 5 minutes").tag(5); Text("after 15 minutes").tag(15); Text("after an hour").tag(60); Text("never").tag(0) }
            Foot("A model uses a lot of memory. After a while without questions \(Product.name) frees it; the next question then takes a few seconds longer.") }
            Section { Toggle("Faster writing with Qwen4", isOn: $desk.settings.preferMemory)
            Foot("Qwen4 then prefers the parts of the model that are already in memory. The same question can get slightly different words. Off: slower. A change loads the model again.") }
        }.formStyle(.grouped).onAppear { desk.refreshModels() }
    }
}

private struct Privacy: View {
    @EnvironmentObject var desk: Desk
    @State private var sure = false
    @State private var size: Int64 = 0
    var body: some View {
        Form {
            Section { Label(Place.portable ? "\(Product.name) sends nothing about you to the internet. It only connects when you download a model. Your chats are in the folder \"\(Place.home.lastPathComponent)\" next to the app. Anyone who gets hold of that disk can read them, unless the disk itself is encrypted." : "\(Product.name) sends nothing about you to the internet. It only connects when you download a model. Your chats are on this Mac, readable only by your user account. Turn on FileVault to protect them also if the Mac is stolen.", systemImage: "lock.shield").fixedSize(horizontal: false, vertical: true); Foot("If you make backups with Time Machine, your chats are in there too. If you delete a chat here, it stays in older backups.") }
            Section {
                Toggle("Keep text already read, for faster answers", isOn: $desk.settings.rememberPrompts)
                LabeledContent("In use now", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            Foot("The model then remembers on disk what it has already read, at most 3 GB per model (8 GB for Qwen4, which can read much longer texts). If you delete a chat, this is erased for all chats; long texts are then read once more. Temporary chats are never kept here.") }
            Section {
                Button("Show folder with chats") { try? Place.make(Place.chats); NSWorkspace.shared.open(Place.chats) }
                Button("Delete all chats…", role: .destructive) { sure = true }.disabled(desk.chats.isEmpty && desk.files.all().isEmpty)
            }
        }.formStyle(.grouped).onAppear { size = Prepared.bytes() }
        .confirmationDialog("Delete all chats?", isPresented: $sure) { Button("Delete all", role: .destructive) { desk.deleteAll(); size = Prepared.bytes() }; Button("Cancel", role: .cancel) {} } message: { Text("This cannot be undone.") }
    }
}

private struct Others: View {
    @EnvironmentObject var desk: Desk
    @State private var port = ""
    var valid: Bool { (Int(port).map { (1024...65535).contains($0) }) ?? false }
    var body: some View {
        Form {
            Section { Toggle("Let other apps on this Mac use the model", isOn: $desk.settings.server) ; Foot("For example a text editor in which you can set your own AI server (type: OpenAI). Only apps on this Mac that have the key below get in. The model then stays in memory.") }
            if desk.settings.server {
                Section { ServerState(engine: desk.engine) }
                Section {
                    LabeledContent("Address") { HStack { Text(verbatim: "http://127.0.0.1:\(desk.settings.port)/v1").textSelection(.enabled); CopyButton(text: "http://127.0.0.1:\(desk.settings.port)/v1", what: "address") } }
                    LabeledContent("Key") { HStack { Text(desk.settings.key).font(.system(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle); CopyButton(text: desk.settings.key, what: "key") } }
                    LabeledContent("Port") { HStack { TextField("Port", text: $port).labelsHidden().frame(width: 80).onSubmit(apply); Button("Apply", action: apply).disabled(!valid || Int(port) == desk.settings.port) } }
                    if !valid { Notice("Choose a number from 1024 to 65535.", "exclamationmark.triangle", warn: true) }
                    Button("Make a new key") { desk.settings.key = Desk.newKey() }
                }
            }
        }.formStyle(.grouped).onAppear { port = String(desk.settings.port) }
    }
    private func apply() { if valid, let p = Int(port) { desk.settings.port = p } }
}

private struct Foot: View {
    let text: String; init(_ t: String) { text = t }
    var body: some View { Text(text).font(.callout).foregroundStyle(Look.soft).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
}

private struct ServerState: View {
    @EnvironmentObject var desk: Desk
    @ObservedObject var engine: Engine
    var body: some View {
        switch engine.state {
        case .ready where engine.options == desk.engineOptions: Label("Ready to use", systemImage: "checkmark.circle.fill").foregroundStyle(Look.accent)
        case .failed(let why): HStack { Notice(why, "exclamationmark.triangle", warn: true); Spacer(); Button("Try again") { desk.load() } }
        default: Label(desk.busy != nil ? "Starts as soon as the current answer is finished" : desk.model == nil ? "There is no model yet" : "Starting…", systemImage: "hourglass").foregroundStyle(Look.soft)
        }
    }
}
