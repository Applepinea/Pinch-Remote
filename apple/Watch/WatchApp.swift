import SwiftUI

@main
struct WatchApp: App {
    @StateObject private var probe = Probe()

    var body: some Scene {
        WindowGroup { ProbeView().environmentObject(probe) }
    }
}

/// Plain on purpose: this screen exists to gather evidence, not to ship.
struct ProbeView: View {
    @EnvironmentObject private var probe: Probe
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.scenePhase) private var phase
    private let amber = Color(red: 1, green: 0.66, blue: 0.2)

    var body: some View {
        Group {
            if let step = probe.step { running(step) } else { menu }
        }
        .tint(amber)
        .onAppear { probe.start() }
        .onChange(of: dim) { _, v in probe.setDim(v) }
        .onChange(of: phase) { _, v in probe.setPhase(v) }
    }

    private var menu: some View {
        List {
            Section {
                Label(probe.status, systemImage: probe.connected ? "circle.fill" : "circle")
                    .foregroundStyle(probe.connected ? amber : .secondary)
                if !probe.result.isEmpty { Text(probe.result).font(.footnote) }
            }
            Picker("灵敏度", selection: $probe.sensitivity) {
                Text("低").tag(PinchDetector.Sensitivity.low)
                Text("中").tag(PinchDetector.Sensitivity.medium)
                Text("高").tag(PinchDetector.Sensitivity.high)
            }
            ForEach(Probe.Step.allCases) { step in
                Button { probe.run(step) } label: {
                    VStack(alignment: .leading) {
                        Text(step.title)
                        Text(step.hint).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .disabled(!probe.connected)
            }
        }
    }

    private func running(_ step: Probe.Step) -> some View {
        VStack(spacing: 6) {
            Text("捏合 \(probe.pinches)").font(.title2.monospacedDigit()).foregroundStyle(amber)
            Text(probe.progress).font(.caption.monospacedDigit())
            Button { probe.primary() } label: {
                Text("点屏幕 \(probe.taps)").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            Text(step.hint).font(.caption2).multilineTextAlignment(.center)
            Text("\(probe.sessionText) · \(probe.connected ? "已连接" : "未连接")")
                .font(.caption2).foregroundStyle(.secondary)
            Button("停止", role: .destructive) { probe.stop() }.controlSize(.mini)
        }
    }
}
