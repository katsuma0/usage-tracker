import Foundation

/// Answers the only question that matters: will you use it all before the reset?
struct Pace: Equatable {
    enum Status: Equatable {
        /// No reset time, so no window is running.
        case idle
        /// Too early in the window to project anything.
        case justStarted
        case maxed
        case onTrack
        /// You'll leave this many percentage points unused.
        case behind(unused: Double)
        /// You'll hit the limit this long before the reset.
        case ahead(early: TimeInterval)
    }

    let status: Status
    /// How far through the window you are, 0 to 1.
    let elapsedFraction: Double
    /// Percent you'd have used by now at a perfectly even burn.
    let expected: Double
    /// Percent you'll have used at reset if you keep the current rate.
    let projected: Double?
    let timeLeft: TimeInterval
    /// Percentage points per hour needed to finish at exactly 100.
    let neededPerHour: Double?

    static func compute(utilization: Double, resetsAt: Date?, window: TimeInterval?, now: Date = Date()) -> Pace {
        guard let resetsAt, let window, window > 0 else {
            let status: Status = utilization >= 100 ? .maxed : .idle
            return Pace(status: status, elapsedFraction: 0, expected: 0, projected: nil, timeLeft: 0, neededPerHour: nil)
        }
        let timeLeft = min(window, max(0, resetsAt.timeIntervalSince(now)))
        let elapsed = window - timeLeft
        let fraction = elapsed / window
        let expected = fraction * 100
        let needed: Double? = timeLeft > 60 ? max(0, 100 - utilization) / (timeLeft / 3_600) : nil

        if utilization >= 100 {
            return Pace(status: .maxed, elapsedFraction: fraction, expected: expected, projected: 100, timeLeft: timeLeft, neededPerHour: nil)
        }
        if fraction < 0.03 {
            return Pace(status: .justStarted, elapsedFraction: fraction, expected: expected, projected: nil, timeLeft: timeLeft, neededPerHour: needed)
        }

        let projected = utilization / fraction
        let status: Status
        if projected < 90 {
            status = .behind(unused: 100 - projected)
        } else if projected > 110 {
            let secondsToLimit = elapsed * (100 / utilization)
            status = .ahead(early: max(0, window - secondsToLimit))
        } else {
            status = .onTrack
        }
        return Pace(status: status, elapsedFraction: fraction, expected: expected, projected: projected, timeLeft: timeLeft, neededPerHour: needed)
    }

    /// One blunt line of advice.
    func advice(window: TimeInterval?) -> String {
        switch status {
        case .idle:
            return "No window running. The clock starts with your next message."
        case .justStarted:
            return "Fresh window. Too early to call the pace."
        case .maxed:
            return "Used up. Nothing wasted here."
        case .onTrack:
            return "On pace. Keep this up and you'll land right at the limit."
        case .behind(let unused):
            var line = "You're leaving about \(Format.percent(unused)) on the table."
            if let rate = rateText(window: window) { line += " Burn \(rate) to use it all." }
            return line
        case .ahead(let early):
            return "Slow down. You'll hit the wall about \(Format.duration(early)) before the reset."
        }
    }

    func rateText(window: TimeInterval?) -> String? {
        guard let neededPerHour, neededPerHour > 0 else { return nil }
        if let window, window > 86_400, timeLeft > 86_400 {
            return "\(Format.percent(neededPerHour * 24)) a day"
        }
        return "\(Format.percent(neededPerHour)) an hour"
    }
}
