import AppIntents
import SwiftUI
import WidgetKit

struct RefreshPass: AppIntent {
    static let title: LocalizedStringResource = "Refresh campus code"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        _ = try? await Refresh().run(force: true)
        WidgetCenter.shared.reloadTimelines(ofKind: CampusWidget.kind)
        return .result()
    }
}

struct PassEntry: TimelineEntry {
    let date: Date
    let pass: CampusPass?
    let status: String
    let canRefresh: Bool

    init(date: Date, card: Card?) {
        self.date = date
        // Keep cookies, account information and the login out of timeline snapshots.
        pass = card?.pass.valid(on: date) == true ? card?.pass : nil
        canRefresh = card != nil && card?.needsSignIn == false
        if card == nil {
            status = "Connect eCard"
        } else if card?.needsSignIn == true {
            status = "Sign in to PolyU"
        } else {
            status = "Refresh code"
        }
    }
}

struct CampusTimeline: TimelineProvider {
    func placeholder(in context: Context) -> PassEntry {
        PassEntry(date: Date(), card: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PassEntry) -> Void) {
        completion(PassEntry(date: Date(), card: context.isPreview ? nil : try? CardStore().read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PassEntry>) -> Void) {
        Task {
            let card: Card?
            let failed: Bool
            do {
                card = try await Refresh().run()
                failed = false
            } catch {
                card = try? CardStore().read()
                failed = true
            }
            let now = Date()
            let midnight = HongKong.midnight(after: now)
            let current = PassEntry(date: now, card: card)
            var entries = [current]
            if current.pass != nil {
                // Expire the displayed code even when iOS defers the network update.
                entries.append(PassEntry(date: midnight, card: card))
            }
            let policy: TimelineReloadPolicy
            if failed || (current.pass == nil && current.canRefresh) {
                policy = .after(now.addingTimeInterval(15 * 60))
            } else if current.canRefresh {
                policy = .after(midnight.addingTimeInterval(5))
            } else {
                policy = .never
            }
            completion(Timeline(entries: entries, policy: policy))
        }
    }
}

struct WidgetFace: View {
    let entry: PassEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var appearance

    private var foreground: Color { appearance == .dark ? .white : Ink.navy }
    private var accent: Color {
        appearance == .dark ? Ink.mint : Color(red: 0.20, green: 0.30, blue: 0.52)
    }
    private var background: Color {
        appearance == .dark ? Ink.navy : Color(red: 0.945, green: 0.953, blue: 0.976)
    }

    @ViewBuilder private var code: some View {
        if let pass = entry.pass, pass.valid() {
            PassImage(value: pass.qrCode)
        } else {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var label: String {
        entry.pass?.valid() == true ? HongKong.label(entry.date) + " HKT" : entry.status
    }

    var body: some View {
        Group {
            if family == .systemMedium {
                HStack(spacing: 14) {
                    code.aspectRatio(1, contentMode: .fit)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("PolyU Alumni").font(.headline)
                        Text(label).font(.subheadline).foregroundStyle(accent)
                        if entry.canRefresh {
                            Button(intent: RefreshPass()) {
                                Label("Refresh", systemImage: "arrow.clockwise")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)
                            .tint(accent)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: 3) {
                    code
                    Text(label).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
        }
        .foregroundStyle(foreground)
        .padding(10)
        .containerBackground(background, for: .widget)
    }
}

@main
struct CampusWidget: Widget {
    static let kind = "CampusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: CampusTimeline()) { entry in
            WidgetFace(entry: entry)
        }
        .configurationDisplayName("Campus access")
        .description("Your daily PolyU Alumni eCard QR code.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
