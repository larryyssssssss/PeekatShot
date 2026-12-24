import AppKit
import SwiftUI
import SnapPinCore

struct PinTextRegion: Sendable {
    let text: String
    let line: Int
    let separator: String
    let normalizedRect: CGRect
}

struct PinTextBreakdown {
    let text: String
    let ranges: [Range<String.Index>]

    init(_ text: String, byCharacter: Bool) {
        self.text = text
        var ranges: [Range<String.Index>] = []
        if byCharacter {
            for index in text.indices where !text[index].isWhitespace {
                ranges.append(index..<text.index(after: index))
            }
        } else {
            text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) {
                _, range, _, _ in ranges.append(range)
            }
            // Word enumeration skips punctuation and symbols, which can also be selected.
            var end = text.startIndex
            var complete: [Range<String.Index>] = []
            for word in ranges + [text.endIndex..<text.endIndex] {
                for index in text[end..<word.lowerBound].indices where !text[index].isWhitespace {
                    complete.append(index..<text.index(after: index))
                }
                if !word.isEmpty { complete.append(word) }
                end = word.upperBound
            }
            ranges = complete
        }
        self.ranges = ranges
    }

    func selection(_ indices: Set<Int>) -> String {
        var result = ""
        var previous: Int?
        for index in indices.sorted() {
            let range = ranges[index]
            if let previous {
                let gap = text[ranges[previous].upperBound..<range.lowerBound]
                if index == previous + 1 {
                    result += gap
                } else if gap.contains(where: \.isNewline) {
                    result += "\n"
                } else if gap.contains(where: \.isWhitespace) {
                    result += " "
                }
            }
            result += text[range]
            previous = index
        }
        return result
    }
}

struct PinTextBreakdownView: View {
    let words: PinTextBreakdown
    let characters: PinTextBreakdown
    let onClose: () -> Void
    let onCopy: (String) -> Void
    let onTranslate: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var byCharacter = false
    @State private var selected: Set<Int> = []
    @State private var appeared = false

    private var breakdown: PinTextBreakdown { byCharacter ? characters : words }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("Split Text", zh: "拆词")).font(.headline)
                Spacer()
                Button(action: onClose) {
                    Label(L10n.t("Close", zh: "关闭"), systemImage: "xmark")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("pin-split-close")
            }

            Picker(L10n.t("Split by", zh: "拆分粒度"), selection: $byCharacter) {
                Text(L10n.t("Words", zh: "按词")).tag(false)
                Text(L10n.t("Characters", zh: "按字")).tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 150)
            .onChange(of: byCharacter) { selected.removeAll() }

            ScrollView {
                PinTextFlow {
                    ForEach(breakdown.ranges.indices, id: \.self) { index in
                        let isSelected = selected.contains(index)
                        Button {
                            if isSelected { selected.remove(index) } else { selected.insert(index) }
                        } label: {
                            Text(breakdown.text[breakdown.ranges[index]])
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .background(isSelected ? Color.accentColor : Color.primary.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
            .frame(height: 142)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 6)

            let output = breakdown.selection(selected)
            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.t("Selected Text", zh: "所选文字"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(output.isEmpty ? L10n.t("Click the words you want to keep", zh: "点选要保留的字词") : output)
                    .foregroundStyle(output.isEmpty ? Color.secondary : Color.primary)
                    .lineLimit(2, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            HStack {
                Button(L10n.t("Select All", zh: "全选")) { selected = Set(breakdown.ranges.indices) }
                Spacer()
                Button(L10n.t("Translate", zh: "翻译")) { onTranslate(output) }
                    .disabled(output.isEmpty)
                Button(L10n.t("Copy", zh: "复制")) { onCopy(output) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(output.isEmpty)
            }
        }
        .padding(14)
        .frame(width: 360)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { appeared = true }
        }
    }
}

private struct PinTextFlow: Layout {
    private let gap: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        positions(width: proposal.replacingUnspecifiedDimensions().width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = positions(width: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, layout.frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func positions(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var frames: [CGRect] = []
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + gap
                rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + gap
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: width, height: y + rowHeight), frames)
    }
}
