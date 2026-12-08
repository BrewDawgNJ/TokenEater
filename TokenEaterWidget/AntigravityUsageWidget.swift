import WidgetKit
import SwiftUI

/// A new kind beside `CodexUsageWidget`, never a rename of one: a kind string
/// that ships is frozen.
struct AntigravityUsageWidget: Widget {
    let kind = "AntigravityUsageWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AntigravityProvider()) { entry in
            AntigravityUsageWidgetView(entry: entry)
        }
        .configurationDisplayName(String(localized: "widget.gallery.antigravity"))
        .description(String(localized: "widget.description.antigravity"))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
