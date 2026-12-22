import SwiftUI

/// Geometry shared by the detail pane's cards and the surfaces nested in them.
enum CardMetrics {
    /// Outer corner radius of a card. With `padding` it makes the nested surfaces' radius exactly
    /// 24 − 16 = 8, so inner corners are concentric with the card's (HIG: concentric corners).
    static let cornerRadius: CGFloat = 24
    static let padding: CGFloat = 16
}

extension View {
    /// The detail pane's content container (Dashboard, Activity, Terminal): a standard quaternary
    /// fill in a continuous rounded rectangle. Content, not a control — so no Liquid Glass, and the
    /// card declares itself the container shape so a `ConcentricRectangle` inside it (the log pane,
    /// a command box) follows its corners.
    ///
    /// No shadow, on purpose. A shadow on the whole card is derived from the alpha of everything
    /// inside it — every glyph and icon — so each content change re-rasterised the card on the CPU
    /// and re-ran a Gaussian blur over it. These cards hold a once-a-second "Running for" timer,
    /// meters resampled every 2 s and a streaming log, which kept the app near 18 % CPU while idle.
    /// A flat, static fill is computed once; content updates never touch it.
    func dmCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous)
        return self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(CardMetrics.padding)
            .background(.fill.quaternary, in: shape)
            .containerShape(shape)
    }
}

extension Shape where Self == ConcentricRectangle {
    /// A surface nested in a `dmCard` (log pane, command box): concentric with the card's corners,
    /// never tighter than 8 pt where it sits away from them.
    static var cardInset: ConcentricRectangle {
        ConcentricRectangle(corners: .concentric(minimum: .fixed(8)), isUniform: true)
    }
}
