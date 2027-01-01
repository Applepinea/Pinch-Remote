import SwiftUI

@main
struct WatchApp: App {
    @StateObject private var controller = Controller()

    var body: some Scene {
        WindowGroup { RootView().environmentObject(controller) }
    }
}

enum Route: Hashable {
    case settings, pinch, haptic, gyro, crown, pair
    case slot(Slot)
    case keys(Slot, Keys.Group)
}

struct RootView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.scenePhase) private var phase
    @State private var path: [Route] = RootView.firstPath

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if controller.status == .pairing { WelcomeView() } else { RemoteView() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { path = [.settings] } label: {
                        Image(systemName: "gearshape.fill").foregroundStyle(Palette.shell)
                    }
                    .tint(Palette.slate)
                    .accessibilityLabel("设置")
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .settings: SettingsView()
                case .pinch: PinchView()
                case .haptic: HapticView()
                case .gyro: GyroView()
                case .crown: CrownView()
                case .pair: PairView(done: { path = [] })
                case .slot(let s): SlotView(slot: s)
                case .keys(let s, let g): KeysView(slot: s, group: g)
                }
            }
        }
        .onAppear { controller.setPhase(phase); controller.setDim(dim) }
        .onChange(of: dim) { _, v in controller.setDim(v) }
        .onChange(of: phase) { _, v in controller.setPhase(v) }
        .onChange(of: path.isEmpty) { _, v in controller.setMainScreen(v) }
    }

    private static var firstPath: [Route] {
        #if targetEnvironment(simulator)
        switch UserDefaults.standard.string(forKey: "page") {
        case "settings": return [.settings]
        case "slot": return [.settings, .slot(.single)]
        case "keyboard": return [.settings, .slot(.single), .keys(.single, .keyboard)]
        case "gamepad": return [.settings, .slot(.single), .keys(.single, .gamepad)]
        case "pinch": return [.settings, .pinch]
        case "gyro": return [.settings, .gyro]
        case "crown": return [.settings, .crown]
        case "haptic": return [.settings, .haptic]
        case "pair": return [.settings, .pair]
        default: break
        }
        #endif
        return []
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

// MARK: The remote: two keys, one per pinch

struct RemoteView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.isLuminanceReduced) private var dim
    @State private var crown = 500.0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            status
            if shows(.single) { key(.single) }
            if shows(.double) {
                // On its own it is the main key and takes the whole space.
                key(.double).frame(maxHeight: shows(.single) ? 52 : .infinity)
                    .handGestureShortcut(.primaryAction, isEnabled: controller.settings.systemDouble && controller.settings.uses(.double))
            }
            if !shows(.double) && !shows(.single) {
                Text("还没有选按键，请到设置里选").font(.footnote).frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 6)
        .ignoresSafeArea(edges: .bottom)
        .opacity(dim ? 0.6 : 1)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .digitalCrownRotation($crown, from: 0, through: 1000, by: 1, sensitivity: .low,
                              isContinuous: true, isHapticFeedbackEnabled: controller.settings.crown != .off)
        .onChange(of: crown) { old, new in
            var turned = new.rounded() - old.rounded()
            if abs(turned) > 500 { turned -= turned > 0 ? 1000 : -1000 }  // wrapped around
            controller.scroll(Int(turned))
        }
        .onAppear { focused = true }
    }

    private var status: some View {
        HStack(spacing: 5) {
            Circle().fill(controller.status == .ready ? Palette.lavender : Palette.slate).frame(width: 7, height: 7)
            Text(statusText).font(.caption2).foregroundStyle(Palette.shell.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.7)
            if controller.settings.gyro != .off {
                // Tap to rest the pointer; tapping again also re-centres.
                Button { controller.gyroPaused.toggle() } label: {
                    Label(controller.gyroPaused ? L("已停") : L(controller.settings.gyro.rawValue), systemImage: "gyroscope")
                        .font(.caption2).lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .foregroundStyle(controller.gyroPaused ? Palette.shell : Palette.night)
                        .background(Capsule().fill(controller.gyroPaused ? Palette.slate : Palette.lavender))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func shows(_ slot: Slot) -> Bool { controller.settings.uses(slot) && controller.settings[slot] != 0 }

    private func key(_ slot: Slot) -> some View {
        let big = slot == .single || !shows(.single)
        return Button { controller.activate(slot) } label: {
            Group {
                if big {
                    VStack(spacing: 0) {
                        name(slot).font(.system(size: 40, weight: .semibold, design: .rounded))
                        caption(slot).font(.footnote)
                    }
                } else {
                    HStack {
                        caption(slot).font(.footnote)
                        Spacer(minLength: 4)
                        name(slot).font(.system(size: 22, weight: .semibold, design: .rounded))
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .buttonStyle(Keycap(slot: slot, lit: controller.lit == slot, ready: controller.status == .ready, radius: big ? 30 : 22) {
            if $0 { controller.press(slot) } else { controller.release() }
        })
        .accessibilityLabel(L("%@，%@", L(slot.rawValue), Keys.name(controller.settings[slot])))
    }

    private func name(_ slot: Slot) -> some View {
        Text(Keys.name(controller.settings[slot])).lineLimit(1).minimumScaleFactor(0.5)
    }

    private func caption(_ slot: Slot) -> some View { Text(L(slot.rawValue)).opacity(0.75).fixedSize() }

    private var statusText: String {
        switch controller.status {
        case .unavailable(let why): why
        case .pairing, .searching: L("正在找电脑…")
        case .connecting: L("正在连接…")
        case .paused: L("电脑已暂停")
        case .ready: L("已连接")
        }
    }
}

/// Flat key: purple for the main one, lavender for the other. Turns light and sinks when used.
struct Keycap: ButtonStyle {
    let slot: Slot
    let lit: Bool, ready: Bool
    let radius: CGFloat
    let touched: (Bool) -> Void

    func makeBody(configuration c: Configuration) -> some View {
        let down = (c.isPressed || lit) && ready
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let face = !ready ? Palette.slate : down ? Palette.paper : slot == .double ? Palette.purple : Palette.lavender
        let text = !ready ? Palette.shell.opacity(0.5) : down ? Palette.purple : slot == .double ? Palette.paper : Palette.night
        return c.label
            .foregroundStyle(text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(face))
            .contentShape(shape)
            .scaleEffect(down ? 0.96 : 1)
            .onChange(of: c.isPressed) { _, now in touched(now) }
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
    let title: String, value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(L(title)).fixedSize()
                Spacer()
                Text(value).foregroundStyle(Palette.lavender).lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(L(title))
                Text(value).foregroundStyle(Palette.lavender).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct Choice: View {
    let title: String, chosen: Bool
    init(_ title: String, chosen: Bool) { self.title = title; self.chosen = chosen }

    var body: some View {
        HStack {
            Text(title)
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
                ForEach(Slot.allCases, id: \.self) { slot in row(slot.rawValue, Keys.name(s[slot]), .slot(slot)) }
            }
            Section {
                row("陀螺仪", L(s.gyro.rawValue), .gyro)
                row("表冠", L(s.crown.rawValue), .crown)
                row("捏合识别", s.gesture.label, .pinch)
                row("震动", L(s.haptic.rawValue), .haptic)
                NavigationLink("换一台电脑", value: Route.pair)
            } footer: {
                Text(verbatim: [L("版本 %@", About.version), About.licence, About.site, About.address].joined(separator: "\n")).padding(.top, 8)
            }
        }
    }

    private func row(_ title: String, _ value: String, _ route: Route) -> some View {
        NavigationLink(value: route) { Row(title: title, value: value) }
    }
}

/// Keyboard, mouse or gamepad.
struct SlotView: View {
    @EnvironmentObject private var controller: Controller
    let slot: Slot

    var body: some View {
        let code = controller.settings[slot]
        Page(title: slot.rawValue) {
            ForEach(Keys.Group.allCases, id: \.self) { group in
                NavigationLink(value: Route.keys(slot, group)) {
                    Row(title: group.rawValue, value: Keys.group(code) == group ? Keys.name(code) : "")
                }
            }
            Button { controller.settings[slot] = 0 } label: { Choice(L("不使用"), chosen: code == 0) }
        }
    }
}

struct KeysView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.dismiss) private var dismiss
    let slot: Slot
    let group: Keys.Group
    @State private var expanded = false

    var body: some View {
        let current = controller.settings[slot]
        Page(title: group.rawValue) {
            ForEach(Keys.common(group), id: \.code) { key in
                Button { choose(key.code) } label: { Choice(key.name, chosen: key.code == current) }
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
                ForEach(Keys.more(group), id: \.title) { section in
                    Section(L(section.title)) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 4)], spacing: 4) {
                            ForEach(section.keys, id: \.code) { key in
                                Button { choose(key.code) } label: {
                                    Text(key.name).font(.footnote).lineLimit(1).minimumScaleFactor(0.6)
                                        .frame(maxWidth: .infinity, minHeight: 38)
                                        .background(RoundedRectangle(cornerRadius: 9).fill(key.code == current ? Palette.purple : Palette.slate))
                                        .foregroundStyle(Palette.paper)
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
        .onAppear { expanded = Keys.group(current) == group && !Keys.common(group).contains { $0.code == current } }
    }

    private func choose(_ code: UInt16) {
        controller.settings[slot] = code
        dismiss()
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
            if controller.settings.gyro != .off {
                StepSlider(title: "速度", step: $controller.settings.gyroStep)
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
            Section {
                if controller.settings.uses(.single) { StepSlider(title: Slot.single.rawValue, step: $controller.settings.singleStep, standard: Settings().singleStep) }
                if controller.settings.uses(.double) { StepSlider(title: Slot.double.rawValue, step: $controller.settings.doubleStep, standard: Settings().doubleStep) }
            } header: {
                Text("灵敏度")
            } footer: {
                Text("越往右越灵敏，也越容易误触。")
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

struct StepSlider: View {
    let title: String
    @Binding var step: Int
    var standard = 0

    var body: some View {
        VStack(alignment: .leading) {
            Row(title: title, value: stepLabel(step, standard: standard))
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
