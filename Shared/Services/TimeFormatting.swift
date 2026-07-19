import Foundation

enum TimeFormatting {
    static func fmtDur(_ ms: Double) -> String {
        let sec = max(0, Int(ms / 1000))
        let h = sec / 3600, m = (sec % 3600) / 60, s = sec % 60
        if h > 0 { return "\(h)时\(m)分" }
        if m > 0 { return "\(m)分\(s)秒" }
        return "\(s)秒"
    }

    static func fmtClock(_ ms: Double) -> String {
        let sec = max(0, Int(ms / 1000))
        let h = sec / 3600, m = (sec % 3600) / 60, s = sec % 60
        if h > 0 { return "\(h):\(pad2(m)):\(pad2(s))" }
        return "\(m):\(pad2(s))"
    }

    private static func pad2(_ n: Int) -> String {
        n < 10 ? "0\(n)" : "\(n)"
    }
}
