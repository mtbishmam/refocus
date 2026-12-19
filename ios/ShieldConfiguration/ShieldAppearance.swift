import Foundation
import ManagedSettings
import ManagedSettingsUI
import UIKit

final class ShieldAppearance: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        let state = try? ScreenTimeStateStore().load()
        let title: String
        let subtitle: String
        let button: String

        switch state?.cycle?.phase {
        case .operaOnly:
            title = "Continue in Opera"
            subtitle = "Your shared 20 minutes are up. Use your remaining Opera time to finish the session."
            button = "Continue to Opera"
        case .cooldown:
            if let end = state?.cycle?.startsAt, end > .now {
                title = "Cooling down"
                subtitle = "All four apps are blocked until \(end.formatted(date: .omitted, time: .shortened))."
            } else {
                title = "Cooldown complete"
                subtitle = "Open ReFocus to refresh access."
            }
            button = "Open ReFocus"
        case .available, nil:
            title = "ReFocus"
            subtitle = "Open ReFocus to refresh your session."
            button = "Open ReFocus"
        }

        return ShieldConfiguration(
            backgroundBlurStyle: .systemMaterialDark,
            backgroundColor: UIColor(red: 0.08, green: 0.10, blue: 0.15, alpha: 1),
            icon: UIImage(systemName: "hourglass")?.withTintColor(.white, renderingMode: .alwaysOriginal),
            title: .init(text: title, color: .white),
            subtitle: .init(text: subtitle, color: .lightGray),
            primaryButtonLabel: .init(text: button, color: .black),
            primaryButtonBackgroundColor: UIColor(red: 0.75, green: 0.89, blue: 0.98, alpha: 1),
            secondaryButtonLabel: .init(text: "Close app", color: .white)
        )
    }
}
