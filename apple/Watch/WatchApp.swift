import SwiftUI

@main
struct WatchApp: App {
    @StateObject private var controller = Controller()

    var body: some Scene {
        WindowGroup { RootView().environmentObject(controller) }
    }
}

enum Route: Hashable {
    case settings, sensitivity, pinch, haptic, gyro, crown, pair
    case slot(Target)
    case keys(Target, Keys.Group)
}

struct RootView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.scenePhase) private var phase
    @State private var path: [Route] = RootView.firstPath
    /// 0 the pinches, 1 the keys that are only touched.
    @State private var page = RootView.demo("second") ? 1 : 0
    @State private var editing = RootView.demo("edit")

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if controller.status == .pairing { WelcomeView() } else {
                    RemoteView(page: $page, editing: editing) { path = [.slot(.touch($0))] }
                }
            }
            .toolbar {
                if !editing {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { if !controller.locked { path = [.settings] } } label: {
                            Image(systemName: "gearshape.fill").foregroundStyle(Palette.shell)
                        }
                        .tint(Palette.slate)
                        .accessibilityLabel("设置")
                    }
                }
                if page == 1, controller.status != .pairing, !controller.settings.touchKeys.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            guard !controller.locked else { return }
                            withAnimation(.snappy(duration: 0.2)) { editing.toggle() }
                        } label: {
                            Image(systemName: editing ? "checkmark" : "pencil").foregroundStyle(editing ? Palette.night : Palette.shell)
                        }
                        .tint(editing ? Palette.lavender : Palette.slate)
                        .accessibilityLabel(editing ? "完成" : "编辑按键")
                    }
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .settings: SettingsView()
                case .sensitivity: SensitivityView()
                case .pinch: PinchView()
                case .haptic: HapticView()
                case .gyro: GyroView()
                case .crown: CrownView()
                case .pair: PairView(done: { path = [] })
                case .slot(let t): SlotView(target: t)
                case .keys(let t, let g): KeysView(target: t, group: g) { path = [] }
                }
            }
        }
        .overlay { if controller.locked { TouchShield() } }
        .onAppear { controller.setPhase(phase); controller.setDim(dim) }
        .onChange(of: dim) { _, v in controller.setDim(v) }
        .onChange(of: phase) { _, v in
            controller.setPhase(v)
            if v == .background { page = 0; editing = false }
        }
        .onChange(of: path.isEmpty && !editing) { _, v in controller.setMainScreen(v) }
        .onChange(of: controller.settings.touchKeys.isEmpty) { _, none in if none { editing = false } }
        .onChange(of: controller.status) { _, s in if s == .pairing { page = 0; editing = false } }
    }

    private static func demo(_ name: String) -> Bool {
        #if targetEnvironment(simulator)
        UserDefaults.standard.bool(forKey: name)
        #else
        false
        #endif
    }

    private static var firstPath: [Route] {
        #if targetEnvironment(simulator)
        switch UserDefaults.standard.string(forKey: "page") {
        case "settings": return [.settings]
        case "slot": return [.settings, .slot(.pinch(.single))]
        case "keyboard": return [.settings, .slot(.pinch(.single)), .keys(.pinch(.single), .keyboard)]
        case "gamepad": return [.settings, .slot(.pinch(.single)), .keys(.pinch(.single), .gamepad)]
        case "pinch": return [.settings, .pinch]
        case "sensitivity": return [.settings, .sensitivity]
        case "gyro": return [.settings, .gyro]
        case "crown": return [.settings, .crown]
        case "haptic": return [.settings, .haptic]
        case "pair": return [.settings, .pair]
        case "add": return [.slot(.touch(0))]
        default: break
        }
        #endif
        return []
    }
}

/// Lies over everything while the screen is dimmed and swallows touches.
private struct TouchShield: View {
    @EnvironmentObject private var controller: Controller
    @GestureState private var touching = false

    var body: some View {
        Color.clear.contentShape(Rectangle()).ignoresSafeArea()
            .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, on, _ in on = true })
            .onChange(of: touching) { controller.knock() }
            .accessibilityHidden(true)
    }
}

/// No pairing yet: it happens by itself as soon as a PC that accepts it is near.
struct WelcomeView: View {
    var body: some View {
        VStack(spacing: 10) {
            ProgressView().tint(Palette.lavender)
            Text("正在找电脑").font(.headline).foregroundStyle(Palette.paper)
            Text("打开电脑上的 Pinch Remote 就会自动连上").font(.footnote).foregroundStyle(Palette.shell.opacity(0.7))
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: Settings

/// A list in the icon's colours.
private struct Page<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        List { content.listItemTint(Palette.slate) }
            .navigationTitle(L(title))
            .tint(Palette.lavender)
    }
}

/// A name and its value, under each other where a language needs the room.
private struct Row: View {
    let title: String, value: Text
    var tint = Palette.lavender

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(L(title)).fixedSize()
                Spacer()
                value.foregroundStyle(tint).lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(L(title))
                value.foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct Choice: View {
    let title: Text, chosen: Bool
    init(_ title: Text, chosen: Bool) { self.title = title; self.chosen = chosen }
    init(_ title: String, chosen: Bool) { self.init(Text(title), chosen: chosen) }

    var body: some View {
        HStack {
            title
            Spacer()
            if chosen { Image(systemName: "checkmark").foregroundStyle(Palette.lavender) }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        let s = controller.settings
        Page(title: "设置") {
            Section("按键映射") {
                ForEach(Slot.allCases, id: \.self) { slot in row(slot.rawValue, Keys.label(s[slot]), .slot(.pinch(slot))) }
            }
            Section {
                NavigationLink("灵敏度", value: Route.sensitivity)
                row("陀螺仪", Text(L(s.gyro.rawValue)), .gyro)
                row("表冠", Text(L(s.crown.rawValue)), .crown)
                row("捏合识别", Text(s.gesture.label), .pinch)
                row("震动", Text(L(s.haptic.rawValue)), .haptic)
            }
            Section {
                Toggle("熄屏防误触", isOn: $controller.settings.touchLock)
            } footer: {
                Text("熄屏时第一下只点亮屏幕，不按键。捏合、表冠和转手腕照常。")
            }
            Section {
                NavigationLink("换一台电脑", value: Route.pair)
            } footer: {
                Text(verbatim: [L("版本 %@", About.version), About.licence, About.site, About.address].joined(separator: "\n")).padding(.top, 8)
            }
        }
    }

    private func row(_ title: String, _ value: Text, _ route: Route) -> some View {
        NavigationLink(value: route) { Row(title: title, value: value) }
    }
}

/// Keyboard, mouse or gamepad.
struct SlotView: View {
    @EnvironmentObject private var controller: Controller
    let target: Target

    var body: some View {
        let code = controller.settings[target]
        Page(title: title) {
            ForEach(Keys.Group.allCases, id: \.self) { group in
                NavigationLink(value: Route.keys(target, group)) {
                    Row(title: group.rawValue, value: Keys.group(code) == group ? Keys.label(code) : Text(verbatim: ""))
                }
            }
            if case .pinch = target {
                Button { controller.settings[target] = 0 } label: { Choice(L("不使用"), chosen: code == 0) }
            }
        }
    }

    private var title: String {
        if case .pinch(let s) = target { return s.rawValue }
        return controller.settings[target] == 0 ? "添加按键" : "换按键"
    }
}

private struct KeyChip: View {
    let label: Text, chosen: Bool
    init(_ label: Text, chosen: Bool) { self.label = label; self.chosen = chosen }

    var body: some View {
        label.font(.footnote).lineLimit(1).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 9).fill(chosen ? Palette.purple : Palette.slate))
            .foregroundStyle(Palette.paper)
    }
}

struct KeysView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.dismiss) private var dismiss
    let target: Target
    let group: Keys.Group
    /// Back to the second page, where the new key shows.
    let done: () -> Void
    @State private var expanded = false
    /// Held down together with the key.
    @State private var held: UInt16 = 0

    var body: some View {
        let chosen = controller.settings[target], current = Keys.group(chosen) == group ? Keys.base(chosen) : 0
        Page(title: group.rawValue) {
            if group != .gamepad {
                Section {
                    HStack(spacing: 4) {
                        ForEach(Keys.modifiers, id: \.bit) { m in
                            Button { hold(m.bit, chosen) } label: { KeyChip(Text(m.name), chosen: held & m.bit != 0) }.buttonStyle(.plain)
                                .accessibilityAddTraits(held & m.bit != 0 ? .isSelected : [])
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } header: {
                    Text("组合键：同时按住")
                }
            }
            ForEach(Keys.common(group), id: \.code) { key in
                Button { choose(key.code) } label: { Choice(Keys.label(key.code), chosen: key.code == current) }
                    .accessibilityLabel(Keys.spoken(key.code))
            }
            if !Keys.more(group).isEmpty {
                Button { expanded.toggle() } label: {
                    HStack {
                        Text(expanded ? "收起" : "展开更多")
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .foregroundStyle(Palette.lavender)
                }
            }
            if expanded {
                if group == .keyboard {
                    Section("常用组合") {
                        ForEach(Keys.combos, id: \.code) { c in
                            Button { finish(c.code) } label: {
                                Row(title: c.name, value: Text(Keys.name(c.code)).font(.footnote),
                                    tint: c.code == chosen ? Palette.lavender : Palette.shell.opacity(0.7))
                            }
                        }
                    }
                }
                ForEach(Keys.more(group), id: \.title) { section in
                    Section(L(section.title)) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 4)], spacing: 4) {
                            ForEach(section.keys, id: \.code) { key in
                                Button { choose(key.code) } label: {
                                    KeyChip(Keys.label(key.code), chosen: key.code == current)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }
            }
        }
        // A key that is already chosen must not be hidden behind "expand".
        .onAppear {
            expanded = current != 0 && !Keys.common(group).contains { $0.code == current }
            held = current != 0 ? Keys.held(chosen) : 0
        }
    }

    /// A key of this group that is already chosen changes at once.
    private func hold(_ bit: UInt16, _ chosen: UInt16) {
        held ^= bit
        if Keys.group(chosen) == group { controller.settings[target] = Keys.combine(held, chosen) }
    }

    private func choose(_ key: UInt16) { finish(Keys.combine(held, key)) }

    private func finish(_ code: UInt16) {
        controller.settings[target] = code
        if case .touch = target { done() } else { dismiss() }
    }
}

struct GyroView: View {
    @EnvironmentObject private var controller: Controller
    @State private var reset = false

    var body: some View {
        Page(title: "陀螺仪") {
            Section {
                ForEach(Gyro.allCases, id: \.self) { g in
                    Button { controller.settings.gyro = g } label: { Choice(L(g.rawValue), chosen: g == controller.settings.gyro) }
                }
            } footer: {
                Text("转动手腕来控制。主界面可以随时点一下暂停，再点一下回到中心。")
            }
            Section {
                Button(reset ? "已重置" : "重置校准") {
                    controller.resetPointing()
                    reset = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { reset = false }
                }
                .disabled(controller.status != .ready || reset)
            } footer: {
                Text(controller.status == .ready ? "恢复默认方向，现在的位置当作中心。" : "连上电脑后才能重置。")
            }
        }
    }
}

struct CrownView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        Page(title: "表冠") {
            Section {
                ForEach(Crown.allCases, id: \.self) { c in
                    Button { controller.settings.crown = c } label: { Choice(L(c.rawValue), chosen: c == controller.settings.crown) }
                }
            } footer: {
                Text("往上转：音量加、放大、向右。")
            }
        }
    }
}

struct HapticView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        Page(title: "震动") {
            Section {
                ForEach(Haptic.allCases, id: \.self) { h in
                    Button {
                        controller.settings.haptic = h
                        if let t = h.type { WKInterfaceDevice.current().play(t) }
                    } label: { Choice(L(h.rawValue), chosen: h == controller.settings.haptic) }
                }
            } footer: {
                Text("点一下就能感觉到。没有震动就是没发出去。")
            }
        }
    }
}

struct PinchView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        Page(title: "捏合识别") {
            Section {
                ForEach([PinchDetector.Gesture.both, .double, .single], id: \.self) { g in
                    Button { controller.settings.gesture = g } label: { Choice(g.label, chosen: g == controller.settings.gesture) }
                }
            }
            if controller.settings.uses(.double) {
                Section {
                    Toggle("用苹果官方双击", isOn: $controller.settings.systemDouble)
                } footer: {
                    Text("更稳，但慢约 1 秒，只在亮屏时有效。")
                }
            }
        }
    }
}

/// Everything that can be made lighter or heavier, in one place.
struct SensitivityView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        Page(title: "灵敏度") {
            Section {
                if controller.settings.uses(.single) { StepSlider(title: Slot.single.rawValue, step: $controller.settings.singleStep, standard: Settings().singleStep) }
                if controller.settings.uses(.double) { StepSlider(title: Slot.double.rawValue, step: $controller.settings.doubleStep, standard: Settings().doubleStep) }
            } footer: {
                Text("越往右越灵敏，也越容易误触。")
            }
            Section {
                StepSlider(title: "陀螺仪", step: $controller.settings.gyroStep)
                StepSlider(title: "表冠", step: $controller.settings.crownStep)
            } footer: {
                Text("越往右，转同样的角度走得越多。")
            }
        }
    }
}

struct StepSlider: View {
    let title: String
    @Binding var step: Int
    var standard = 0

    var body: some View {
        VStack(alignment: .leading) {
            Row(title: title, value: Text(stepLabel(step, standard: standard)))
            Slider(value: Binding(get: { Double(step) }, set: { step = Int($0.rounded()) }), in: -3...3, step: 1)
        }
    }
}

struct PairView: View {
    @EnvironmentObject private var controller: Controller
    @State private var started = false
    let done: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if !started {
                Text("在新电脑上打开 Pinch Remote，点“配对手表”").font(.footnote).multilineTextAlignment(.center)
                Button { started = true; controller.startPairing() } label: { Text("开始找").foregroundStyle(Palette.paper) }
                    .buttonStyle(.borderedProminent).tint(Palette.purple)
            } else if controller.status == .ready {
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(Palette.lavender)
                Button("连上了") { done() }
            } else {
                ProgressView().tint(Palette.lavender)
                Text("正在找电脑…").font(.footnote)
            }
        }
        .navigationTitle("换一台电脑")
        .onDisappear { controller.cancelPairing() }
    }
}
