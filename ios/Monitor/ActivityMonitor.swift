import DeviceActivity

final class ActivityMonitor: DeviceActivityMonitor {
    private let controller = ScreenTimeController()

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        controller.intervalStarted(activity)
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        controller.intervalEnded(activity)
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        controller.limitReached(event, activity: activity)
    }
}
