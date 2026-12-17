import SwiftUI

// Board icons are drawn with SwiftUI shapes so they match the Pages-style theme.
// Icons stay vector-drawn at every size so toolbar glyphs remain crisp on iPad.

// MARK: - Split screen icon

struct SplitScreenIconShape: View {

    var lineWidth: CGFloat = 1.8

    var body: some View {
        GeometryReader { geometry in
            let size = min(
                geometry.size.width,
                geometry.size.height
            )

            let width = size * 0.92
            let height = size * 0.78

            let originX = (geometry.size.width - width) / 2
            let originY = (geometry.size.height - height) / 2

            let rect = CGRect(
                x: originX,
                y: originY,
                width: width,
                height: height
            )

            let corner = size * 0.12

            ZStack {
                RoundedRectangle(
                    cornerRadius: corner,
                    style: .continuous
                )
                .stroke(
                    style: StrokeStyle(
                        lineWidth: lineWidth,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
                .frame(width: width, height: height)
                .position(x: rect.midX, y: rect.midY)

                Rectangle()
                    .frame(width: width, height: lineWidth)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Pages list icon

struct PagesListIconShape: View {

    var lineWidth: CGFloat = 1.8

    var body: some View {
        GeometryReader { geometry in
            let size = min(
                geometry.size.width,
                geometry.size.height
            )

            let box = size * 0.38
            let gap = size * 0.12
            let totalWidth = box * 2 + gap

            let originX = (geometry.size.width - totalWidth) / 2
            let originY = (geometry.size.height - totalWidth) / 2

            let corner = box * 0.22

            ZStack(alignment: .topLeading) {
                ForEach(0..<4, id: \.self) { index in
                    let row = index / 2
                    let column = index % 2

                    RoundedRectangle(
                        cornerRadius: corner,
                        style: .continuous
                    )
                    .stroke(
                        style: StrokeStyle(
                            lineWidth: lineWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: box, height: box)
                    .offset(
                        x: originX + CGFloat(column) * (box + gap),
                        y: originY + CGFloat(row) * (box + gap)
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }
}
