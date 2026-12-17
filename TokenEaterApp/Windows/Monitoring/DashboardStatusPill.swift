import SwiftUI

struct DashboardStatusPill: View {
    let icon: String
    var label: String = ""
    let value: String
    let tint: Color
    /// The pill opens a page: a small arrow after the value says so.
    var isLink: Bool = false

    var body: some View {
        HStack(spacing: DS.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
            if !label.isEmpty {
                // One line, always: a label broken mid-word ("ORGANI" over
                // "ZATION") is what a narrow column used to get.
                Text(label.uppercased())
                    .font(DS.Typography.micro)
                    .tracking(1.2)
                    .foregroundStyle(DS.Palette.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text(value)
                .font(DS.Typography.label)
                .fontWeight(.semibold)
                .foregroundStyle(DS.Palette.textPrimary)
                .lineLimit(1)
            if isLink {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(tint)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.input, style: .continuous)
                .fill(DS.Palette.glassFill)
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.input, style: .continuous)
                        .stroke(tint.opacity(0.25), lineWidth: 0.8)
                )
        )
    }
}

/// One pill of a footer row.
struct DashboardPill: Identifiable {
    let id: String
    let icon: String
    var label: String = ""
    let value: String
    let tint: Color
    /// What the pill is, said on hover: its label goes when room runs
    /// short, and its value can be cut.
    var help: String = ""
    /// Where a click on the pill goes, for a pill that stands for something
    /// the user acts on elsewhere (Codex's banked resets are used on its
    /// usage page).
    var url: URL? = nil
}

/// A footer's pills: on one line while they fit whole, else one under the
/// other, and only then without their labels, the value cut last.
struct DashboardPillRow: View {
    let pills: [DashboardPill]
    @Environment(\.dashboardColumnHeaded) private var columnHeaded

    /// Under a column header the plan already sits at the header's end, so
    /// the tier pill (id "tier") stays out.
    private var shown: [DashboardPill] {
        Self.shown(pills, headed: columnHeaded)
    }

    /// The pills a footer draws. Shared with the page, which leaves a
    /// footer with none out of the cards it lets the user arrange.
    static func shown(_ pills: [DashboardPill], headed: Bool) -> [DashboardPill] {
        headed ? pills.filter { $0.id != "tier" } : pills
    }

    var body: some View {
        let pills = shown
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Spacing.xs) {
                ForEach(pills) { pill($0, labelled: true).fixedSize() }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                ForEach(pills) { pill($0, labelled: true).fixedSize() }
            }
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                ForEach(pills) { pill($0, labelled: false) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func pill(_ pill: DashboardPill, labelled: Bool) -> some View {
        let face = DashboardStatusPill(
            icon: pill.icon, label: labelled ? pill.label : "", value: pill.value, tint: pill.tint,
            isLink: pill.url != nil
        )
        let help = pill.help.isEmpty ? pill.value : pill.help
        if let url = pill.url {
            Link(destination: url) { face }
                .buttonStyle(.plain)
                .help(help)
        } else {
            face.help(help)
        }
    }
}
