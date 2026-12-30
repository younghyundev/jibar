import SwiftUI

extension View {
    /// When what "today" means may have changed: at midnight, and in another time zone.
    func onNewDay(_ act: @escaping () -> Void) -> some View {
        let news = NotificationCenter.default.publisher(for: .NSCalendarDayChanged).merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
        return onReceive(news.receive(on: DispatchQueue.main)) { _ in act() }
    }
}
