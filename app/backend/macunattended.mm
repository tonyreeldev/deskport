#include "macunattended.h"
#import <ServiceManagement/ServiceManagement.h>
#import <AppKit/AppKit.h>
// SMAppService daemons need macOS 13. Older systems keep login startup (a user
// LaunchAgent) but have no unattended recovery service.
bool deskPortUnattendedSupported() {
    if (@available(macOS 13.0, *)) return true;
    return false;
}
API_AVAILABLE(macos(13.0)) static SMAppService* recoveryService() {
    return [SMAppService daemonServiceWithPlistName:@"io.github.keithxc.DeskPort.Recovery.plist"];
}
int deskPortUnattendedServiceStatus() {
    if (@available(macOS 13.0, *)) {
        @autoreleasepool { return static_cast<int>(recoveryService().status); }
    }
    return 0;
}
bool deskPortSetUnattendedService(bool enabled, QString& error) {
    if (@available(macOS 13.0, *)) {
    @autoreleasepool {
        SMAppService* service = recoveryService();
        if ((enabled && service.status == SMAppServiceStatusEnabled) ||
            (!enabled && service.status == SMAppServiceStatusNotRegistered)) return true;
        NSError* nativeError = nil;
        const BOOL result = enabled ? [service registerAndReturnError:&nativeError]
                                    : [service unregisterAndReturnError:&nativeError];
        // A pending approval is an actionable state, never an "enabled" success.
        if (enabled && service.status == SMAppServiceStatusRequiresApproval) return true;
        if (!result) error = QString::fromUtf8(nativeError.localizedDescription.UTF8String);
        return result;
    }
    }
    if (enabled) error = QStringLiteral("Unattended operation requires macOS 13 or later.");
    return !enabled;
}
void deskPortOpenBackgroundItems() {
    if (@available(macOS 13.0, *)) {
        [SMAppService openSystemSettingsLoginItems];
    } else {
        // System Preferences keeps login items under Users & Groups before macOS 13.
        [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:@"/System/Library/PreferencePanes/Accounts.prefPane"]];
    }
}
