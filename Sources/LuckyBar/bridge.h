#ifndef LUCKYBAR_BRIDGE_H
#define LUCKYBAR_BRIDGE_H

// libproc's process APIs are not exposed to plain Swift imports; this header
// is pulled in with swiftc -import-objc-header by build-app.sh and run_tests.sh.
#include <libproc.h>
#include <sys/resource.h>
// Legacy login-item APIs (SMCopyLoginItems) are C-only on the macOS 12 path.
#include <CoreServices/CoreServices.h>
// Exported by IOBluetooth but omitted from its public headers.
int IOBluetoothPreferenceGetControllerPowerState(void);
void IOBluetoothPreferenceSetControllerPowerState(int state);

#endif
