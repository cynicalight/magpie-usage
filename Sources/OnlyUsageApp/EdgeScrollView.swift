import SwiftUI

/// Only fade an edge when there is more content beyond it.
struct EdgeScrollView<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var edges: Edge.Set = []

    var body: some View {
        GeometryReader { viewport in
            let height = viewport.size.height
            ScrollView(.vertical, showsIndicators: false) {
                content.onGeometryChange(for: Edge.Set.self) { geometry in
                    let frame = geometry.frame(in: .scrollView)
                    var overflow: Edge.Set = []
                    if frame.minY < -0.5 { overflow.insert(.top) }
                    if frame.maxY > height + 0.5 { overflow.insert(.bottom) }
                    return overflow
                } action: { edges = $0 }
            }
            .overlay(alignment: .top) { if edges.contains(.top) { blur(edge: .top) } }
            .overlay(alignment: .bottom) { if edges.contains(.bottom) { blur(edge: .bottom) } }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [edges.contains(.top) ? .clear : .black, .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                    Color.black
                    LinearGradient(colors: [.black, edges.contains(.bottom) ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: edges)
        }
    }

    private func blur(edge: Edge.Set) -> some View {
        ZStack {
            ForEach([24, 16, 8], id: \.self) { height in
                Rectangle().fill(.ultraThinMaterial)
                    .frame(height: CGFloat(height))
                    .mask(LinearGradient(colors: [.black, .clear], startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top))
                    .frame(height: 24, alignment: edge == .top ? .top : .bottom)
            }
        }
        .transition(.opacity)
        .allowsHitTesting(false)
    }
}
