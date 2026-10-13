import SwiftUI
import WorkStationKit

// Страница LCD — 600×1024; в превью — крупно, но чтобы влезали хотя бы две
private let previewHeight: CGFloat = 440

/** LCD: подключён ли, показывать ли доску и превью страниц — те же картинки, что уходят на дисплей. */
struct LcdScreenView: View {
    @ObservedObject var model: AppModel
    @Environment(\.m3) private var m3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "LCD", subtitle: "Дисплей по USB — по желанию: без него всё видно в этом окне")
            MCard {
                VStack(alignment: .leading, spacing: 12) {
                    CardHeader(title: "Дисплей", systemImage: "display") {
                        HStack(spacing: 6) {
                            StatusDot(color: model.lcd == .connected ? m3.good : m3.outline)
                            Text(lcdText(model.lcd)).font(M3Font.labelMedium).foregroundStyle(Color(m3.onSurfaceVariant))
                        }
                    }
                    Toggle(isOn: Binding(get: { !model.status.isBoardHidden }, set: { model.setBoardShown($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Показывать доску").font(M3Font.bodyLarge)
                            Text("Если выключить — на дисплее его заставка, а доска обновляется в фоне").font(M3Font.bodySmall)
                                .foregroundStyle(Color(m3.onSurfaceVariant))
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(Color(m3.primary))
                }
            }
            if model.lcdPages.isEmpty {
                Text("Страниц пока нет — они появятся, когда доска загрузится").font(M3Font.bodyMedium)
                    .foregroundStyle(Color(m3.onSurfaceVariant))
            } else {
                Text("Страницы (\(model.lcdPages.count)) — дисплей листает их по очереди").font(M3Font.titleSmall)
                    .foregroundStyle(Color(m3.onSurface))
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(Array(model.lcdPages.enumerated()), id: \.offset) { _, page in
                            Image(nsImage: page)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(height: previewHeight)
                                .clipShape(RoundedRectangle(cornerRadius: M3Shape.large))
                                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }
}
