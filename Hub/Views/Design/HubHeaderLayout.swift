import SwiftUI

/// A header line: the leading view and a detail on one line when both fit whole (first baselines
/// aligned, detail at the trailing edge); otherwise the leading view wraps and the detail moves
/// under it. An optional accessory (a chevron) stays at the end of the first line either way.
///
/// ViewThatFits gave the same result, but it swaps in a second copy of every text when it
/// changes branch, and the accessibility audit then reported "Dynamic Type font sizes are
/// partially unsupported" for each card title and status (gallery run, 16 Nov). A Layout keeps
/// one copy of each child. Children: leading, detail, then the accessory when `hasAccessory`;
/// pass a zero-size view for a missing detail.
struct HubHeaderLayout: Layout {
    var hasAccessory = false
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = arrange(width: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, plan.frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width proposed: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        guard let leading = subviews.first else { return (.zero, []) }
        let detail = subviews.count > 1 ? subviews[1] : nil
        let accessory = hasAccessory && subviews.count > 2 ? subviews[2] : nil

        let leadingIdeal = leading.sizeThatFits(.unspecified)
        let detailIdeal = detail?.sizeThatFits(.unspecified) ?? .zero
        let accessoryIdeal = accessory?.sizeThatFits(.unspecified) ?? .zero
        let detailRoom = detailIdeal.width > 0 ? detailIdeal.width + spacing : 0
        let accessoryRoom = accessoryIdeal.width > 0 ? accessoryIdeal.width + spacing : 0
        let oneLine = leadingIdeal.width + detailRoom + accessoryRoom
        let width = proposed.map { $0.isFinite ? $0 : oneLine } ?? oneLine

        func baseline(_ subview: LayoutSubview?, _ size: CGSize) -> CGFloat {
            guard let subview, size != .zero else { return 0 }
            return subview.dimensions(in: ProposedViewSize(size))[VerticalAlignment.firstTextBaseline]
        }

        var frames: [CGRect] = []
        if oneLine <= width {
            let top = max(baseline(leading, leadingIdeal), baseline(detail, detailIdeal), baseline(accessory, accessoryIdeal))
            let leadingFrame = CGRect(origin: CGPoint(x: 0, y: top - baseline(leading, leadingIdeal)), size: leadingIdeal)
            let accessoryFrame = CGRect(origin: CGPoint(x: width - accessoryIdeal.width, y: top - baseline(accessory, accessoryIdeal)),
                                        size: accessoryIdeal)
            let detailFrame = CGRect(origin: CGPoint(x: width - accessoryRoom - detailIdeal.width, y: top - baseline(detail, detailIdeal)),
                                     size: detailIdeal)
            frames = [leadingFrame, detailFrame, accessoryFrame]
        } else {
            let leadingSize = leading.sizeThatFits(ProposedViewSize(width: max(width - accessoryRoom, 0), height: nil))
            let top = max(baseline(leading, leadingSize), baseline(accessory, accessoryIdeal))
            let leadingFrame = CGRect(origin: CGPoint(x: 0, y: top - baseline(leading, leadingSize)), size: leadingSize)
            let accessoryFrame = CGRect(origin: CGPoint(x: width - accessoryIdeal.width, y: top - baseline(accessory, accessoryIdeal)),
                                        size: accessoryIdeal)
            let firstLine = max(leadingFrame.maxY, accessoryFrame.maxY)
            let detailSize = detail?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
            let detailFrame = CGRect(origin: CGPoint(x: 0, y: detailSize.height > 0 ? firstLine + lineSpacing : firstLine), size: detailSize)
            frames = [leadingFrame, detailFrame, accessoryFrame]
        }
        let height = frames.prefix(subviews.count).map(\.maxY).max() ?? 0
        return (CGSize(width: width, height: height), Array(frames.prefix(subviews.count)))
    }
}
