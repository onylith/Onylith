// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// The button that fetches a model, how far it is, and what to do when it stops. In the empty window, in the welcome sheet and in Settings.
import AppKit
import SwiftUI

extension Desk {
    /// Models that can be fetched and are not (completely) in the chosen folder yet.
    var offers: [Offer] { Offer.all.filter { !Fetcher.have($0, settings.folder) } }
    func fetch(_ o: Offer) { fetcher.start(o, into: settings.folder) }
    /// The new model is there: show it, and start with it when there was none.
    func fetched(_ o: Offer) { let first = models.isEmpty; refreshModels(); if first, let m = models.first(where: { $0.id == o.main }) { settings.model = m.id }
        let seen = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        if seen { if first, settings.welcomed { load() } } else if !settings.server { NSApp.terminate(nil) } }      // the window was closed long ago: nobody is waiting for a model in the memory, and the app only stayed for the download
}
enum Machine {
    static let memory = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    static let chip: String = { var n = 0; sysctlbyname("machdep.cpu.brand_string", nil, &n, nil, 0); var b = [CChar](repeating: 0, count: max(1, n)); sysctlbyname("machdep.cpu.brand_string", &b, &n, nil, 0); return String(cString: b) }()
    /// Why the models will not run on this Mac, if so. Better to know before 32 GB than after.
    static func trouble(chip: String = chip, memory: Double = memory) -> String? {
        if chip == "Apple M1" || chip.hasPrefix("Apple M1 ") { return "This Mac has an M1 chip. \(Product.name) needs an M2 or newer, so this model will not work here." }
        return memory < 15 ? "This Mac has \(Int(memory.rounded())) GB of memory. This model needs 16 GB, so it will not work here." : nil
    }
}

struct FetchCard: View {
    @EnvironmentObject var desk: Desk
    @ObservedObject var fetcher: Fetcher
    let offer: Offer; var framed = true
    @State private var begun: Int64 = 0
    @State private var sure = false
    private func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    static func time(_ s: Double) -> String { s >= 5400 ? "about \(Int((s / 3600).rounded())) hours left" : s >= 90 ? "about \(Int((s / 60).rounded())) minutes left" : "about a minute left" }
    private var mine: Bool { fetcher.offer == offer }
    private var known: (name: String, summary: String, note: String, memory: Double) { ModelInfo.known[offer.main] ?? (offer.main, "", "", 0) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) { Text(known.name).font(.headline); Spacer(); Text(size(offer.bytes)).foregroundStyle(Look.soft).monospacedDigit() }
            Text(known.summary + ". " + known.note).font(.callout).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true)
            if let t = Machine.trouble() { Notice(t, "exclamationmark.triangle", warn: true).fixedSize(horizontal: false, vertical: true) }
            if mine && fetcher.active {
                ProgressView(value: Double(min(fetcher.got, offer.bytes)), total: Double(offer.bytes)).tint(Look.accent).accessibilityLabel("Download of \(known.name)")
                HStack(alignment: .firstTextBaseline) { Text(line).font(.callout).foregroundStyle(Look.soft).monospacedDigit().fixedSize(horizontal: false, vertical: true); Spacer(minLength: 12); Button("Pause") { fetcher.stop(); look() }.fixedSize() }
            } else {
                if mine, case .failed(let why) = fetcher.state { Notice(why, "exclamationmark.triangle", warn: true).fixedSize(horizontal: false, vertical: true) }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(begun > 0 ? "\(size(begun)) is already here." : "From huggingface.co. This is the only time \(Product.name) uses the internet.").font(.callout).foregroundStyle(Look.soft).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 12)
                    if begun > 0 { Button("Discard…", role: .destructive) { sure = true }.fixedSize() }
                    Button(begun > 0 ? "Continue" : "Download") { desk.fetch(offer) }.buttonStyle(.borderedProminent).tint(Look.fill).fixedSize().disabled(fetcher.active)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(framed ? 16 : 0).background { if framed { RoundedRectangle(cornerRadius: 12).fill(Look.card).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line) } } }
        .onAppear(perform: look).onChange(of: fetcher.state) { look() }
        .confirmationDialog("Discard this download?", isPresented: $sure) { Button("Discard", role: .destructive) { Task { @MainActor in await fetcher.settle()      /* just paused: it may still be closing its file */
            if !fetcher.active { do { try Fetcher.discard(offer, desk.settings.folder) } catch { desk.alert = "The download could not be deleted: \(error.localizedDescription)" } }; look() } }; Button("Cancel", role: .cancel) {} } message: { Text("The \(size(begun)) that is already here is deleted.") }
    }
    private func look() { begun = Fetcher.begun(offer, desk.settings.folder) }
    private var line: String {
        switch fetcher.state {
        case .checking: "Checking what is already here…"
        case .waiting(let why): "Waiting: \(why). It goes on by itself."
        default: "\(size(fetcher.got)) of \(size(offer.bytes))" + (fetcher.speed > 1e4 ? ", \(size(Int64(fetcher.speed))) per second" : "") + (fetcher.left.map { ", " + Self.time($0) } ?? "")
        }
    }
}
