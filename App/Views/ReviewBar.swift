import ClipKit
import SwiftUI

/// Shown under the player while a review pass is on: where the pass stands,
/// and the actions the keys perform, as buttons.
struct ReviewBar: View {
    @Environment(AppModel.self) private var model
    var review: ReviewSession

    var body: some View {
        let counts = model.reviewCounts
        HStack(spacing: 10) {
            if review.finished {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Review finished")
                    .font(.callout.weight(.semibold))
                Text("\(counts.kept) kept, \(counts.rejected) rejected, of \(counts.total)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { model.endReview() }
                    .keyboardShortcut(.defaultAction)
            } else {
                let position = (review.queue.firstIndex { $0 == model.selection } ?? 0) + 1
                VStack(alignment: .leading, spacing: 1) {
                    Text("Reviewing \(position) of \(counts.total)")
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Text("\(counts.kept) kept · \(counts.rejected) rejected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .fixedSize()
                .help(review.name)

                if let clip = model.selectedClip {
                    let length = model.duration(of: clip)
                    let limits = LengthLimits.savedForClips
                    let tooLong = limits.longest > 0 && length > limits.longest
                    Text(TimeFormat.length(length))
                        .font(.callout.monospacedDigit().weight(.medium))
                        .foregroundStyle(tooLong ? .orange : .secondary)
                        .fixedSize()
                        .help(tooLong ? "Longer than the \(TimeFormat.length(limits.longest)) clip length set in Settings" : "Length of this clip")
                }

                Spacer(minLength: 0)

                nudge("Start", earlier: "[", later: "]") { model.nudgeStart($0) }
                nudge("End", earlier: "⇧[", later: "⇧]") { model.nudgeEnd($0) }

                Spacer(minLength: 0)

                icon("backward.frame", "Back to the one before (J)") { model.reviewStep(-1) }
                icon("forward.frame", "Skip without deciding (L)") { model.reviewAdvance() }
                Button {
                    model.reviewReject()
                } label: {
                    Label("Reject", systemImage: "xmark")
                }
                .tint(.red)
                .fixedSize()
                .help("Reject this clip and go on (X)")
                Button {
                    model.reviewKeep()
                } label: {
                    Label("Keep", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .help("Keep this clip for export and go on (K or Return)")
                Button {
                    model.endReview()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Stop reviewing (Esc)")
            }
        }
        .controlSize(.small)
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Color.accentColor.opacity(0.10))
    }

    /// A pair of buttons that move one edge of the clip a sentence at a time.
    private func nudge(_ name: String, earlier: String, later: String, move: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 3) {
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                move(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .help("\(name) one sentence earlier (\(earlier))")
            Button {
                move(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .help("\(name) one sentence later (\(later))")
        }
        .fixedSize()
    }

    private func icon(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .fixedSize()
        .help(help)
    }
}
