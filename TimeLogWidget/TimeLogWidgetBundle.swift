import WidgetKit
import SwiftUI

@main
struct TimeLogWidgetBundle: WidgetBundle {
    var body: some Widget {
        TimeLogHomeWidget()
        TimeLogLiveActivity()
        TimeLogLockScreenWidget()
        TimeLogWaterfallWidget()
        TimeLogTodoWidget()
        HabitGoalWidget()
        MedalWidget()
    }
}
