import SwiftUI

/// The main screen: the pinches on the first page, keys that are only touched on the second.
struct RemoteView: View {
    @EnvironmentObject private var controller: Controller
    @Environment(\.isLuminanceReduced) private var dim
    @Binding var page: Int
    let editing: Bool
    /// Choose a key for this place on the second page.
    let pick: (Int) -> Void
    @State private var crown = 500.0
    @FocusState private var focused: Bool
    @GestureState(resetTransaction: Transaction(animation: .snappy(duration: 0.25))) private var drag: CGFloat = 0

    private static let gap: CGFloat = 8

    var body: some View {
        VStack(spacing: 4) {
            if editing {
                Text("点一下换键，拖动换位置").font(.caption2).foregroundStyle(Palette.shell.opacity(0.8))
                    .lineLimit(1).minimumScaleFactor(0.7)
            } else {
                status
            }
            GeometryReader { g in
                HStack(spacing: Self.gap) {
                    PinchPage().frame(width: g.size.width).accessibilityHidden(page != 0)
                    Group {
                        if editing { EditPage(pick: pick) } else { TouchPage(add: { pick(0) }) }
                    }
                    .frame(width: g.size.width)
                    .accessibilityHidden(page != 1)
                }
                .offset(x: -CGFloat(page) * (g.size.width + Self.gap) + drag)
                .frame(width: g.size.width, alignment: .leading)
                .contentShape(Rectangle())
                .simultaneousGesture(swipe(g.size.width), isEnabled: !editing)
            }
            HStack(spacing: 5) {
                ForEach(0..<2, id: \.self) { i in
                    Circle().fill(i == page ? Palette.paper : Palette.shell.opacity(0.4)).frame(width: 5, height: 5)
                }
            }
            .opacity(editing ? 0 : 1)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 1)
        .ignoresSafeArea(edges: .bottom)
        .opacity(dim ? 0.6 : 1)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .digitalCrownRotation($crown, from: 0, through: 1000, by: 1, sensitivity: .low,
                              isContinuous: true, isHapticFeedbackEnabled: controller.settings.crown != .off && !editing)
        .onChange(of: crown) { old, new in
            var turned = new.rounded() - old.rounded()
            if abs(turned) > 500 { turned -= turned > 0 ? 1000 : -1000 }  // wrapped around
            controller.scroll(Int(turned))
        }
        .onAppear { focused = true }
    }

    private func swipe(_ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($drag) { v, state, _ in
                guard controller.canSwipe else { return }
                let x = v.translation.width, outwards = page == 0 ? x > 0 : x < 0
                state = outwards ? x / 4 : x
            }
            .onEnded { v in
                guard controller.canSwipe else { return }
                let x = v.predictedEndTranslation.width
                guard abs(x) > width / 3, abs(x) > abs(v.predictedEndTranslation.height) else { return }
                withAnimation(.snappy(duration: 0.25)) { page = x < 0 ? 1 : 0 }
            }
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

// MARK: First page: one key per pinch

private struct PinchPage: View {
    @EnvironmentObject private var controller: Controller

    var body: some View {
        VStack(spacing: 6) {
            if shows(.single) { key(.single) }
            if shows(.double) {
                // On its own it is the main key and takes the whole space.
                key(.double).frame(maxHeight: shows(.single) ? 52 : .infinity)
                    .handGestureShortcut(.primaryAction, isEnabled: controller.settings.systemDouble && controller.settings.uses(.double))
            }
            if !shows(.double) && !shows(.single) {
                Text("还没有选按键，请到设置里选").font(.footnote).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func shows(_ slot: Slot) -> Bool { controller.settings.uses(slot) && controller.settings[slot] != 0 }

    private func key(_ slot: Slot) -> some View {
        let big = slot == .single || !shows(.single), code = controller.settings[slot]
        return KeyButton(target: .pinch(slot), radius: big ? 30 : 22) {
            Group {
                if big {
                    VStack(spacing: 0) {
                        name(code).font(.system(size: 40, weight: .semibold, design: .rounded))
                        caption(slot).font(.footnote)
                    }
                } else {
                    HStack {
                        caption(slot).font(.footnote)
                        Spacer(minLength: 4)
                        name(code).font(.system(size: 22, weight: .semibold, design: .rounded))
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .accessibilityLabel(L("%@，%@", L(slot.rawValue), Keys.spoken(code)))
    }

    private func name(_ code: UInt16) -> some View { Keys.label(code).lineLimit(1).minimumScaleFactor(0.5) }
    private func caption(_ slot: Slot) -> some View { Text(L(slot.rawValue)).opacity(0.75).fixedSize() }
}

// MARK: Second page

private func touchRadius(_ r: CGRect) -> CGFloat { min(30, r.height * 0.42) }

private struct TouchName: View {
    let code: UInt16, count: Int

    var body: some View {
        Keys.label(code).font(.system(size: count == 1 ? 40 : count == 2 ? 28 : count <= 4 ? 23 : 18, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 6)
    }
}

private struct AddTile: View {
    let radius: CGFloat
    var text: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: text == nil ? 20 : 30, weight: .semibold)).foregroundStyle(Palette.lavender)
                if let text { Text(text).font(.footnote).foregroundStyle(Palette.shell) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Palette.shell.opacity(0.4), style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加按键")
    }
}

private struct TouchPage: View {
    @EnvironmentObject private var controller: Controller
    let add: () -> Void

    var body: some View {
        let keys = controller.settings.touchKeys
        if keys.isEmpty {
            AddTile(radius: 30, text: L("添加按键"), action: add)
        } else {
            GeometryReader { g in
                let frames = TouchLayout.frames(keys.count, in: g.size, gap: 6)
                ForEach(keys.indices, id: \.self) { i in
                    KeyButton(target: .touch(i), radius: touchRadius(frames[i])) { TouchName(code: keys[i], count: keys.count) }
                        .accessibilityLabel(Keys.spoken(keys[i]))
                        .frame(width: frames[i].width, height: frames[i].height)
                        .position(x: frames[i].midX, y: frames[i].midY)
                }
            }
        }
    }
}

/// Like the iPhone's home screen: take away, add, change, drag. Nothing reaches the PC meanwhile.
private struct EditPage: View {
    @EnvironmentObject private var controller: Controller
    let pick: (Int) -> Void
    /// The keys' old places in their new order, while one is being dragged.
    @State private var order: [Int] = []
    @State private var held: Held?
    @GestureState private var dragging = false

    private struct Held {
        let key: Int, grab: CGSize
        var at: CGPoint
        var centre: CGPoint { CGPoint(x: at.x - grab.width, y: at.y - grab.height) }
    }

    var body: some View {
        let keys = controller.settings.touchKeys
        let order = self.order.count == keys.count ? self.order : Array(keys.indices)
        let count = min(Settings.maxTouchKeys, keys.count + 1)
        GeometryReader { g in
            let frames = TouchLayout.frames(count, in: g.size, gap: 7)
            ForEach(order, id: \.self) { key in
                let r = frames[order.firstIndex(of: key) ?? 0]
                tile(key, code: keys[key], count: count, in: r)
                    .gesture(move(key, frames, order))
                    .position(centre(key, r))
                    .zIndex(held?.key == key ? 1 : 0)
                if held == nil {
                    minus(key).position(x: r.minX + 9, y: r.minY + 9).zIndex(2)
                }
            }
            if count > keys.count, let r = frames.last {
                AddTile(radius: touchRadius(r)) { pick(keys.count) }
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
            }
        }
        .coordinateSpace(.named("edit"))
        .onChange(of: keys) { self.order = []; held = nil }
        // The system can take the finger away without an end.
        .onChange(of: dragging) { _, on in if !on { DispatchQueue.main.async { drop() } } }
        .onDisappear { drop() }
    }

    private func centre(_ key: Int, _ r: CGRect) -> CGPoint {
        if let held, held.key == key { return held.centre }
        return CGPoint(x: r.midX, y: r.midY)
    }

    private func tile(_ key: Int, code: UInt16, count: Int, in r: CGRect) -> some View {
        let up = held?.key == key
        return TouchName(code: code, count: count)
            // Clear of the minus.
            .padding(.horizontal, 10)
            .foregroundStyle(up ? Palette.night : Palette.paper)
            .frame(width: r.width, height: r.height)
            .background(RoundedRectangle(cornerRadius: touchRadius(r), style: .continuous).fill(up ? Palette.lavender : Palette.slate))
            .contentShape(Rectangle())
            .onTapGesture { pick(key) }
            .accessibilityElement()
            .accessibilityLabel(Keys.spoken(code))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { pick(key) }
            .accessibilityAction(named: "删除") { remove(key) }
    }

    /// Larger than it looks.
    private func minus(_ key: Int) -> some View {
        Button { remove(key) } label: {
            Image(systemName: "minus").font(.system(size: 10, weight: .heavy)).foregroundStyle(Palette.night)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Palette.shell))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }

    private func move(_ key: Int, _ frames: [CGRect], _ now: [Int]) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("edit"))
            .updating($dragging) { _, on, _ in on = true }
            .onChanged { v in
                if held == nil {
                    order = now
                    let r = frames[now.firstIndex(of: key) ?? 0]
                    held = Held(key: key, grab: CGSize(width: v.startLocation.x - r.midX, height: v.startLocation.y - r.midY), at: v.location)
                }
                guard held?.key == key else { return }
                held?.at = v.location
                guard let from = order.firstIndex(of: key), let to = frames.prefix(order.count).firstIndex(where: { $0.contains(v.location) }),
                      from != to else { return }
                withAnimation(.snappy(duration: 0.2)) { order.insert(order.remove(at: from), at: to) }
            }
            .onEnded { _ in drop() }
    }

    private func drop() {
        guard held != nil else { return }
        let keys = controller.settings.touchKeys, new = order
        held = nil
        order = []
        if new.count == keys.count { controller.settings.touchKeys = new.map { keys[$0] } }
    }

    private func remove(_ key: Int) { withAnimation(.snappy(duration: 0.2)) { controller.settings[.touch(key)] = 0 } }
}

// MARK: Keys

/// A tap presses the key once, when the finger lifts. A finger that stays holds it down. One that
/// moves sideways turns the page and presses nothing.
private struct KeyButton<Label: View>: View {
    @EnvironmentObject private var controller: Controller
    let target: Target
    let radius: CGFloat
    @ViewBuilder let label: Label

    private enum Phase { case idle, down, held, moved }
    @State private var phase = Phase.idle
    @State private var wait: DispatchWorkItem?
    @GestureState private var touching = false

    var body: some View {
        // The button itself acts for VoiceOver and the system double tap.
        Button { controller.activate(target) } label: { label }
            .buttonStyle(Keycap(target: target, down: controller.lit == target || phase == .down || phase == .held,
                                ready: controller.status == .ready, radius: radius))
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, on, _ in on = true }
                    .onChanged { v in
                        if phase == .idle { begin() }
                        if phase == .down, abs(v.translation.width) > 10 || abs(v.translation.height) > 20 {
                            wait?.cancel()
                            phase = .moved
                        }
                    }
                    .onEnded { _ in end(tap: true) }
            )
            // The system can take the finger away without an end. No key may stay down then.
            .onChange(of: touching) { _, on in if !on { DispatchQueue.main.async { end(tap: false) } } }
            .onDisappear { end(tap: false) }
    }

    private func begin() {
        phase = .down
        controller.finger(true)
        let w = DispatchWorkItem {
            guard phase == .down else { return }
            phase = .held
            controller.press(target)
        }
        wait = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    private func end(tap: Bool) {
        guard phase != .idle else { return }
        let was = phase
        phase = .idle
        wait?.cancel()
        controller.finger(false)
        if was == .held { controller.release() } else if was == .down, tap { controller.fire(target) }
    }
}

/// Flat key: lavender for a pinch, purple for the double one, dark for those only touched. Turns
/// light and sinks when used.
private struct Keycap: ButtonStyle {
    let target: Target
    let down: Bool, ready: Bool
    let radius: CGFloat

    func makeBody(configuration c: Configuration) -> some View {
        let down = self.down && ready
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let face = !ready ? Palette.slate : down ? Palette.paper
            : target == .pinch(.double) ? Palette.purple : target == .pinch(.single) ? Palette.lavender : Palette.slate
        let text = !ready ? Palette.shell.opacity(0.5) : down ? Palette.purple : target == .pinch(.single) ? Palette.night : Palette.paper
        return c.label
            .foregroundStyle(text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(face))
            .contentShape(shape)
            .scaleEffect(down ? 0.96 : 1)
    }
}
