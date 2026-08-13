import SwiftUI
import UIKit

/// A deliberately hard-to-trigger page gesture. Content views in TimeLog use
/// taps, drags and scrolling heavily, so only a long swipe starting at the
/// physical screen edge may change a view or tab.
enum EdgeSwipe {
    static func horizontalDirection(
        _ value: DragGesture.Value,
        edgeInset: CGFloat = 24,
        minimumDistance: CGFloat? = nil
    ) -> Int? {
        let width = UIScreen.main.bounds.width
        // A swipe must travel almost the entire usable page (roughly to the
        // category rail on the opposite side), rather than merely crossing a
        // time block. This keeps resize/move drags inside the schedule safe.
        let requiredDistance = minimumDistance ?? width * 0.76
        guard abs(value.translation.width) > abs(value.translation.height),
              abs(value.translation.width) >= requiredDistance
        else { return nil }

        if value.startLocation.x <= edgeInset, value.translation.width > 0 { return 1 }
        if value.startLocation.x >= width - edgeInset, value.translation.width < 0 { return -1 }
        return nil
    }
}
