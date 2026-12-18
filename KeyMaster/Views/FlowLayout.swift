import SwiftUI

struct FlowLayout: Layout {
    let spacing: CGFloat
    let rowSpacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) -> CGSize {
        layout(
            subviews: subviews,
            width: proposal.width ?? .infinity
        )
        .size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Void
    ) {
        let result = layout(subviews: subviews, width: bounds.width)

        for item in result.items {
            subviews[item.index].place(
                at: CGPoint(
                    x: bounds.minX + item.origin.x,
                    y: bounds.minY + item.origin.y
                ),
                proposal: ProposedViewSize(item.size)
            )
        }
    }

    private func layout(subviews: Subviews, width: CGFloat) -> FlowLayoutResult {
        guard !subviews.isEmpty else {
            return FlowLayoutResult(size: .zero, items: [])
        }

        let maxWidth = width.isFinite ? width : CGFloat.greatestFiniteMagnitude
        var items: [FlowLayoutResult.Item] = []
        var origin = CGPoint.zero
        var rowHeight = CGFloat.zero
        var layoutWidth = CGFloat.zero

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)

            if origin.x > 0, origin.x + size.width > maxWidth {
                origin.x = 0
                origin.y += rowHeight + rowSpacing
                rowHeight = 0
            }

            items.append(
                FlowLayoutResult.Item(
                    index: index,
                    origin: origin,
                    size: size
                )
            )

            layoutWidth = max(layoutWidth, origin.x + size.width)
            origin.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return FlowLayoutResult(
            size: CGSize(width: min(layoutWidth, maxWidth), height: origin.y + rowHeight),
            items: items
        )
    }
}

private struct FlowLayoutResult {
    struct Item {
        var index: Int
        var origin: CGPoint
        var size: CGSize
    }

    var size: CGSize
    var items: [Item]
}
