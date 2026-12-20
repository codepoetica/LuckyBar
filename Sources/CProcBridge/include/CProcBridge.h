#ifndef CPROC_BRIDGE_H
#define CPROC_BRIDGE_H

// SwiftPM module for the libproc process APIs (see Sources/LuckyBar/bridge.h
// for the swiftc -import-objc-header twin used by local builds).
#include <libproc.h>
#include <sys/resource.h>
// Exported by IOBluetooth but omitted from its public headers.
int IOBluetoothPreferenceGetControllerPowerState(void);
void IOBluetoothPreferenceSetControllerPowerState(int state);

#endif
