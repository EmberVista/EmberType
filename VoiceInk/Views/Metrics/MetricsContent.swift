import SwiftUI
import SwiftData

struct MetricsContent: View {
    let licenseState: LicenseViewModel.LicenseState
    @Environment(\.modelContext) private var context
    @AppStorage("EmberTypingSpeed") private var speed = 35
    @State private var period = Period.all
    @State private var usage: Usage?
    @State private var pace = false
    @State private var showKeyboardShortcuts = false
    @State private var refresh = 0

    private enum Period: Int, CaseIterable {
        case today = 1, week = 7, month = 30, all = 0
        var label: String {
            switch self {
            case .today: "Today"
            case .week: "7 days"
            case .month: "30 days"
            case .all: "All history"
            }
        }
        var start: Date? {
            guard self != .all else { return nil }
            let calendar = Calendar.current
            return calendar.date(byAdding: .day, value: 1 - rawValue, to: calendar.startOfDay(for: Date()))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Picker("Show usage for", selection: $period) {
                        ForEach(Period.allCases, id: \.rawValue) { p in Text(p.label).tag(p) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 330)
                    Spacer()
                    Button { pace = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "keyboard")
                            Text("Typing at \(speed) wpm")
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                    }
                    .buttonStyle(EmberButtonStyle(kind: .link))
                    .popover(isPresented: $pace, arrowEdge: .bottom) { speedPicker }
                }
                if let usage {
                    if usage.failed {
                        VStack(spacing: 10) {
                            Text("Couldn’t load usage from History.").font(.headline)
                            Button("Try again") { refresh += 1 }.buttonStyle(EmberButtonStyle())
                        }.frame(maxWidth: .infinity, minHeight: 210).emberPanel()
                    } else if usage.count == 0 {
                        empty
                    } else {
                        comparison(usage)
                        totals(usage)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 260)
                }
                Label("Based on original text and audio duration in saved History. Deleting a transcript updates these totals.",
                      systemImage: "lock")
                    .font(.callout).foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                DisclosureGroup("Help and resources") {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .top, spacing: 18) {
                            HelpAndResourcesSection()
                            DashboardPromotionsSection(licenseState: licenseState)
                        }
                        HStack(spacing: 12) {
                            KeyboardShortcutsButton(showKeyboardShortcuts: $showKeyboardShortcuts)
                            CopySystemInfoButton()
                        }
                    }.padding(.top, 12)
                }
            }
            .padding(.horizontal, 30).padding(.bottom, 30)
        }
        .task(id: [period.rawValue, refresh]) {
            usage = nil
            let store = context.container
            let start = period.start
            let reader = Task.detached(priority: .utility) {
                await UsageReader(modelContainer: store).read(since: start)
            }
            let result = await withTaskCancellationHandler(operation: { await reader.value },
                                                           onCancel: { reader.cancel() })
            if !Task.isCancelled { usage = result }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in refresh += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refresh += 1 }
    }

    private var speedPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your typing speed").font(.headline)
            Text("Choose the number of words you usually type in a minute. This only changes your estimates on this Mac.")
                .font(.callout).foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
            Stepper("\(speed) words per minute", value: $speed, in: 10...150, step: 5)
            HStack {
                Button("Reset to 35") { speed = 35 }.buttonStyle(EmberButtonStyle(kind: .link))
                Spacer()
                Button("Done") { pace = false }.buttonStyle(EmberButtonStyle(kind: .primary))
            }
        }.padding(20).frame(width: 295)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar").font(.system(size: 25)).foregroundStyle(Ember.ink)
            Text("No saved transcripts in this period").font(.headline)
            Text(TranscriptionDelivery.immediate
                 ? "Saving to History is off. Practice and unsaved results stay out of these totals."
                 : "Try another date range or save a transcript to see your activity here.")
                .font(.callout).foregroundStyle(Ember.secondary)
        }.multilineTextAlignment(.center).padding(24)
            .frame(maxWidth: .infinity, minHeight: 210).emberPanel()
    }

    private func duration(_ seconds: Double) -> String {
        let seconds = seconds.rounded()
        guard seconds >= 1, seconds.isFinite else { return seconds > 0 ? "<1 sec" : "0 sec" }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        return formatter.string(from: seconds) ?? "—"
    }

    private func comparison(_ usage: Usage) -> some View {
        let typing = usage.typingSeconds(at: speed)
        let maximum = max(1, typing, usage.seconds)
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Estimated time saved").font(.callout).foregroundStyle(Ember.secondary)
                Text(duration(usage.savedSeconds(at: speed)))
                    .font(.system(size: 32, weight: .bold)).monospacedDigit().foregroundStyle(Ember.ink)
            }.accessibilityElement(children: .combine)
            bar("Typing", typing, maximum, Ember.secondary.opacity(0.53))
            bar("Recorded audio", usage.seconds, maximum, Ember.gold)
            Text("Compares the length of your recordings with typing the same words at \(speed) words per minute.")
                .font(.callout).foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(22).emberPanel()
    }

    private func bar(_ title: String, _ seconds: Double, _ maximum: Double, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 107, alignment: .leading)
            GeometryReader { geometry in
                Capsule().fill(Ember.line)
                Capsule().fill(color).frame(width: geometry.size.width * min(1, seconds / maximum))
            }.frame(height: 9).accessibilityHidden(true)
            Text(duration(seconds)).monospacedDigit().fontWeight(.medium).frame(minWidth: 102, alignment: .trailing)
        }.accessibilityElement(children: .combine)
    }

    private func totals(_ usage: Usage) -> some View {
        HStack(spacing: 18) {
            stat("Saved sessions", usage.count.formatted(), "waveform")
            Divider()
            stat("Words", usage.words.formatted(), "text.alignleft")
            Divider()
            stat("Words per minute", usage.speakingRate > 0 ? usage.speakingRate.formatted(.number.precision(.fractionLength(0))) : "—", "speedometer")
            Divider()
            stat("Est. keystrokes", (usage.words * 5).formatted(), "keyboard")
                .help("Estimated at five keystrokes per word")
        }.padding(.vertical, 7)
    }

    private func stat(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(Ember.ink)
            Text(value).font(.system(size: 22, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            Text(title).font(.callout).foregroundStyle(Ember.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

private struct KeyboardShortcutsButton: View {
    @Binding var showKeyboardShortcuts: Bool

    var body: some View {
        Button(action: {
            showKeyboardShortcuts = true
        }) {
            HStack(spacing: 8) {
                Image(systemName: "command")
                    .font(.system(size: 13, weight: .medium))

                Text("Keyboard Shortcuts")
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(.thinMaterial))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showKeyboardShortcuts, arrowEdge: .bottom) {
            KeyboardShortcutsListView()
        }
    }
}

private struct CopySystemInfoButton: View {
    @State private var isCopied: Bool = false

    var body: some View {
        Button(action: {
            copySystemInfo()
        }) {
            HStack(spacing: 8) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .rotationEffect(.degrees(isCopied ? 360 : 0))
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isCopied)

                Text(isCopied ? "Copied!" : "Copy System Info")
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isCopied)
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(.thinMaterial))
        }
        .buttonStyle(.plain)
        .scaleEffect(isCopied ? 1.1 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isCopied)
    }

    private func copySystemInfo() {
        SystemInfoService.shared.copySystemInfoToClipboard()

        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            isCopied = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                isCopied = false
            }
        }
    }
}
