import SwiftUI

/// Two or more labelled segments on a solid track, shared by Quick / Manual and List / Calendar.
struct SegmentSwitch<Value: Hashable>: View {
    struct Segment {
        let value: Value
        let title: String
        let symbol: String
    }

    @Binding var selection: Value
    let segments: [Segment]
    var track: Color = ZenithStyle.surface
    @Namespace private var space
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: ZenithStyle.compact) {
            ForEach(segments, id: \.value) { segment in
                let selected = selection == segment.value
                Button {
                    guard !selected else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.snappy(duration: 0.25)) { selection = segment.value }
                } label: {
                    Group {
                        if typeSize.isAccessibilitySize { Text(segment.title) }
                        else { Label(segment.title, systemImage: segment.symbol) }
                    }
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(selected ? ZenithStyle.ink : ZenithStyle.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color.white.opacity(0.14))
                                .matchedGeometryEffect(id: "segment", in: space)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(ZenithStyle.compact)
        .background(track, in: RoundedRectangle(cornerRadius: 16))
    }
}
