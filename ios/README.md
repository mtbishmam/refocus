# ReFocus for iPhone

ReFocus uses iOS Screen Time to run this cycle:

- **Opera GX, X, and Reddit share 20 minutes.** Switching among them spends the same allowance. The count starts when iOS records use of a selected app.
- **Regular Opera has 15 minutes.** After the shared time runs out, iOS shields the three apps. Tap **Continue to Opera** on the shield to launch Opera via ReFocus. You can also open Opera directly at the start. Opera time already used in the current session counts toward its 15 minutes.
- **All four apps are blocked for one hour** after the Opera allowance runs out. ReFocus schedules a fresh session to start after the cooldown. iOS delivers the release callback when the phone is in use. If a shield is still visible after the deadline, tap **Open ReFocus** to refresh access.

Screen Time counts app usage, so time away from the chosen apps leaves the allowances available. The cooldown uses wall-clock time. If a session stays unfinished for seven days, the next monitoring window starts fresh counters and keeps any existing Opera-only shield. The app uses opaque Screen Time selections and stores its session on the iPhone.

iOS requires a tap on the shield for the handoff. The button opens ReFocus using Apple's shield response and ReFocus asks iOS to open the regular Opera app using Opera's URL scheme. If the installed version rejects the link, open Opera from the Home Screen. [Apple's shield response](https://developer.apple.com/documentation/managedsettings/shieldactionresponse/openparentalcontrolsapp) · [Opera's URL scheme](https://forums.opera.com/topic/31257/opera-touch-url-scheme)

## Install on your iPhone

1. Open `ReFocus.xcodeproj` in Xcode 27.2 or newer. The app requires iOS 26.5 or later.
2. Select your Apple Developer Program team under **Signing & Capabilities** for **ReFocus**, **ActivityMonitor**, **ShieldAppearance**, and **ShieldButtons**. All four use Family Controls and the same App Group, `group.com.mtbishmam.refocus.ios`. Automatic signing needs permission to register these identifiers and enable the capabilities on your team.
3. On iOS 27 or later, put the Mac and iPhone on the same Wi-Fi network. Open Xcode’s **Device Hub**, choose **Add Device → Pair Nearby Device**, and follow the Developer Mode and trust prompts on the iPhone. You can also connect by USB. Once paired, select the iPhone as the run destination for **ReFocus** and run the scheme. [Apple’s Device Hub pairing guide](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub/)
4. On your iPhone, tap **Allow Screen Time Access** and authorize ReFocus. In **Shared allowance** choose the individual apps Opera GX, X, and Reddit. In **Opera allowance** choose regular Opera. Tap **Enable Monitoring**.

For TestFlight or App Store distribution, Apple requires Family Controls distribution approval for the app and each Screen Time extension. [Apple's entitlement requirements](https://developer.apple.com/documentation/familycontrols/requesting-the-family-controls-entitlement)

## Verify on an iPhone

Run one social-first session while ReFocus is in the background. Check that the three apps share the limit, that the shield opens Opera, and that the cooldown covers all four. Try opening a selected app again after an hour without relaunching ReFocus. Then run an Opera-first session and check that the same cooldown starts without using the first group. The handoff, callback timing, and shield behavior need a physical-device test.

The phase and persistence checks can run on a Mac with just the Swift command-line tools:

```sh
swiftc ios/Shared/UsageCycle.swift ios/Tests/UsageCycleChecks.swift -o /tmp/refocus-ios-checks
/tmp/refocus-ios-checks
```
