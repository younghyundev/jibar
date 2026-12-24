import AppKit
import ServiceManagement

/// Starting with the Mac. macOS keeps the setting, and the user can change it there too.
@MainActor
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    /// Returns what went wrong, or nil.
    static func set(_ isOn: Bool) -> String? {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch { return isOn && status == .requiresApproval ? nil : error.localizedDescription }
    }

    /// macOS started the app, not the user. Only to be asked while the launch is being handled.
    static var isLaunching: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
