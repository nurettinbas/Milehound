import Foundation

/// Morning, afternoon, evening, or night for a trip start. Model facts use `factLabel` (English);
/// titles come from `TripTitleBuilder`.
enum PartOfDay: String, CaseIterable, Sendable {
    case morning
    case afternoon
    case evening
    case night

    init(hour: Int) {
        switch hour {
        case 5..<12: self = .morning
        case 12..<17: self = .afternoon
        case 17..<22: self = .evening
        default: self = .night
        }
    }

    init(date: Date, calendar: Calendar = .current) {
        self.init(hour: calendar.component(.hour, from: date))
    }

    /// Model input only; never shown.
    var factLabel: String { rawValue }
}
