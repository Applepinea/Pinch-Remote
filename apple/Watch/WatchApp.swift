import SwiftUI

@main
struct WatchApp: App {
    @StateObject private var controller = Controller()

    var body: some Scene {
        WindowGroup { RootView().environmentObject(controller) }
    }
}

let amber = Color(red: 1, green: 0.66, blue: 0.2)

enum Route: Hashable {
    case settings, pinch, mapping, pair
    case slot(Controller.Slot)
    case keys(Controller.Slot, Keys.Group)
}

struct RootView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.scenePhase) private var phase
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            MainView(open: { path = [$0] })
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .settings: SettingsView()
                    case .pinch: PinchView()
                    case .mapping: MappingView()
                    case .pair: PairView(done: { path = [] })
                    case .slot(let s): SlotView(slot: s)
                    case .keys(let s, let g): KeysView(slot: s, group: g)
                    }
                }
        }
        .tint(amber)
        .onAppear { controller.setPhase(phase); controller.setDim(dim) }
        .onChange(of: dim) { _, v in controller.setDim(v) }
        .onChange(of: phase) { _, v in controller.setPhase(v) }
        .onChange(of: path.isEmpty) { _, v in controller.setMainScreen(v) }
    }
}

struct MainView: View {
    @EnvironmentObject private var controller: Controller
    let open: (Route) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button { controller.fire(.double) } label: {
                VStack(spacing: 2) {
                    Text(Keys.name(controller.doubleKey.code)).font(.title2.weight(.semibold)).minimumScaleFactor(0.5).lineLimit(1)
                    Text(note(controller.doubleKey)).font(.caption2).foregroundStyle(.secondary)
                }
                .padding(8)
            }
            .buttonStyle(RoundKey(lit: isLit(.double)))
            .handGestureShortcut(.primaryAction, isEnabled: controller.systemDouble && controller.gesture != .single)

            if controller.singleKey.code != 0 && controller.gesture != .double {
                Button { controller.fire(.single) } label: {
                    Text("单击 \(Keys.name(controller.singleKey.code))").font(.footnote).lineLimit(1)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                }
                .buttonStyle(SmallKey(lit: isLit(.single)))
            }
            if controller.status == .unpaired {
                Button("配对电脑") { open(.pair) }.controlSize(.small)
            } else {
                Text(statusText).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Circle().fill(controller.status == .ready ? amber : Color(white: 0.3)).frame(width: 9, height: 9)
                    .accessibilityLabel(statusText)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { open(.settings) } label: { Image(systemName: "gearshape.fill") }.accessibilityLabel("设置")
            }
        }
    }

    private func isLit(_ slot: Controller.Slot) -> Bool {
        let action = slot == .single ? controller.singleKey : controller.doubleKey
        return controller.lit == slot || controller.held.contains(action.code)
    }

    private func note(_ action: KeyAction) -> String {
        action.toggle ? (controller.held.contains(action.code) ? "按住中" : "切换") : "双击"
    }

    private var statusText: String {
        switch controller.status {
        case .unavailable(let why): why
        case .unpaired: "未配对"
        case .searching: "正在找电脑…"
        case .connecting: "正在连接…"
        case .paused: "电脑已暂停"
        case .ready:
            controller.keepsAwake
                ? (controller.roundTrip.map { String(format: "已连接 · %.0f ms", $0) } ?? "已连接")
                : "已连接 · 变暗后会停"
        case .pairSearching, .pairCode, .pairWaiting: "正在配对…"
        }
    }
}

/// Round key that sinks when touched and glows while its key is active.
struct RoundKey: ButtonStyle {
    let lit: Bool
    func makeBody(configuration c: Configuration) -> some View {
        let down = c.isPressed || lit
        return c.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Circle().fill(LinearGradient(colors: down ? [Color(white: 0.10), Color(white: 0.17)] : [Color(white: 0.27), Color(white: 0.11)],
                                             startPoint: .top, endPoint: .bottom))
                Circle().strokeBorder(lit ? amber : Color(white: 0.4), lineWidth: 2)
            }
            .contentShape(Circle())
            .aspectRatio(1, contentMode: .fit)
            .foregroundStyle(lit ? amber : Color(red: 0.93, green: 0.90, blue: 0.85))
            .shadow(color: lit ? amber.opacity(0.6) : .clear, radius: 8)
            .scaleEffect(down ? 0.96 : 1)
    }
}

struct SmallKey: ButtonStyle {
    let lit: Bool
    func makeBody(configuration c: Configuration) -> some View {
        let down = c.isPressed || lit
        return c.label
            .background(Capsule().fill(Color(white: down ? 0.10 : 0.2)))
            .overlay(Capsule().strokeBorder(lit ? amber : Color(white: 0.35), lineWidth: 1))
            .foregroundStyle(lit ? amber : Color(red: 0.93, green: 0.90, blue: 0.85))
            .scaleEffect(down ? 0.96 : 1)
    }
}

// MARK: Settings

struct SettingsView: View {
    var body: some View {
        List {
            NavigationLink("按键映射", value: Route.mapping)
            NavigationLink("捏合设置", value: Route.pinch)
            NavigationLink("配对电脑", value: Route.pair)
        }
        .navigationTitle("设置")
    }
}

struct MappingView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        List {
            row(.single, "单击", controller.singleKey)
            row(.double, "双击、点屏幕", controller.doubleKey)
        }
        .navigationTitle("按键映射")
    }

    private func row(_ slot: Controller.Slot, _ title: String, _ action: KeyAction) -> some View {
        NavigationLink(value: Route.slot(slot)) {
            VStack(alignment: .leading) {
                Text(title)
                Text(describe(action)).font(.caption2).foregroundStyle(amber)
            }
        }
    }
}

func describe(_ action: KeyAction) -> String {
    guard let group = Keys.group(action.code) else { return "无" }
    return "\(group.rawValue) \(Keys.name(action.code))\(action.toggle ? " · 切换长按" : "")"
}

/// Keyboard, mouse or gamepad.
struct SlotView: View {
    @EnvironmentObject private var controller: Controller
    let slot: Controller.Slot

    var body: some View {
        let action = controller.action(slot)
        List {
            Text(describe(action.wrappedValue)).font(.footnote).foregroundStyle(amber).listRowBackground(Color.clear)
            ForEach(Keys.Group.allCases, id: \.self) { group in
                NavigationLink(group.rawValue, value: Route.keys(slot, group))
            }
            if Keys.canHold(action.wrappedValue.code) {
                Toggle(isOn: Binding(get: { action.wrappedValue.toggle },
                                     set: { action.wrappedValue = KeyAction(action.wrappedValue.code, toggle: $0) })) {
                    VStack(alignment: .leading) {
                        Text("切换长按")
                        Text("一次按住，再一次松开").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if action.wrappedValue.code != 0 {
                Button("不映射") { action.wrappedValue = KeyAction(0) }
            }
        }
        .navigationTitle(slot.rawValue)
    }
}

struct KeysView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.dismiss) private var dismiss
    let slot: Controller.Slot
    let group: Keys.Group
    @State private var expanded = false

    var body: some View {
        let current = controller.action(slot).wrappedValue.code
        List {
            ForEach(Keys.common(group), id: \.code) { key in
                Button { choose(key.code) } label: {
                    HStack {
                        Text(key.name)
                        Spacer()
                        if key.code == current { Image(systemName: "checkmark").foregroundStyle(amber) }
                    }
                }
            }
            if !Keys.more(group).isEmpty {
                Button { expanded.toggle() } label: {
                    HStack {
                        Text(expanded ? "收起" : "展开更多")
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .foregroundStyle(.secondary)
                }
            }
            if expanded {
                ForEach(Keys.more(group), id: \.title) { section in
                    Section(section.title) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 4)], spacing: 4) {
                            ForEach(section.keys, id: \.code) { key in
                                Button { choose(key.code) } label: {
                                    Text(key.name).font(.footnote).lineLimit(1).minimumScaleFactor(0.6)
                                        .frame(maxWidth: .infinity, minHeight: 38)
                                        .background(RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.2)))
                                        .foregroundStyle(key.code == current ? amber : .primary)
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
        .navigationTitle(group.rawValue)
        // A key that is already chosen must not be hidden behind "expand".
        .onAppear { expanded = Keys.group(current) == group && !Keys.common(group).contains { $0.code == current } }
    }

    private func choose(_ code: UInt16) {
        let action = controller.action(slot)
        action.wrappedValue = KeyAction(code, toggle: action.wrappedValue.toggle)
        dismiss()
    }
}

extension Controller {
    func action(_ slot: Slot) -> Binding<KeyAction> {
        Binding(get: { slot == .single ? self.singleKey : self.doubleKey },
                set: { if slot == .single { self.singleKey = $0 } else { self.doubleKey = $0 } })
    }
}

struct PinchView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        List {
            Picker("手势", selection: $controller.gesture) {
                ForEach(PinchDetector.Gesture.allCases, id: \.self) { Text($0.label) }
            }
            if controller.gesture != .double { sensitivity("单击灵敏度", $controller.singleStep) }
            if controller.gesture != .single { sensitivity("双击灵敏度", $controller.doubleStep) }
            Text("往右更灵敏，也更容易误触。").font(.caption2).foregroundStyle(.secondary)
            if controller.gesture != .single {
                Toggle("亮屏用官方双击", isOn: $controller.systemDouble)
                Text("官方双击更稳，但慢约 1 秒。变暗后始终自己识别。").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("捏合设置")
    }

    private func sensitivity(_ title: String, _ step: Binding<Int>) -> some View {
        let range = PinchDetector.Sensitivity.range, n = step.wrappedValue
        return VStack(alignment: .leading) {
            Text("\(title) \(n == 0 ? "默认" : n > 0 ? "+\(n)" : "\(n)")")
            Slider(value: Binding(get: { Double(step.wrappedValue) }, set: { step.wrappedValue = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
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

struct PairView: View {
    @EnvironmentObject private var controller: Controller
    @State private var started = false
    let done: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                switch controller.status {
                case .pairSearching:
                    ProgressView()
                    Text("在电脑的 Pinch Remote 里点“配对手表”").font(.footnote).multilineTextAlignment(.center)
                case .pairCode(let code):
                    Text("\(code.prefix(3)) \(code.suffix(3))").font(.title2.monospacedDigit().weight(.semibold)).foregroundStyle(amber)
                    Text("和电脑上的数字一样吗？").font(.footnote)
                    Button("一样") { controller.confirmPairing() }.buttonStyle(.borderedProminent)
                    Button("不一样") { controller.cancelPairing(); done() }
                case .pairWaiting:
                    ProgressView()
                    Text("请在电脑上点“数字一致”").font(.footnote)
                case .unavailable(let why):
                    Text(why).font(.footnote)
                case .ready where started:
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(amber)
                    Text("配对完成")
                    Button("开始使用") { done() }
                case .connecting where started:
                    ProgressView()
                default:
                    Text("重新配对会替换现在的电脑。").font(.footnote).foregroundStyle(.secondary)
                    Button("开始配对") { begin() }.buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("配对电脑")
        .onAppear { if controller.status == .unpaired { begin() } }
        .onDisappear { controller.cancelPairing() }
    }

    private func begin() { started = true; controller.startPairing() }
}
