import SwiftUI
import WatchConnectivity

@main
struct PhoneApp: App {
    @StateObject private var model = PhoneModel()

    var body: some Scene {
        WindowGroup { ConfigView().environmentObject(model) }
    }
}

/// The iPhone only edits the settings. The watch talks to the PC by itself.
final class PhoneModel: ObservableObject {
    @Published var settings = Settings.load() {
        didSet {
            guard settings != oldValue else { return }
            if !receiving {
                settings.edited = Date().timeIntervalSince1970
                sync.send(settings)
            }
            settings.save()
        }
    }
    @Published var watch = "正在连接手表…"
    private var receiving = false
    private let sync = Sync()

    init() {
        sync.onSettings = { [weak self] s in
            guard let self else { return }
            self.receiving = true
            self.settings = s
            self.receiving = false
        }
        sync.onState = { [weak self] in
            let s = WCSession.default
            self?.watch = !s.isPaired ? "没有配对的 Apple Watch"
                : !s.isWatchAppInstalled ? "手表上还没有安装 Pinch Remote"
                : s.isReachable ? "手表已打开，改动立刻生效" : "改动会在手表打开后生效"
        }
        sync.start(settings)
    }
}

/// The icon's light and dark colours, following the system.
private enum Look {
    static func pick(_ light: Color, _ dark: Color) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
    }
    static let back = pick(Palette.shell, Palette.night)
    static let card = pick(Palette.paper, Palette.slate)
    static let ink = pick(Palette.slate, Palette.paper)
    static let accent = pick(Palette.purple, Palette.lavender)
}

struct ConfigView: View {
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    pad.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                } footer: {
                    Text(model.watch)
                }
                Section {
                    choices("陀螺仪", $model.settings.gyro)
                    if model.settings.gyro != .off { slider("速度", $model.settings.gyroStep) }
                    choices("表冠", $model.settings.crown)
                } footer: {
                    Text("转动手腕控制鼠标或摇杆，转动表冠滚动页面。")
                }
                Section {
                    Picker("捏合", selection: $model.settings.gesture) {
                        ForEach([PinchDetector.Gesture.both, .double, .single], id: \.self) { Text($0.label).tag($0) }
                    }
                    if model.settings.uses(.double) { slider("捏两下灵敏度", $model.settings.doubleStep) }
                    if model.settings.uses(.single) { slider("捏一下灵敏度", $model.settings.singleStep) }
                    if model.settings.uses(.double) { Toggle("用苹果官方双击", isOn: $model.settings.systemDouble) }
                } footer: {
                    Text("越灵敏越容易误触。官方双击更稳，但慢约 1 秒，只在亮屏时有效。")
                }
                Section { choices("震动", $model.settings.haptic) }
            }
            .listRowBackground(Look.card)
            .scrollContentBackground(.hidden)
            .background(Look.back)
            .navigationTitle("Pinch Remote")
        }
        .foregroundStyle(Look.ink)
        .tint(Look.accent)
    }

    /// The same two keys as on the watch; tap one to change it.
    private var pad: some View {
        VStack(spacing: 10) {
            ForEach(Slot.allCases, id: \.self) { slot in
                NavigationLink { KeyPicker(slot: slot) } label: {
                    VStack(spacing: 2) {
                        Text(Keys.name(model.settings[slot])).font(.system(size: slot == .double ? 44 : 28, weight: .semibold, design: .rounded))
                        Text(slot.rawValue).font(.subheadline).opacity(0.75)
                    }
                    .frame(maxWidth: .infinity, minHeight: slot == .double ? 150 : 84)
                    .foregroundStyle(slot == .double ? Palette.paper : Palette.night)
                    .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(slot == .double ? Palette.purple : Palette.lavender))
                    .opacity(model.settings.uses(slot) ? 1 : 0.35)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func choices<T: CaseIterable & Hashable & RawRepresentable>(_ title: String, _ value: Binding<T>) -> some View
    where T.RawValue == String, T.AllCases: RandomAccessCollection {
        Picker(title, selection: value) { ForEach(T.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
    }

    private func slider(_ title: String, _ step: Binding<Int>) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: stepLabel(step.wrappedValue))
            Slider(value: Binding(get: { Double(step.wrappedValue) }, set: { step.wrappedValue = Int($0.rounded()) }), in: -3...3, step: 1)
        }
    }
}

/// All keys at once: there is room for them here.
struct KeyPicker: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    let slot: Slot
    @State private var group = Keys.Group.keyboard

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("类型", selection: $group) { ForEach(Keys.Group.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                keys("常用", Keys.common(group))
                ForEach(Keys.more(group), id: \.title) { keys($0.title, $0.keys) }
                Button("不使用") { choose(0) }.frame(maxWidth: .infinity)
            }
            .padding()
        }
        .background(Look.back)
        .navigationTitle(slot.rawValue)
        .onAppear { group = Keys.group(model.settings[slot]) ?? .keyboard }
    }

    private func keys(_ title: String, _ list: [(code: UInt16, name: String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote).opacity(0.7)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 8)], spacing: 8) {
                ForEach(list, id: \.code) { key in
                    let chosen = key.code == model.settings[slot]
                    Button { choose(key.code) } label: {
                        Text(key.name).lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(chosen ? Palette.paper : Look.ink)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(chosen ? Palette.purple : Look.card))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func choose(_ code: UInt16) {
        model.settings[slot] = code
        dismiss()
    }
}
