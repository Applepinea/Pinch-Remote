import SwiftUI

@main
struct WatchApp: App {
    @StateObject private var controller = Controller()

    var body: some Scene {
        WindowGroup { RootView().environmentObject(controller) }
    }
}

let amber = Color(red: 1, green: 0.66, blue: 0.2)
let ink = Color(red: 0.95, green: 0.92, blue: 0.86)

enum Route: Hashable {
    case settings, pinch, haptic, pair
    case slot(Controller.Slot)
    case keys(Controller.Slot, Keys.Group)
}

struct RootView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.scenePhase) private var phase
    @State private var path: [Route] = RootView.firstPath

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if controller.status == .unpaired { WelcomeView { path = [.pair] } } else { RemoteView() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { path = [.settings] } label: {
                        Image(systemName: "gearshape.fill").foregroundStyle(ink)
                    }
                    .tint(Color(white: 0.35))
                    .accessibilityLabel("设置")
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .settings: SettingsView()
                case .pinch: PinchView()
                case .haptic: HapticView()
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
        case "slot": return [.settings, .slot(.double)]
        case "keyboard": return [.settings, .slot(.double), .keys(.double, .keyboard)]
        case "gamepad": return [.settings, .slot(.double), .keys(.double, .gamepad)]
        case "pinch": return [.settings, .pinch]
        case "pair": return [.pair]
        default: break
        }
        #endif
        return []
    }
}

struct WelcomeView: View {
    let pair: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("还没连接电脑").font(.headline).foregroundStyle(ink)
            Text("先在电脑上打开 Pinch Remote").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(action: pair) { Text("配对电脑").foregroundStyle(.black) }
                .buttonStyle(.borderedProminent).tint(amber)
        }
    }
}

// MARK: The remote: two keys, one per pinch

struct RemoteView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Circle().fill(controller.status == .ready ? amber : Color(white: 0.35)).frame(width: 7, height: 7)
                    .shadow(color: controller.status == .ready ? amber : .clear, radius: 3)
                Text(statusText).font(.caption2).foregroundStyle(ink.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
            }
            if shows(.double) {
                key(.double)
                    .handGestureShortcut(.primaryAction, isEnabled: controller.systemDouble && controller.uses(.double))
            }
            if shows(.single) {
                // On its own it is the main key and takes the whole space.
                key(.single).frame(maxHeight: shows(.double) ? 52 : .infinity)
            }
            if !shows(.double) && !shows(.single) {
                Text("还没有选按键，请到设置里选").font(.footnote).frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 6)
        .ignoresSafeArea(edges: .bottom)
        .opacity(dim ? 0.6 : 1)
    }

    private func shows(_ slot: Controller.Slot) -> Bool { controller.uses(slot) && controller.key(slot) != 0 }

    private func key(_ slot: Controller.Slot) -> some View {
        let big = slot == .double || !shows(.double)
        return Button { controller.fire(slot) } label: {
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
        .buttonStyle(Keycap(lit: controller.lit == slot, ready: controller.status == .ready, radius: big ? 30 : 22))
        .accessibilityLabel("\(slot.rawValue)，\(Keys.name(controller.key(slot)))")
    }

    private func name(_ slot: Controller.Slot) -> some View {
        Text(Keys.name(controller.key(slot))).lineLimit(1).minimumScaleFactor(0.5)
    }

    private func caption(_ slot: Controller.Slot) -> some View { Text(slot.rawValue).opacity(0.65).fixedSize() }

    private var statusText: String {
        switch controller.status {
        case .unavailable(let why): why
        case .unpaired: "未配对"
        case .searching: "正在找电脑…"
        case .connecting: "正在连接…"
        case .paused: "电脑已暂停"
        case .ready: "已连接"
        case .pairSearching, .pairCode, .pairWaiting: "正在配对…"
        }
    }
}

/// A matte moulded key in a dark well. It sinks when used and its legend glows.
struct Keycap: ButtonStyle {
    let lit: Bool, ready: Bool
    let radius: CGFloat

    func makeBody(configuration c: Configuration) -> some View {
        let down = c.isPressed || lit
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return c.label
            .foregroundStyle(down && ready ? amber : ink.opacity(ready ? 1 : 0.45))
            .shadow(color: down && ready ? amber.opacity(0.9) : .clear, radius: 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                shape.fill(LinearGradient(colors: down ? [Color(white: 0.09), Color(white: 0.14)] : [Color(white: 0.25), Color(white: 0.13)],
                                          startPoint: .top, endPoint: .bottom))
                // Chamfer: light catches the top edge.
                shape.strokeBorder(LinearGradient(colors: [Color(white: down ? 0.12 : 0.5), Color(white: down ? 0.25 : 0.1)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
            }
            .padding(.bottom, down ? 0 : 3)
            .padding(.top, down ? 3 : 0)
            .background(shape.fill(Color(white: 0.04)))
            .contentShape(shape)
            .animation(.easeOut(duration: 0.08), value: down)
    }
}

// MARK: Settings

struct SettingsView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        List {
            Section("按键映射") {
                ForEach(Controller.Slot.allCases, id: \.self) { slot in
                    row(slot.rawValue, Keys.name(controller.key(slot)), .slot(slot))
                }
            }
            Section {
                row("捏合识别", controller.gesture.label, .pinch)
                row("震动", controller.haptic.rawValue, .haptic)
                NavigationLink("配对电脑", value: Route.pair)
            }
        }
        .navigationTitle("设置")
    }

    private func row(_ title: String, _ value: String, _ route: Route) -> some View {
        NavigationLink(value: route) {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(amber).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

/// Keyboard, mouse or gamepad.
struct SlotView: View {
    @EnvironmentObject private var controller: Controller
    let slot: Controller.Slot

    var body: some View {
        let code = controller.key(slot)
        List {
            ForEach(Keys.Group.allCases, id: \.self) { group in
                NavigationLink(value: Route.keys(slot, group)) {
                    HStack {
                        Text(group.rawValue)
                        Spacer()
                        if Keys.group(code) == group { Text(Keys.name(code)).foregroundStyle(amber) }
                    }
                }
            }
            Button { controller.setKey(slot, 0) } label: { Choice("不使用", chosen: code == 0) }
        }
        .navigationTitle(slot.rawValue)
    }
}

struct Choice: View {
    let title: String, chosen: Bool
    init(_ title: String, chosen: Bool) { self.title = title; self.chosen = chosen }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if chosen { Image(systemName: "checkmark").foregroundStyle(amber) }
        }
    }
}

struct KeysView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.dismiss) private var dismiss
    let slot: Controller.Slot
    let group: Keys.Group
    @State private var expanded = false

    var body: some View {
        let current = controller.key(slot)
        List {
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
                                        .background(RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.2)))
                                        .foregroundStyle(key.code == current ? amber : ink)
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
        controller.setKey(slot, code)
        dismiss()
    }
}

struct HapticView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        List {
            Section {
                ForEach(Haptic.allCases, id: \.self) { h in
                    Button {
                        controller.haptic = h
                        if let t = h.type { WKInterfaceDevice.current().play(t) }
                    } label: { Choice(h.rawValue, chosen: h == controller.haptic) }
                }
            } footer: {
                Text("点一下就能感觉到。没有震动就是没发出去。")
            }
        }
        .navigationTitle("震动")
    }
}

struct PinchView: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        List {
            Section("识别哪种") {
                ForEach([PinchDetector.Gesture.both, .double, .single], id: \.self) { g in
                    Button { controller.gesture = g } label: { Choice(g.label, chosen: g == controller.gesture) }
                }
            }
            Section {
                if controller.uses(.double) { sensitivity(.double, $controller.doubleStep) }
                if controller.uses(.single) { sensitivity(.single, $controller.singleStep) }
            } header: {
                Text("灵敏度")
            } footer: {
                Text("越往右越灵敏，也越容易误触。")
            }
            if controller.uses(.double) {
                Section {
                    Toggle("用苹果官方双击", isOn: $controller.systemDouble).tint(amber)
                } footer: {
                    Text("更稳，但慢约 1 秒，只在亮屏时有效。")
                }
            }
        }
        .navigationTitle("捏合识别")
    }

    private func sensitivity(_ slot: Controller.Slot, _ step: Binding<Int>) -> some View {
        let range = PinchDetector.Sensitivity.range, n = step.wrappedValue
        return VStack(alignment: .leading) {
            HStack {
                Text(slot.rawValue)
                Spacer()
                Text(n == 0 ? "默认" : n > 0 ? "+\(n)" : "\(n)").foregroundStyle(amber)
            }
            Slider(value: Binding(get: { Double(step.wrappedValue) }, set: { step.wrappedValue = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .tint(amber)
        }
    }
}

extension PinchDetector.Gesture {
    var label: String {
        switch self {
        case .double: "捏两下"
        case .single: "捏一下"
        case .both: "两种都用"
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
                    Text("和电脑上的数字一样吗？").font(.footnote)
                    Text("\(code.prefix(3)) \(code.suffix(3))").font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit().foregroundStyle(amber)
                    Button { controller.confirmPairing() } label: { Text("一样").foregroundStyle(.black) }
                        .buttonStyle(.borderedProminent).tint(amber)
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
                    Button { begin() } label: { Text("开始配对").foregroundStyle(.black) }
                        .buttonStyle(.borderedProminent).tint(amber)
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
