import SwiftUI

// The 👎 button and the choices under it. The iPhone keyboard and the Mac app
// both use this file, so they always look and work the same.

/// What a 👎 says about a result. The raw values are what the server saves.
enum Feedback: String, CaseIterable {
    case wrong                                   // tapped 👎, no reason picked
    case missed                                  // 👎 on a ✓: there was a mistake
    case alreadyFine = "already_fine"
    case wrongMeaning = "wrong_meaning"
    case stillOff = "still_off"
    case badReason = "bad_reason"

    /// The reasons shown after tapping 👎 on a correction.
    static let reasons: [Feedback] = [.alreadyFine, .wrongMeaning, .stillOff, .badReason]

    var label: String {
        switch self {
        case .wrong, .missed: return ""
        case .alreadyFine: return "It was already fine"
        case .wrongMeaning: return "Wrong meaning"
        case .stillOff: return "Still sounds off"
        case .badReason: return "Bad explanation"
        }
    }
}

/// Small round 👎, the same size as the speaker button next to it.
/// `first` is what the first tap saves: .wrong on a fix, .missed on a ✓.
/// `onRate` hands the new value to the model, which saves it.
struct ThumbsDownButton: View {
    let feedback: Feedback?
    let first: Feedback
    let size: CGFloat
    let onRate: (Feedback?) -> Void

    var body: some View {
        Button { onRate(feedback == nil ? first : nil) } label: {   // tap again = take it back
            Image(systemName: feedback == nil ? "hand.thumbsdown" : "hand.thumbsdown.fill")
                .roundIcon(size: size, color: feedback == nil ? Theme.mutedInk : Theme.almost)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mark as wrong")
        .accessibilityAddTraits(feedback == nil ? [] : .isSelected)
    }
}

/// Appears under the correction after a 👎: four reasons, two per row.
struct FeedbackReasons: View {
    let feedback: Feedback?
    let onRate: (Feedback?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(feedback == .wrong ? "Marked as wrong. What's the problem?" : "Thanks, marked as wrong.")
                .font(.caption)
                .foregroundStyle(Theme.mutedInk)
            LazyVGrid(columns: [GridItem(spacing: 6), GridItem()], spacing: 6) {
                ForEach(Feedback.reasons, id: \.self) { reason in
                    let picked = feedback == reason
                    Button { onRate(picked ? .wrong : reason) } label: {
                        Text(reason.label)
                            .font(.footnote.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(picked ? Theme.almost : Theme.line))
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(picked ? Theme.almost : Theme.ink)
                    .accessibilityAddTraits(picked ? .isSelected : [])
                }
            }
        }
        .padding(.top, 2)
    }
}
