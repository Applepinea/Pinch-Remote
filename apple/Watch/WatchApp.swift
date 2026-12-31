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
            if let step = probe.step { running(step) } else { NavigationStack { menu } }
        }
        .tint(amber)
        .onAppear { probe.start() }
        .onChange(of: dim) { _, v in probe.setDim(v) }
        .onChange(of: phase) { _, v in probe.setPhase(v) }
    }

    private var settings: some View {
        List {
            Picker("手势", selection: $probe.gesture) {
                ForEach(PinchDetector.Gesture.allCases, id: \.self) { Text($0.label) }
            }
            Picker("灵敏度", selection: $probe.sensitivity) {
                ForEach(PinchDetector.Sensitivity.allCases, id: \.self) { Text($0.label) }
            }
            Text("单击更容易误触。两种都用时，单击会慢约 0.3 秒。").font(.caption2).foregroundStyle(.secondary)
        }
        .navigationTitle("捏合设置")
    }

    private var menu: some View {
        List {
            Section {
                Label(probe.status, systemImage: probe.connected ? "circle.fill" : "circle")
                    .foregroundStyle(probe.connected ? amber : .secondary)
                if !probe.result.isEmpty { Text(probe.result).font(.footnote) }
            }
            NavigationLink { settings } label: {
                VStack(alignment: .leading) {
                    Text("捏合设置")
                    Text("\(probe.gesture.label) · 灵敏度\(probe.sensitivity.label)")
                        .font(.caption2).foregroundStyle(.secondary)
                }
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
            Text("单 \(probe.singles)  双 \(probe.doubles)").font(.title2.monospacedDigit()).foregroundStyle(amber)
            Text(probe.progress).font(.caption.monospacedDigit())
            Button { probe.primary() } label: {
                Text("点屏幕 \(probe.taps)").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            Text("识别：\(probe.gesture.label) · \(probe.sensitivity.label)").font(.caption2)
            Text("\(probe.sessionText) · \(probe.connected ? "已连接" : "未连接")")
                .font(.caption2).foregroundStyle(.secondary)
            Button("停止", role: .destructive) { probe.stop() }.controlSize(.mini)
        }
    }
}

extension PinchDetector.Gesture {
    var label: String {
        switch self {
        case .double: "双击"
        case .single: "单击"
        case .both: "单击和双击"
        }
    }
}

extension PinchDetector.Sensitivity {
    var label: String {
        switch self {
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        }
    }
}
