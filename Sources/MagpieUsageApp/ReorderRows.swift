import MagpieUsageCore
import SwiftUI

/// Local row movement, not a transferable drag session. The hit regions stay in
/// list coordinates even as the scroll view moves or the dragged row lifts.
struct ReorderRows<Item: Identifiable, Row: View>: View where Item.ID == String {
    let items: [Item]
    var spacing: CGFloat = 0
    let move: (String, String) -> Void
    let kind: (Item) -> ProviderKind
    let name: (Item) -> String
    @ViewBuilder let row: (Item, Grip) -> Row
    @Namespace private var list
    @State private var frames: [String: CGRect] = [:]
    @State private var drag: Drag?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Drag {
        let id: String
        let y: CGFloat
    }

    private func target(_ drag: Drag) -> Int? {
        guard let from = items.firstIndex(where: { $0.id == drag.id }) else { return nil }
        var to = from
        for (index, item) in items.enumerated() {
            guard let frame = frames[item.id] else { continue }
            if index < from && drag.y < frame.midY { return index }
            if index > from && drag.y > frame.midY { to = index }
        }
        return to
    }

    var body: some View {
        let space = list
        let destination = drag.flatMap(target)
        let source = items.firstIndex { $0.id == drag?.id }
        VStack(spacing: spacing) {
            ForEach(items) { item in
                let lifted = drag?.id == item.id
                let grip = Grip(kind: kind(item), name: name(item), track: { delta, finished in
                    guard let frame = frames[item.id] else { return }
                    let current = Drag(id: item.id, y: frame.midY + delta)
                    if !finished {
                        drag = current
                    } else {
                        drag = nil
                        if let index = target(current), items[index].id != item.id {
                            withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) { move(item.id, items[index].id) }
                        }
                    }
                }) { delta in
                    guard let i = items.firstIndex(where: { $0.id == item.id }), items.indices.contains(i + delta) else { return }
                    move(item.id, items[i + delta].id)
                }
                row(item, grip)
                    .background(lifted ? MagpieTheme.accent.opacity(0.08) : .clear)
                    .overlay {
                        if let destination, let source, source != destination, items[destination].id == item.id {
                            Capsule().fill(MagpieTheme.accent).frame(height: 2).padding(.horizontal, 6)
                                .frame(maxHeight: .infinity, alignment: destination > source ? .bottom : .top)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .leading) {
                        if lifted, let drag, let frame = frames[item.id] {
                            ProviderBrandIconView(kind: kind(item), size: 17).padding(6)
                                .background(MagpieTheme.settingsCard, in: RoundedRectangle(cornerRadius: 7))
                                .shadow(color: .black.opacity(0.16), radius: 4, y: 1)
                                .offset(x: 4, y: drag.y - frame.midY).allowsHitTesting(false)
                        }
                    }
                    .zIndex(lifted ? 1 : 0)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frames[item.id] = $0 }
                    .onDisappear {
                        frames[item.id] = nil
                        if drag?.id == item.id { drag = nil }
                    }
            }
        }.coordinateSpace(name: list)
    }
}

struct Grip: View {
    let kind: ProviderKind
    let name: String
    let track: (CGFloat, Bool) -> Void
    let shift: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            VStack(spacing: 2) {
                ForEach(0..<3) { _ in
                    HStack(spacing: 2) { Circle(); Circle() }.frame(width: 8, height: 3)
                }
            }.foregroundStyle(MagpieTheme.faint)
            ProviderBrandIconView(kind: kind, size: 17)
        }.frame(width: 40, height: 28).contentShape(Rectangle())
            .overlay(GripTrackingView(track: track))
            .focusable()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard press.modifiers.contains(.option) else { return .ignored }
                shift(press.key == .upArrow ? -1 : 1)
                return .handled
            }
            .contextMenu {
                Button("Move up") { shift(-1) }.buttonStyle(.plain)
                Button("Move down") { shift(1) }.buttonStyle(.plain)
            }
            .accessibilityLabel("Arrange \(name)")
            .accessibilityAdjustableAction { shift($0 == .increment ? -1 : 1) }
            .help("Drag to reorder · Option + arrow keys to move")
    }
}

/// AppKit keeps dispatching the drag to the original grip outside its bounds.
/// In particular, neither the hosting scroll view nor the title bar owns it.
private struct GripTrackingView: NSViewRepresentable {
    let track: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.track = track }

    final class Handle: NSView {
        var track: ((CGFloat, Bool) -> Void)?
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            NSCursor.closedHand.set()
        }

        override func mouseDragged(with event: NSEvent) {
            autoscroll(with: event)
            track?(convert(event.locationInWindow, from: nil).y - bounds.midY, false)
        }

        override func mouseUp(with event: NSEvent) {
            track?(convert(event.locationInWindow, from: nil).y - bounds.midY, true)
            window?.invalidateCursorRects(for: self)
        }
    }
}
