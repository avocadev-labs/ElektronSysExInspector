import SwiftUI

/// A small coloured tag for a certainty level.
struct CertaintyBadge: View {
    let certainty: Certainty

    var body: some View {
        Text(certainty.label)
            .font(.caption2.weight(.semibold).monospaced())
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch certainty {
        case .confirmed: .green
        case .inferred: .orange
        case .unknown: .secondary
        }
    }
}

/// A titled group of findings: title, value, badge, and the basis in small print.
struct FindingsSection: View {
    let title: String
    let findings: [Finding]

    var body: some View {
        Section {
            ForEach(findings, id: \.self) { finding in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(finding.title).foregroundStyle(.secondary).frame(width: 220, alignment: .leading)
                        Text(finding.value).textSelection(.enabled)
                        Spacer()
                        CertaintyBadge(certainty: finding.certainty)
                    }
                    Text(finding.basis).font(.caption).foregroundStyle(.secondary).padding(.leading, 220)
                }
                .padding(.vertical, 2)
            }
        } header: {
            SectionTitle(title)
        }
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.headline).padding(.top, 8) }
}
