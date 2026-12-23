import SwiftUI
import Charts
import FumesCore

private let appName = "Fumes"

private func number(_ n: Double) -> String {
    n.formatted(.number.precision(.fractionLength(0...1)))
}

private func interval(_ seconds: Double) -> String {
    let minutes = Int(ceil(seconds / 60))
    if minutes >= 1440 { return L("%@d %@h", (minutes / 1440).formatted(), (minutes % 1440 / 60).formatted()) }
    if minutes >= 60 { return L("%@h %@m", (minutes / 60).formatted(), (minutes % 60).formatted()) }
    return L("%@ min", minutes.formatted())
}

private extension Provider {
    var tint: Color {
        switch self {
        case .claude: return .orange
        case .codex: return .teal
        case .gemini: return .blue
        }
    }
    var logoName: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .gemini: return "gemini"
        }
    }
}

struct Indicator: View {
    @ObservedObject var model: Monitor

    static let logos: [Provider: NSImage] = {
        var images = [Provider: NSImage]()
        for provider in Provider.allCases {
            guard let url = textBundle.url(forResource: provider.logoName, withExtension: "svg"),
                  let image = NSImage(contentsOf: url) else { continue }
            image.size = NSSize(width: 15, height: 15)
            images[provider] = image
        }
        return images
    }()

    var title: (text: Text, label: String) {
        var parts = model.demo ? [L("Demo")] : []
        var text = Text(verbatim: parts.first ?? "")
        let separator = "  "
        for p in Provider.allCases where model.enabled(p) {
            if !parts.isEmpty { text = text + Text(verbatim: separator) }
            if let logo = Self.logos[p] {
                text = text + Text(Image(nsImage: logo)).baselineOffset(-3)
            } else {
                text = text + Text(verbatim: String(p.displayName.prefix(2)))
            }
            let readings = model.values[p] ?? []
            let current = readings.filter(model.current)
            let suffix: String
            if let high = current.map(\.used).max() {
                let value = percent(high)
                let stale = current.count < readings.count
                suffix = " " + value + (stale ? " !" : "")
                parts.append(stale ? L("%@ %@, another window is out of date", p.displayName, value)
                                   : L("%@ %@", p.displayName, value))
            } else {
                suffix = " —"
                parts.append(L("%@ has no current data", p.displayName))
            }
            text = text + Text(verbatim: suffix)
        }
        if parts.isEmpty { return (Text(appName), appName) }
        return (text, L("%@. Highest usage by provider. %@", appName, parts.joined(separator: separator)))
    }

    private func menuImage(_ text: Text) -> CGImage? {
        // MenuBarExtra precisa de uma única imagem para preservar símbolos intercalados com texto.
        let renderer = ImageRenderer(content: text.font(.system(size: 13)).monospacedDigit())
        renderer.scale = 2
        return renderer.cgImage
    }

    var body: some View {
        let title = title
        if let image = menuImage(title.text) {
            Image(image, scale: 2, label: Text(title.label)).renderingMode(.template)
        } else {
            title.text.monospacedDigit().accessibilityLabel(title.label)
        }
    }
}

// O MenuBarExtra não encolhe a janela quando o conteúdo diminui.
private struct FitWindow: NSViewRepresentable {
    let height: CGFloat
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window, abs(window.frame.height - height) > 0.5 else { return }
            var frame = window.frame
            frame.origin.y += frame.height - height
            frame.size.height = height
            window.setFrame(frame, display: true)
        }
    }
}

struct Panel: View {
    @ObservedObject var model: Monitor
    @State var settings = false
    @State private var provider: Provider = .claude
    @State private var duration: Int? = 10080

    private var selected: Reading? {
        let all = Provider.allCases.flatMap { model.values[$0] ?? [] }
        return all.first { $0.provider == provider && $0.minutes == duration } ?? all.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "gauge.with.dots.needle.67percent").font(.title2).accessibilityHidden(true)
                Text(appName).font(.title3.bold())
                if model.demo {
                    Text(L("DEMO")).font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(.primary.opacity(0.08), in: Capsule())
                }
                Spacer()
                Button { settings.toggle() } label: {
                    Image(systemName: settings ? "chevron.backward" : "gearshape")
                }.help(settings ? L("Back to Quotas") : L("Settings")).accessibilityLabel(settings ? L("Back") : L("Settings"))
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .help(L("Quit %@", appName)).accessibilityLabel(L("Quit"))
            }.font(.system(size: 15)).buttonStyle(.plain)
            if let message = model.problem { Text(message).font(.callout).fixedSize(horizontal: false, vertical: true) }
            if settings {
                Preferences(model: model)
            } else {
                ForEach(Provider.allCases, id: \.self) { p in
                    card(p)
                }
                if let selected, let history = model.store?.history(selected, now: model.now) {
                    HistoryView(sample: selected, history: history,
                                current: model.current(selected),
                                now: model.now)
                }
                Link(destination: URL(string: "https://gemini.google.com/usage")!) {
                    HStack {
                        Image(systemName: "arrow.up.right.square").accessibilityHidden(true)
                        Text(L("Gemini on the web"))
                        Spacer()
                        Text(L("Web limits may differ")).font(.callout).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(12).frame(width: 404).fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(GeometryReader { FitWindow(height: $0.size.height) })
    }

    private func card(_ p: Provider) -> some View {
        let readings = model.values[p] ?? []
        let separateTimes = Set(readings.map(\.time)).count > 1
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(p.displayName).font(.headline)
                Spacer()
                if !separateTimes, let time = readings.first?.time {
                    Text(L("Updated %@", timestamp(time)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.enabled(p) {
                    Button { model.refresh(p) } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(L("Refresh %@", p.displayName)).help(L("Refresh %@", p.displayName))
                }
            }
            if !model.enabled(p) {
                HStack {
                    Text(L("Integration off")).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Set Up")) { settings = true }
                }
            } else {
                if let message = model.messages[p] { Text(message).font(.callout) }
                else if readings.isEmpty { Text(L("Waiting for usage data…")).foregroundStyle(.secondary) }
                ForEach(readings, id: \.minutes) { r in
                    Button { provider = p; duration = r.minutes } label: {
                        window(r, tint: p.tint, showTime: separateTimes)
                    }.help(L("Show history for %@", r.label))
                }
                if readings.contains(where: { model.current($0) && $0.used >= 70 }),
                   let other = model.alternative(p) {
                    Text(L("Consider switching to %@.", other.displayName)).font(.callout)
                }
            }
        }.buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 8)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }

    private func timestamp(_ time: Date) -> String {
        time.formatted(.dateTime.day().month(.twoDigits).hour().minute())
    }

    private func window(_ r: Reading, tint: Color, showTime: Bool) -> some View {
        let fresh = model.current(r)
        let expired = r.reset.map { $0 <= model.now } ?? false
        let elapsed = fresh ? r.elapsed(model.now) : nil
        let state = expired ? L("Out of date, waiting for confirmation") :
            (!fresh ? L("Out of date") : r.reset.map { L("Resets in %@", interval($0.timeIntervalSince(model.now))) } ?? L("Reset time unknown"))
        let pace = elapsed.map { L("%@ of time elapsed", percent($0)) }
        let used = L("%@ used", percent(r.used))
        let details = [pace, L("Updated %@", timestamp(r.time))].compactMap { $0 }.joined(separator: ". ")
        return VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text(r.label).fontWeight(.medium)
                if selected == r { Image(systemName: "chart.bar.fill").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if showTime { Text(timestamp(r.time)).font(.caption).foregroundStyle(.secondary) }
                Text(used).fontWeight(.semibold).monospacedDigit()
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.1))
                    Capsule().fill(fresh ? tint : .secondary).frame(width: g.size.width * r.used / 100)
                    if let elapsed {
                        Rectangle().fill(.primary).frame(width: 2, height: 10)
                            .offset(x: (g.size.width - 2) * elapsed / 100)
                    }
                }
            }.frame(height: 8)
            HStack {
                Text(state)
                Spacer()
                if let pace { Text(pace) }
            }.foregroundStyle(.secondary).font(.caption)
        }.contentShape(Rectangle()).accessibilityElement(children: .ignore)
            .accessibilityLabel(L("%@, %@, %@. %@. %@", r.provider.displayName, r.label, used, state, details))
            .accessibilityHint(L("Show history")).accessibilityAddTraits(selected == r ? .isSelected : [])
    }
}

func dailyAverage(_ days: Int) -> String {
    String.localizedStringWithFormat(L("dailyAverage"), days)
}

private struct HistoryView: View {
    let sample: Reading
    let history: History
    let current: Bool
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L("Last %@ days", 7.formatted())).font(.headline)
                Spacer()
                Text(L("%@ · %@", sample.provider.displayName, sample.label)).font(.caption).foregroundStyle(.secondary)
            }
            if history.days.suffix(7).contains(where: { $0.points != nil }) {
                let week = history.days.suffix(7)
                let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
                let boundaries = week.map(\.id) + [Calendar.current.startOfDay(for: tomorrow)]
                Chart(Array(week)) { day in
                    if let points = day.points {
                        BarMark(x: .value(L("Day"), day.id, unit: .day), y: .value(L("Percentage points"), points),
                                width: .ratio(0.52))
                            .foregroundStyle(sample.provider.tint)
                            .cornerRadius(3)
                            .annotation(position: .top, spacing: 1) { Text(number(points)).font(.caption2) }
                    }
                }
                .chartXScale(domain: boundaries[0]...boundaries[7])
                .chartXAxis {
                    AxisMarks(values: boundaries) { axis in
                        AxisValueLabel(centered: true) {
                            if let day = axis.as(Date.self) {
                                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            }
                        }
                    }
                }
                .chartYAxis(.hidden).chartYScale(range: .plotDimension(startPadding: 0, endPadding: 14))
                .frame(height: 67).accessibilityLabel(L("Observed usage in percentage points"))
            }
            Text(L("Observed usage in percentage points (pp)")).font(.caption).foregroundStyle(.secondary)
            ForEach([7, 30], id: \.self) { period in
                HStack {
                    Text(dailyAverage(period))
                    Spacer()
                    if let mean = history.average(period) {
                        Text(L("%@ pp", number(mean))).bold()
                        if let delta = history.comparison(period) {
                            Text(L("Today %@ pp", (delta > 0 ? "+" : "") + number(delta))).foregroundStyle(.secondary)
                        } else { Text(L("Today: not enough data")).foregroundStyle(.secondary) }
                    } else { Text(L("Not enough data")).foregroundStyle(.secondary) }
                }
            }
            if current, let end = history.forecast {
                Label(L("May reach the limit in %@", interval(end.timeIntervalSince(now))), systemImage: "exclamationmark.triangle")
            } else if !current || !history.enoughForForecast {
                Text(L("Not enough data for a forecast")).foregroundStyle(.secondary)
            } else {
                Text(L("Unlikely to reach the limit before reset")).foregroundStyle(.secondary)
            }
            Divider()
        }.font(.callout)
    }
}

private struct Preferences: View {
    @ObservedObject var model: Monitor
    private func flag(_ key: String) -> Binding<Bool> {
        Binding(get: { model.flags.contains(key) }, set: { model.set(key, $0) })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Integrations")).font(.headline)
            ForEach(Provider.allCases, id: \.self) { p in
                HStack {
                    Toggle(p.displayName, isOn: flag(p.rawValue))
                    Spacer()
                    if model.executables[p, default: ""].isEmpty {
                        Text(L("CLI: Automatic")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button(L("Auto-Detect")) { model.choose("", for: p) }
                    }
                    Button(L("Choose…")) {
                        let panel = NSOpenPanel()
                        panel.prompt = L("Choose")
                        panel.message = L("Select the official %@ executable.", p.command)
                        panel.canChooseDirectories = false
                        panel.begin { result in
                            if result == .OK, let url = panel.url { model.choose(url.path, for: p) }
                        }
                    }.accessibilityLabel(L("Choose the CLI for %@", p.displayName))
                }
            }
            Text(L("Claude uses /usage. Gemini uses the Antigravity CLI (agy)."))
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Divider()
            Toggle(L("Alerts"), isOn: Binding(get: { model.flags.contains("alertas") }, set: model.toggleAlerts))
            Group {
                HStack { ForEach([70, 85, 95], id: \.self) { n in Toggle(percent(Double(n)), isOn: flag(String(n))) } }
                Toggle(L("Warn before I reach the limit"), isOn: flag("risco"))
                Toggle(L("Quota reset confirmed"), isOn: flag("renovou"))
            }.disabled(!model.flags.contains("alertas"))
            Divider()
            Toggle(L("Open at Login"), isOn: Binding(get: { model.login }, set: model.toggleLogin))
        }.disabled(model.demo)
    }
}
