import CoreGraphics

/// One horizontal slice of a minute range inside a single hour row,
/// mirroring the source web app's minutesToSegments().
struct HourSegment {
    let hour: Int
    let leftFrac: CGFloat   // 0...1 within the hour track
    let widthFrac: CGFloat  // 0...1 within the hour track
    let isFirst: Bool
}

func minutesToSegments(startMin: Int, endMin: Int) -> [HourSegment] {
    let s = max(0, min(1440, startMin))
    let e = max(0, min(1440, endMin))
    guard e > s else { return [] }
    var segs: [HourSegment] = []
    var hour = s / 60
    let lastHour = min(23, (e + 59) / 60 - 1)
    while hour <= lastHour {
        let hourStart = hour * 60
        let segS = max(s, hourStart)
        let segE = min(e, hourStart + 60)
        if segE > segS {
            segs.append(HourSegment(
                hour: hour,
                leftFrac: CGFloat(segS - hourStart) / 60,
                widthFrac: CGFloat(segE - segS) / 60,
                isFirst: segs.isEmpty
            ))
        }
        hour += 1
    }
    return segs
}
