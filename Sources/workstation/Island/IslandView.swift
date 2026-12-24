import SwiftUI
import WorkStationKit

// Ушки, которыми остров перетекает в край экрана
private let compactEarRadius: CGFloat = 8
private let expandedEarRadius: CGFloat = 14
private let expandedShadowRadius: CGFloat = 14
private let contentFadeIn = Animation.easeOut(duration: 0.2).delay(0.12)
// Ниже этого ушко в одну строку: полоса без выреза — 24 pt, две строки в неё не помещаются
private let twoLineHeight: CGFloat = 28

/**
 * Остров: чёрная форма у верхнего края. В тонком виде слева от выреза — лента с задачами и письмом и кошечка (ждёт —
 * голова внутри, работает — висит под лентой), справа — счётчики; в раскрытом — сводка или оповещение, а кошечка
 * висит под левой частью и спускается вместе с краем.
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
                earRadius: [.expanded, .alert, .approval].contains(state.mode) ? expandedEarRadius : compactEarRadius
            )
            .fill(Color.black)
            .shadow(color: .black.opacity([.expanded, .alert, .approval].contains(state.mode) ? 0.35 : 0), radius: expandedShadowRadius, y: 4)
            content(layout)
            MascotView(mascot: state.mascot, isHeadOnly: layout.isMascotInside)
                .frame(width: catViewWidth * layout.mascotScale, height: catViewHeight * layout.mascotScale)
                .position(catPosition(layout))
                .opacity(layout.isMascotVisible ? 1 : 0)
                // Щелчки по кошечке уходят окну под ней: остров — только чёрная форма
                .allowsHitTesting(false)
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .overlay {
            // Жест на всю карточку нужен только у оповещения и тонкого острова.
            // У сводки и превью свои кнопки, у запросов разрешений — своя защита.
            if state.mode == .alert && state.alert?.kind == .newMail {
                Color.clear
                    .previewPress(onTap: { actions.preview(.mail) }, onHold: { actions.open(.mail) })
                    .accessibilityLabel("Новое письмо")
            } else if state.mode == .compact || state.mode == .alert {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: actions.tap)
            }
        }
        .opacity(layout.isVisible ? 1 : 0)
        .offset(x: layout.offsetX)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    /** Середина холста кошечки так, чтобы её лапки (catAnchorUnit) были на mascotAnchor. */
    private func catPosition(_ layout: IslandLayout) -> CGPoint {
        CGPoint(
            x: layout.mascotAnchor.x + (catViewMinX + catViewWidth / 2 - catAnchorUnit.x) * layout.mascotScale,
            y: layout.mascotAnchor.y + (catViewMinY + catViewHeight / 2 - catAnchorUnit.y) * layout.mascotScale
        )
    }

    @ViewBuilder private func content(_ layout: IslandLayout) -> some View {
        switch state.mode {
        case .hidden:
            EmptyView()
        case .compact:
            IslandEar(model: model, isLive: state.isEarLive, isSingleLine: layout.accessoryFrame.height < twoLineHeight)
                .frame(width: layout.accessoryFrame.width, height: layout.accessoryFrame.height)
                .offset(x: layout.accessoryFrame.minX, y: layout.accessoryFrame.minY)
                .transition(.opacity.animation(contentFadeIn))
            if layout.tickerFrame != .zero {
                IslandTickerView(model: model, isSingleLine: layout.tickerFrame.height < twoLineHeight, isReduceMotion: state.isReduceMotion)
                    .frame(width: layout.tickerFrame.width, height: layout.tickerFrame.height)
                    .offset(x: layout.tickerFrame.minX, y: layout.tickerFrame.minY)
                    .transition(.opacity.animation(contentFadeIn))
            }
        case .alert:
            if let alert = state.alert {
                IslandAlertCard(alert: alert, model: model)
                    .frame(width: layout.accessoryFrame.width, height: layout.accessoryFrame.height)
                    .offset(x: layout.accessoryFrame.minX, y: layout.accessoryFrame.minY)
                    .transition(.opacity.animation(contentFadeIn))
            }
        case .approval:
            if let approval = state.approval {
                IslandApprovalCard(item: approval, queued: state.queuedApprovals) { actions.answer(approval.id, $0) }
                    .id(approval.id)
                    .frame(width: layout.accessoryFrame.width, height: layout.accessoryFrame.height)
                    .offset(x: layout.accessoryFrame.minX, y: layout.accessoryFrame.minY)
                    .transition(.opacity.animation(contentFadeIn))
            }
        case .expanded:
            Group {
                if let preview = state.preview {
                    IslandPreviewCard(destination: preview, model: model, actions: actions)
                } else {
                    IslandSummary(model: model, actions: actions)
                }
            }
            .frame(width: layout.accessoryFrame.width, height: layout.accessoryFrame.height)
            .offset(x: layout.accessoryFrame.minX, y: layout.accessoryFrame.minY)
            .transition(.opacity)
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
