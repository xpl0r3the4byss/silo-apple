import Foundation

/// The words for a set of discs. Not in the shared translation catalog yet.
enum DiscSetLabel {
    static let choose = "Choose Disc" // i18n-ignore: not in the shared catalog yet

    static func badge(_ count: Int?) -> String? {
        guard let count, count > 1 else { return nil }
        return "\(count) Discs" // i18n-ignore: not in the shared catalog yet
    }

    static func title(_ disc: CatalogDisc) -> String {
        let name = "Disc \(disc.number)" // i18n-ignore: not in the shared catalog yet
        guard let label = disc.label, !label.isEmpty else { return name }
        return "\(name): \(label)"
    }

    static func detail(_ disc: CatalogDisc) -> String {
        var parts: [String] = []
        if let seconds = disc.durationSeconds, seconds >= 60 {
            parts.append(LocaleFormat.duration(minutes: Int((Double(seconds) / 60).rounded()), showZeroMinutes: false))
        }
        if let extras = disc.extraCount, extras > 0 {
            parts.append(extras == 1 ? "1 special feature" : "\(extras) special features") // i18n-ignore: not in the shared catalog yet
        }
        return parts.joined(separator: " · ")
    }
}
