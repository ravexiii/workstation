import SwiftUI
import WorkStationKit

// Ушки, которыми остров перетекает в край экрана
private let compactEarRadius: CGFloat = 8
private let expandedEarRadius: CGFloat = 14
private let expandedShadowRadius: CGFloat = 14
private let contentFadeIn = Animation.easeOut(duration: 0.2).delay(0.12)

/**
 * Остров: чёрная форма у верхнего края, маскот и — в тонком виде — счётчики, в раскрытом — сводка. Маскот один
 * на все режимы: при раскрытии он переезжает и растёт, а не появляется заново.
 */
struct IslandView: View {
    @ObservedObject var state: IslandState
    @ObservedObject var model: AppModel
    let actions: IslandActions

    var body: some View {
        let layout = state.layout
        ZStack(alignment: .topLeading) {
            IslandShape(
                bottomRadius: layout.bottomRadius,
                earRadius: state.mode == .expanded ? expandedEarRadius : compactEarRadius
            )
            .fill(Color.black)
            .shadow(color: .black.opacity(state.mode == .expanded ? 0.35 : 0), radius: expandedShadowRadius, y: 4)
            content(layout)
            MascotView(mascot: state.mascot, idleColor: model.theme.dark.primary)
                .frame(width: layout.mascotSide * mascotCanvasScale, height: layout.mascotSide * mascotCanvasScale)
                .position(layout.mascotCenter)
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { actions.expand() }
        .opacity(layout.isVisible ? 1 : 0)
        .offset(x: layout.offsetX)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func content(_ layout: IslandLayout) -> some View {
        switch state.mode {
        case .hidden:
            EmptyView()
        case .compact:
            IslandCounters(claude: model.claude, status: model.status, scheme: model.theme.dark)
                .frame(width: layout.accessoryFrame.width, height: layout.accessoryFrame.height)
                .offset(x: layout.accessoryFrame.minX, y: layout.accessoryFrame.minY)
                .transition(.opacity.animation(contentFadeIn))
        case .expanded:
            IslandSummary(model: model, actions: actions)
                .frame(width: layout.accessoryFrame.width, height: layout.accessoryFrame.height)
                .offset(x: layout.accessoryFrame.minX, y: layout.accessoryFrame.minY)
                .transition(.opacity.animation(contentFadeIn))
        }
    }
}

/**
 * Прямоугольник с прямыми верхними углами (он сливается с краем экрана) и скруглёнными нижними; сверху по бокам —
 * вогнутые ушки, как у выреза MacBook. Ушки рисуются за пределами рамки.
 */
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    var earRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, earRadius) }
        set {
            bottomRadius = newValue.first
            earRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let radius = max(0, min(bottomRadius, rect.height / 2, rect.width / 2))
        let ear = max(0, min(earRadius, rect.height - radius))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - ear, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX + ear, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + ear), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - radius, y: rect.maxY), radius: radius)
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - radius), radius: radius)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + ear))
        path.addQuadCurve(to: CGPoint(x: rect.minX - ear, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
