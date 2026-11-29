import SwiftUI

// MARK: - Design tokens

enum Theme {
    /// Follows the user's own accent colour from System Settings › Appearance.
    static let accent = Color.accentColor
    static let boost = Color.orange
    static let muted = Color.gray.opacity(0.4)

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

// MARK: - Panel

struct MixerView: View {
    @ObservedObject var model: MixerModel

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            if let message = model.errorMessage {
                ErrorBanner(message: message)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }

            content

            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.035))
        }
        .frame(width: 340)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.apps.map(\.id))
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 26, height: 26)

            Text("MixerBar")
                .font(Theme.rounded(16, .semibold))

            Spacer(minLength: 8)

            OutputChip(name: model.outputName)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.apps.isEmpty {
            EmptyState()
                .padding(.bottom, 18)
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.apps) { app in
                        AppCard(app: app,
                                onVolume: { model.setVolume($0, for: app.id) },
                                onMute: { model.toggleMute(app.id) })
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .frame(maxHeight: 400)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Toggle(isOn: $model.launchAtLogin) {
                Text("Open at login").font(Theme.rounded(12))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Spacer()

            FooterButton(title: "Reset", symbol: "arrow.counterclockwise") { model.resetAll() }
                .help("Set every app back to 100%")
            FooterButton(title: "Quit", symbol: "power") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

// MARK: - App card

private struct AppCard: View {
    let app: MixerApp
    let onVolume: (Float) -> Void
    let onMute: () -> Void
    @State private var hovering = false

    private var volume: Double { Double(app.setting.volume) }
    private var muted: Bool { app.setting.muted }
    private var boosted: Bool { !muted && app.setting.volume > 1.005 }

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(icon: app.icon, playing: app.isPlaying && !muted)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(app.name)
                        .font(Theme.rounded(13, .medium))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(muted ? "Muted" : "\(Int((volume * 100).rounded()))%")
                        .font(Theme.rounded(12, .semibold).monospacedDigit())
                        .foregroundStyle(muted ? Color.secondary : (boosted ? Theme.boost : Color.primary.opacity(0.7)))
                        .contentTransition(.numericText())
                }
                VolumeSlider(value: volume, muted: muted) { onVolume(Float($0)) }
            }

            MuteButton(muted: muted, action: onMute)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.07 : 0.035))
        )
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Set to 100%") { onVolume(1) }
            Button("Set to 50%") { onVolume(0.5) }
            Button("Set to 25%") { onVolume(0.25) }
            Divider()
            Button(muted ? "Unmute" : "Mute", action: onMute)
        }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

private struct AppIconView: View {
    let icon: NSImage?
    let playing: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                } else {
                    Image(systemName: "app.dashed").resizable().foregroundStyle(.secondary)
                }
            }
            .frame(width: 30, height: 30)
            .opacity(playing ? 1 : 0.55)

            if playing {
                PlayingBars()
                    .frame(width: 13, height: 13)
                    .background(Circle().fill(.background).frame(width: 17, height: 17))
                    .offset(x: 4, y: 3)
            }
        }
        .frame(width: 34, height: 34)
    }
}

/// Three little bars that bounce while an app is making sound.
private struct PlayingBars: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { i in
                    let phase = t * 6 + Double(i) * 1.7
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: 2.5, height: 4 + 6 * abs(sin(phase)))
                }
            }
            .frame(height: 10, alignment: .bottom)
        }
    }
}

// MARK: - Controls

/// Custom volume slider: 0–150 %, with a 100 % mark that it gently snaps to,
/// and an orange "boost" zone above 100 %.
private struct VolumeSlider: View {
    let value: Double
    let muted: Bool
    let onChange: (Double) -> Void

    @State private var dragging = false
    private let maxValue = Double(ProcessTap.maxGain)
    private let trackHeight: CGFloat = 6
    private let knobSize: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let unity = 1 / maxValue
            let fraction = muted ? 0 : min(max(value / maxValue, 0), 1)
            let knobX = min(max(width * fraction - knobSize / 2, 0), width - knobSize)

            ZStack(alignment: .leading) {
                // Track
                Capsule()
                    .fill(Color.primary.opacity(0.09))
                    .frame(height: trackHeight)

                // Boost zone tint
                Capsule()
                    .fill(Theme.boost.opacity(0.12))
                    .frame(width: width * (1 - unity), height: trackHeight)
                    .offset(x: width * unity)

                // Filled part: boost (orange) underneath, normal range (accent) on top
                if !muted && value > 1.005 {
                    Capsule()
                        .fill(Theme.boost)
                        .frame(width: width * fraction, height: trackHeight)
                }
                Capsule()
                    .fill(muted ? Theme.muted : Theme.accent)
                    .frame(width: max(trackHeight, width * min(fraction, unity)), height: trackHeight)

                // 100 % mark
                Capsule()
                    .fill(Color.primary.opacity(0.28))
                    .frame(width: 2, height: trackHeight + 6)
                    .offset(x: width * unity - 1)

                // Knob
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.22), radius: dragging ? 3 : 1.5, y: 1)
                    .frame(width: knobSize, height: knobSize)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .offset(x: knobX)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        dragging = true
                        var newValue = Double(gesture.location.x / max(width, 1)) * maxValue
                        newValue = min(max(newValue, 0), maxValue)
                        if abs(newValue - 1) < 0.04 { newValue = 1 }   // gentle snap to 100 %
                        onChange((newValue * 100).rounded() / 100)
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(.easeOut(duration: 0.12), value: dragging)
        }
        .frame(height: knobSize + 2)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue(muted ? "Muted" : "\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            let step = 0.05
            switch direction {
            case .increment: onChange(min(value + step, maxValue))
            case .decrement: onChange(max(value - step, 0))
            @unknown default: break
            }
        }
    }
}

private struct MuteButton: View {
    let muted: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(muted ? Color.white : Color.primary.opacity(0.65))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(muted ? AnyShapeStyle(Color.red.opacity(0.85))
                                        : AnyShapeStyle(Color.primary.opacity(hovering ? 0.12 : 0.06)))
                )
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(muted ? "Unmute" : "Mute")
        .accessibilityLabel(muted ? "Unmute" : "Mute")
    }
}

private struct OutputChip: View {
    let name: String

    private var symbol: String {
        let n = name.lowercased()
        if n.contains("airpods") { return "airpods" }
        if n.contains("headphone") || n.contains("beats") || n.contains("buds") { return "headphones" }
        if n.contains("display") || n.contains("hdmi") || n.contains("tv") { return "tv" }
        if n.contains("macbook") || n.contains("built-in") || n.contains("speakers") { return "laptopcomputer" }
        return "hifispeaker.fill"
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
            Text(name).font(Theme.rounded(11, .medium)).lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .frame(maxWidth: 170, alignment: .trailing)
        .help("Playing through \(name)")
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title).font(Theme.rounded(12))
            }
            .foregroundStyle(hovering ? Color.primary : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(hovering ? 0.08 : 0)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct ErrorBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.boost)
            Text(message)
                .font(Theme.rounded(11))
                .foregroundStyle(.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.boost.opacity(0.12)))
    }
}

private struct EmptyState: View {
    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.12)).frame(width: 56, height: 56)
                Image(systemName: "waveform")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            Text("Nothing's playing")
                .font(Theme.rounded(14, .semibold))
            Text("Play something and it'll show up here\nwith its own volume slider.")
                .font(Theme.rounded(12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }
}
