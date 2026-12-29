import Foundation

/// The parts of a month or year recap that aren't drawing.
enum RecapMath {
    /// Columns that make the cells as large as possible.
    static func columns(_ count: Int, width: Double, height: Double) -> Int {
        guard count > 1 else { return 1 }
        func cell(_ c: Int) -> Double { min(width / Double(c), height / Double((count + c - 1) / c)) }
        return (1...count).max { cell($0) < cell($1) } ?? 1
    }

    /// Seconds each run gets in a month's film. Unhurried with few runs, and never a flicker with many.
    static func step(_ count: Int) -> Double {
        let n = Double(max(1, count))
        return min(1.3, max(13 / n, min(0.5, 17 / n)))
    }

    struct Entry { var month: Int; var meters, seconds: Double }

    /// The two lines at the end. A comparison is shown only for a finished period, and only when it's good news.
    static func facts(_ runs: [Entry], wholeYear: Bool, finished: Bool, before: (name: String, meters: Double)?, metric: Bool, monthName: (Int) -> String) -> (String, String) {
        let unit = metric ? 1000 : 1609.344, short = metric ? "km" : "mi", long = metric ? "km" : "miles"
        let longest = String(format: "%.2f", (runs.map(\.meters).max() ?? 0) / unit)
        let first = runs.count == 1 ? "1 run, \(longest) \(short)" : "\(runs.count) runs, longest \(longest) \(short)"
        let total = runs.reduce(0) { $0 + $1.meters }
        if finished, let before, before.meters > 0 {
            let more = Int(((total - before.meters) / unit).rounded())
            if more >= 1 { return (first, "\(more) \(more == 1 && !metric ? "mile" : long) more than \(before.name)") }
        }
        let months = Dictionary(grouping: runs, by: \.month).mapValues { $0.reduce(0) { $0 + $1.meters } }
        if wholeYear, months.count > 1, let best = months.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) {
            return (first, "Most in \(monthName(best.key)), \(Int((best.value / unit).rounded())) \(long)")
        }
        let minutes = Int((runs.reduce(0) { $0 + $1.seconds } / 60).rounded())
        return (first, minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min of running" : "\(minutes) min of running")
    }
}
