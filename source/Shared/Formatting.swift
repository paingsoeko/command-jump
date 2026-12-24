import Foundation

extension Duration {
    var seconds: Double {
        let (s, attoseconds) = components
        return Double(s) + Double(attoseconds) / 1e18
    }
}

enum Formatting {
    /// "1 hour, 30 minutes" style, for pickers and VoiceOver.
    static func minutesTitle(_ minutes: Int) -> String {
        minutes == 0 ? "Never" : Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    /// Short "1h 5m" / "12m" for the menu bar. Rounds up so it never shows 0 while time is left.
    static func shortRemaining(_ seconds: Int) -> String {
        let minutes = Int((Double(seconds) / 60).rounded(.up))
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    /// "1:04:09" style for a frozen (paused) countdown.
    static func clock(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }

    static func duration(_ seconds: Double) -> String {
        Duration.seconds(Int(seconds.rounded())).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}
