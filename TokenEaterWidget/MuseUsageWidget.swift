import WidgetKit
import SwiftUI

/// A new kind beside `CodexUsageWidget`, never a rename of one: a kind string
/// that ships is frozen.
struct MuseUsageWidget: Widget {
    let kind = "MuseUsageWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MuseProvider()) { entry in
            MuseUsageWidgetView(entry: entry)
        }
        .configurationDisplayName(String(localized: "widget.gallery.muse"))
        .description(String(localized: "widget.description.muse"))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
