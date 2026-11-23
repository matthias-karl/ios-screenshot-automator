import SwiftUI

/// The iPhone Duo standing half open on the table (`-SCREEN tabletop`): today's plant on the upper half,
/// the watering list on the half that lies on the table. `ArrangementView` splits exactly at the fold.
struct TabletopView: View {
    var body: some View {
        if #available(iOS 27.1, *) {
            ArrangementView {
                TodayPanel()
            } secondary: {
                WateringList()
            }
            .arrangementViewStyle(.split)
        } else {
            VStack(spacing: 0) {
                TodayPanel()
                WateringList()
            }
        }
    }
}

private struct TodayPanel: View {
    private let item = Mock.items[0]

    var body: some View {
        VStack(spacing: 14) {
            Text("tabletop.today").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            Image(systemName: item.symbol)
                .font(.system(size: 96))
                .foregroundStyle(.green)
                .frame(width: 180, height: 180)
                .background(.green.opacity(0.15), in: Circle())
            Text(item.name).font(.largeTitle.bold())
            Text(item.note).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

private struct WateringList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("tabletop.list").font(.headline)
            ForEach(Array(Mock.items.prefix(4).enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 14) {
                    Image(systemName: index < 2 ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(index < 2 ? .green : .secondary)
                    Label(item.name, systemImage: item.symbol)
                    Spacer()
                }
                .padding(14)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.background)
    }
}
