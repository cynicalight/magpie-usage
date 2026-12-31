import UsageInMenuCore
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
    // Geometry is input to pointer events, not observable row content.
    private final class Frames { var rects: [String: CGRect] = [:] }
    @State private var frames = Frames()
    @State private var sourceID: String?
    @State private var destinationID: String?
    @State private var pointer = DragPointer()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Drag {
        let id: String
        let y: CGFloat
    }

    private func target(_ drag: Drag) -> Int? {
        guard let from = items.firstIndex(where: { $0.id == drag.id }) else { return nil }
        var to = from
        for (index, item) in items.enumerated() {
            guard let frame = frames.rects[item.id] else { continue }
            if index < from && drag.y < frame.midY { return index }
            if index > from && drag.y > frame.midY { to = index }
        }
        return to
    }

    var body: some View {
        let space = list
        let destination = items.firstIndex { $0.id == destinationID }
        let source = items.firstIndex { $0.id == sourceID }
        VStack(spacing: spacing) {
            ForEach(items) { item in
                let lifted = sourceID == item.id
                let grip = Grip(kind: kind(item), name: name(item), track: { delta, finished in
                    guard let frame = frames.rects[item.id] else { return }
                    let current = Drag(id: item.id, y: frame.midY + delta)
                    if !finished {
                        pointer.delta = delta
                        let destination = target(current).map { items[$0].id }
                        if destinationID != destination { destinationID = destination }
                        if sourceID != item.id { sourceID = item.id }
                    } else {
                        sourceID = nil
                        destinationID = nil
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
                        if lifted { DragBadge(kind: kind(item), pointer: pointer) }
                    }
                    .zIndex(lifted ? 1 : 0)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frames.rects[item.id] = $0 }
                    .onDisappear {
                        frames.rects[item.id] = nil
                        if sourceID == item.id { sourceID = nil; destinationID = nil }
                    }
            }
        }.coordinateSpace(name: list)
    }
}

// Only the badge tracks every mouse move; rows change at insertion boundaries.
@Observable private final class DragPointer { var delta: CGFloat = 0 }

private struct DragBadge: View {
    let kind: ProviderKind
    let pointer: DragPointer

    var body: some View {
        ProviderBrandIconView(kind: kind, size: 17).padding(6)
            .background(MagpieTheme.settingsCard, in: RoundedRectangle(cornerRadius: 7))
            .shadow(color: .black.opacity(0.16), radius: 4, y: 1)
            .offset(x: 4, y: pointer.delta).allowsHitTesting(false)
    }
}

struct Grip: View {
    let kind: ProviderKind
    let name: String
    let track: (CGFloat, Bool) -> Void
    let shift: (Int) -> Void
    var compact = false
    var brand: NSImage?
    @State private var hovered = false

    func providerHandle(brand: NSImage?) -> Self {
        var grip = self
        grip.compact = true
        grip.brand = brand
        return grip
    }

    var body: some View {
        HStack(spacing: compact ? 0 : 6) {
            VStack(spacing: 2) {
                ForEach(0..<3) { _ in
                    HStack(spacing: 2) { Circle(); Circle() }.frame(width: 8, height: 3)
                }
            }.foregroundStyle(MagpieTheme.faint)
                .opacity(compact && !hovered ? 0 : 1)
                .frame(width: compact ? 0 : 8)
                .offset(x: compact ? -6 : 0)
            ProviderBrandIconView(kind: kind, size: compact ? 22 : 17, brand: brand)
        }.frame(width: compact ? 22 : 40, height: 28).contentShape(Rectangle())
            .overlay(GripTrackingView(track: track))
            .onHover { if compact { hovered = $0 } }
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
