import AppKit
import SwiftUI
import WorkStationKit

// Значок рисуется в сетке 1024×1024, как шаблон значков macOS: карточка 824 с отступом 100 и скруглением 185
private let iconGrid: CGFloat = 1024
private let cardInset: CGFloat = 100
private let cardRadius: CGFloat = 185
// Остров — чёрная пилюля шириной с размах лапок; вместе с кошечкой он по центру карточки
private let island = CGRect(x: 232, y: 278, width: 560, height: 140)
// Точек сетки на единицу макета кошечки: так она занимает почти всю ширину карточки
private let catScale: CGFloat = 20

/** Значок приложения: кошечка-трудяга держится за остров, карточка — в цвете компании. */
private struct AppIconView: View {
    let scheme: MaterialScheme

    var body: some View {
        Canvas { context, _ in
            let card = CGRect(x: cardInset, y: cardInset, width: iconGrid - 2 * cardInset, height: iconGrid - 2 * cardInset)
            let shape = Path(roundedRect: card, cornerRadius: cardRadius, style: .continuous)
            context.fill(shape, with: .linearGradient(
                Gradient(colors: [Color(scheme.primaryContainer), Color(scheme.primary)]),
                startPoint: CGPoint(x: card.midX, y: card.minY),
                endPoint: CGPoint(x: card.midX, y: card.maxY)
            ))
            context.fill(Path(roundedRect: island, cornerRadius: island.height / 2), with: .color(.black))

            var cat = context
            let paws = CGPoint(x: island.midX, y: island.maxY)
            cat.translateBy(
                x: paws.x - (catAnchorUnit.x - catViewMinX) * catScale,
                y: paws.y - (catAnchorUnit.y - catViewMinY) * catScale
            )
            CatPainter(frame: iconFrame).draw(in: cat, size: CGSize(width: catViewWidth * catScale, height: catViewHeight * catScale))
        }
        .frame(width: iconGrid, height: iconGrid)
    }

    /** Кошечка за работой, неподвижная: прищур, каска и коготки. */
    private var iconFrame: CatFrame {
        catFrame(CatInput(mood: .working, elapsed: 0, time: 0, look: .zero, eyeOpenness: 1, isReduceMotion: true))
    }
}

/** PNG значка стороной [size] точек. SwiftUI рисует только на главном потоке. */
@MainActor
func renderAppIcon(size: Int, seed: Rgb = defaultSeedColor) throws -> Data {
    let renderer = ImageRenderer(content: AppIconView(scheme: MaterialTheme(seed: seed).light))
    renderer.scale = CGFloat(size) / iconGrid
    guard let image = renderer.cgImage else { throw RenderError.contextUnavailable }
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw RenderError.pngEncodingFailed
    }
    return png
}

/**
 * `render-icon <файл.icns>` для scripts/package.sh. Синхронно на главном потоке до dispatchMain: после него задачи
 * главной очереди идут на другом потоке, и SwiftUI навсегда ждёт настоящий главный.
 */
func writeAppIconFile(to path: String) -> Never {
    MainActor.assumeIsolated {
        do {
            try writeAppIcns(to: URL(fileURLWithPath: path)) { try renderAppIcon(size: $0) }
            exit(0)
        } catch {
            log("Ошибка: \(error.localizedDescription)")
            exit(1)
        }
    }
}
