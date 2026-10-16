import AppKit
import SwiftUI
import WorkStationKit

// Голова кошечки в каске, как в тонком острове. Окно в единицах макета: от уса до уса, от поднятых ушек до подбородка
private let iconUnits = CGRect(x: 1, y: -1.6, width: 24, height: 20)
// Точек на единицу макета: значок высотой 18 точек, как символы соседей по строке меню
private let pointsPerUnit: CGFloat = 0.9
// Внешний монитор и Retina: macOS сама берёт подходящий
private let iconScales: [CGFloat] = [1, 2]

/**
 * Значок в строке меню — цветная кошечка: обычно за работой, как на значке приложения; когда нужно войти —
 * удивлённая, с оранжевыми штрихами над каской, как при запросе разрешения на острове.
 */
@MainActor
func menuBarIcon(needsAttention: Bool) -> NSImage {
    let size = NSSize(width: iconUnits.width * pointsPerUnit, height: iconUnits.height * pointsPerUnit)
    let renderer = ImageRenderer(content: MenuBarCatView(frame: needsAttention ? .alarmed : appIconCatFrame)
        .frame(width: size.width, height: size.height))
    let image = NSImage(size: size)
    for scale in iconScales {
        renderer.scale = scale
        guard let cgImage = renderer.cgImage else { continue }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = size
        image.addRepresentation(rep)
    }
    return image
}

private struct MenuBarCatView: View {
    let frame: CatFrame

    var body: some View {
        Canvas { context, _ in
            var cat = context
            cat.translateBy(x: (catViewMinX - iconUnits.minX) * pointsPerUnit, y: (catViewMinY - iconUnits.minY) * pointsPerUnit)
            CatPainter(frame: frame, isHeadOnly: true)
                .draw(in: cat, size: CGSize(width: catViewWidth * pointsPerUnit, height: catViewHeight * pointsPerUnit))
        }
    }
}
