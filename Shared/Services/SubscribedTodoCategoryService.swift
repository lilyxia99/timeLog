import Foundation

/// Applies a local category to one subscription occurrence or its whole
/// recurring series. Categories never write back to the source calendar.
enum SubscribedTodoCategoryService {
    static func assign(
        _ category: Category?,
        to selected: SubscribedTodo,
        all todos: [SubscribedTodo]
    ) {
        guard !selected.recurrenceID.isEmpty else {
            selected.category = category
            return
        }
        for todo in todos where todo.subscriptionID == selected.subscriptionID
            && todo.recurrenceID == selected.recurrenceID {
            todo.category = category
        }
    }
}
