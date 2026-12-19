import Foundation
import ManagedSettings

final class ShieldButtons: ShieldActionDelegate {
    override func handle(
        action: ShieldAction,
        for application: ApplicationToken,
        completionHandler: @escaping (ShieldActionResponse) -> Void
    ) {
        switch action {
        case .primaryButtonPressed:
            _ = try? ScreenTimeStateStore().update { state in
                if state.cycle?.phase == .operaOnly, state.apps?.social.contains(application) == true {
                    state.openOperaBefore = Date.now.addingTimeInterval(30)
                }
            }
            completionHandler(.openParentalControlsApp)
        default:
            completionHandler(.close)
        }
    }
}
