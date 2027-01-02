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
            // Setting a published property in its own didSet runs didSet again.
            guard !assigning, settings != oldValue else { return }
            assign { settings.edited = Date().timeIntervalSince1970 }
            settings.save()
            sync.send(settings)
        }
    }
    @Published var watch = L("正在连接手表…")
    private var assigning = false
    private let sync = Sync()

    init() {
        sync.onSettings = { [weak self] s in
            guard let self else { return }
            self.assign { self.settings = s }
            s.save()
        }
        sync.onState = { [weak self] in
            let s = WCSession.default
            self?.watch = !s.isPaired ? L("没有配对的 Apple Watch")
                : !s.isWatchAppInstalled ? L("手表上还没有安装 Pinch Remote")
                : s.isReachable ? L("手表已打开，改动立刻生效") : L("改动会在手表打开后生效")
        }
        sync.start(settings)
        #if targetEnvironment(simulator)
        if UserDefaults.standard.string(forKey: "demo") == "both" {
            settings.doubleKey = 0x0D
            settings.touchKeys = [0x102, 0x1B, 0xB3, 0x201]
        }
        #endif
    }

    /// Changes `settings` without counting it as an edit made here.
    private func assign(_ change: () -> Void) {
        assigning = true
        change()
        assigning = false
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

/// The home screen decides between light and dark by itself, unless one is chosen here.
private enum AppIcon: String, CaseIterable {
    case auto = "自动", light = "浅色", dark = "深色"

    var file: String? { self == .auto ? nil : self == .light ? "IconLight" : "IconDark" }
    static var current: AppIcon { allCases.first { $0.file == UIApplication.shared.alternateIconName } ?? .auto }
}

struct ConfigView: View {
    @EnvironmentObject private var model: PhoneModel
    @State private var picking: Target?
    @State private var icon = AppIcon.current

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
            Form {
                Group {
                Section {
                    pad.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                } footer: {
                    Text(model.watch)
                }
                touchKeys
                Section {
                    choices("陀螺仪", $model.settings.gyro)
                    if model.settings.gyro != .off { slider("陀螺仪灵敏度", $model.settings.gyroStep) }
                    choices("表冠", $model.settings.crown)
                    if model.settings.crown != .off { slider("表冠灵敏度", $model.settings.crownStep) }
                } footer: {
                    Text("转动手腕控制鼠标或摇杆，表冠可以滚动、缩放、调音量或按方向键。")
                }
                Section {
                    Picker("捏合", selection: $model.settings.gesture) {
                        ForEach([PinchDetector.Gesture.both, .double, .single], id: \.self) { Text($0.label).tag($0) }
                    }
                    if model.settings.uses(.single) { slider("捏一下灵敏度", $model.settings.singleStep, Settings().singleStep) }
                    if model.settings.uses(.double) { slider("捏两下灵敏度", $model.settings.doubleStep, Settings().doubleStep) }
                    if model.settings.uses(.double) { Toggle("用苹果官方双击", isOn: $model.settings.systemDouble) }
                } footer: {
                    Text("越灵敏越容易误触。官方双击更稳，但慢约 1 秒，只在亮屏时有效。")
                }
                Section { choices("震动", $model.settings.haptic) }
                Section {
                    Toggle("熄屏防误触", isOn: $model.settings.touchLock)
                } footer: {
                    Text("手表熄屏时，第一下只点亮屏幕，不按键。捏合、表冠和转手腕照常。")
                }
                Section {
                    Picker("图标", selection: $icon) { ForEach(AppIcon.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) } }
                } footer: {
                    Text("自动：跟随主屏幕的图标外观。")
                }
                Section { about.listRowBackground(Color.clear) }
                }
                .listRowBackground(Look.card)
            }
            .scrollContentBackground(.hidden)
            .background(Look.back)
            #if targetEnvironment(simulator)
            .task {
                if UserDefaults.standard.bool(forKey: "pick") { picking = .touch(0) }
                guard UserDefaults.standard.bool(forKey: "end") else { return }
                try? await Task.sleep(for: .seconds(2))
                scroll.scrollTo("about", anchor: .bottom)
            }
            #endif
            }
            .navigationTitle("Pinch Remote")
            .navigationDestination(item: $picking) { KeyPicker(target: $0) }
        }
        .foregroundStyle(Look.ink)
        .tint(Look.accent)
        .onChange(of: icon) { _, new in
            guard new != .current else { return }
            UIApplication.shared.setAlternateIconName(new.file) { _ in
                DispatchQueue.main.async { icon = .current }
            }
        }
    }

    /// The same two keys as on the watch; tap one to change it.
    private var pad: some View {
        VStack(spacing: 10) {
            ForEach(Slot.allCases, id: \.self) { slot in
                Button { picking = .pinch(slot) } label: {
                    VStack(spacing: 2) {
                        Keys.label(model.settings[slot]).font(.system(size: 36, weight: .semibold, design: .rounded))
                        Text(L(slot.rawValue)).font(.subheadline).opacity(0.75)
                    }
                    .frame(maxWidth: .infinity, minHeight: 112)
                    .foregroundStyle(slot == .double ? Palette.paper : Palette.night)
                    .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(slot == .double ? Palette.purple : Palette.lavender))
                    .opacity(model.settings.uses(slot) && model.settings[slot] != 0 ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("%@，%@", L(slot.rawValue), Keys.spoken(model.settings[slot])))
            }
        }
    }

    /// The watch's second page.
    private var touchKeys: some View {
        let keys = model.settings.touchKeys
        return Section {
            ForEach(keys.indices, id: \.self) { i in
                Button { picking = .touch(i) } label: {
                    HStack {
                        Keys.label(keys[i])
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).opacity(0.35)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Keys.spoken(keys[i]))
            }
            .onMove { model.settings.touchKeys.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { model.settings.touchKeys.remove(atOffsets: $0) }
            if keys.count < Settings.maxTouchKeys { Button("添加按键") { picking = .touch(keys.count) } }
        } header: {
            Text("手表第二页")
        } footer: {
            Text(L("只用手指点的按键，最多 %@ 个。按住拖动换位置，向左滑删除。", String(Settings.maxTouchKeys)))
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 0) {
            link("LogoCSA", 42, About.site)
            link("LogoGitHub", 23, About.address)
            Text(L("版本 %@ · %@", About.version, About.licence)).font(.footnote).opacity(0.8).padding(.top, 6)
        }
        .id("about")
    }

    private func link(_ logo: String, _ width: CGFloat, _ address: String) -> some View {
        Link(destination: About.url(address)) {
            HStack(spacing: 12) {
                Image(logo).resizable().scaledToFit().frame(width: width).frame(width: 42, alignment: .leading)
                Text(address).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Look.ink)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        // Each link of the row answers only to its own touch.
        .buttonStyle(.borderless)
        .accessibilityLabel(address)
    }

    private func choices<T: CaseIterable & Hashable & RawRepresentable>(_ title: String, _ value: Binding<T>) -> some View
    where T.RawValue == String, T.AllCases: RandomAccessCollection {
        Picker(L(title), selection: value) { ForEach(T.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) } }
    }

    private func slider(_ title: String, _ step: Binding<Int>, _ standard: Int = 0) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(L(title), value: stepLabel(step.wrappedValue, standard: standard))
            Slider(value: Binding(get: { Double(step.wrappedValue) }, set: { step.wrappedValue = Int($0.rounded()) }), in: -3...3, step: 1)
        }
    }
}

/// All keys at once: there is room for them here.
struct KeyPicker: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    let target: Target
    @State private var group = Keys.Group.keyboard
    /// Held down together with the key.
    @State private var held: UInt16 = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("类型", selection: $group) { ForEach(Keys.Group.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) } }
                    .pickerStyle(.segmented)
                if group != .gamepad {
                    grid("组合键：同时按住", Keys.modifiers.map { ($0.bit, $0.name) }, { held & $0 != 0 }) { hold($0) }
                }
                if group == .keyboard { combos }
                keys("常用", Keys.common(group))
                ForEach(Keys.more(group), id: \.title) { keys($0.title, $0.keys) }
                if case .pinch = target { Button("不使用") { finish(0) }.frame(maxWidth: .infinity) }
            }
            .padding()
        }
        .background(Look.back)
        .navigationTitle(title)
        .onAppear {
            group = Keys.group(model.settings[target]) ?? .keyboard
            held = Keys.held(model.settings[target])
        }
    }

    private var title: String {
        if case .pinch(let s) = target { return L(s.rawValue) }
        return model.settings[target] == 0 ? L("添加按键") : L("换按键")
    }

    private func keys(_ title: String, _ list: [(code: UInt16, name: String)]) -> some View {
        grid(title, list, { $0 == Keys.base(model.settings[target]) }) { finish(Keys.combine(held, $0)) }
    }

    private var combos: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("常用组合").font(.footnote).opacity(0.7)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                ForEach(Keys.combos, id: \.code) { c in
                    let chosen = c.code == model.settings[target]
                    Button { finish(c.code) } label: {
                        VStack(spacing: 1) {
                            Text(L(c.name))
                            Text(Keys.name(c.code)).font(.caption).opacity(0.7)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(chosen ? Palette.paper : Look.ink)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(chosen ? Palette.purple : Look.card))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func grid(_ title: String, _ list: [(code: UInt16, name: String)], _ isChosen: @escaping (UInt16) -> Bool,
                      _ pick: @escaping (UInt16) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L(title)).font(.footnote).opacity(0.7)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 8)], spacing: 8) {
                ForEach(list, id: \.code) { key in
                    let chosen = isChosen(key.code)
                    Button { pick(key.code) } label: {
                        (Keys.base(key.code) == 0 ? Text(key.name) : Keys.label(key.code)).lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(chosen ? Palette.paper : Look.ink)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(chosen ? Palette.purple : Look.card))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Keys.base(key.code) == 0 ? key.name : Keys.spoken(key.code))
                }
            }
        }
    }

    /// A chosen key changes at once.
    private func hold(_ bit: UInt16) {
        held ^= bit
        let now = model.settings[target]
        if now != 0 { model.settings[target] = Keys.combine(held, now) }
    }

    private func finish(_ code: UInt16) {
        model.settings[target] = code
        dismiss()
    }
}
