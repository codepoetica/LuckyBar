// Keeps the C target non-empty: a header-only C target breaks universal
// SwiftPM builds (llbuild looks for a module object file that never exists).
#include "include/CProcBridge.h"

const char *CProcBridgeVersion = "1.0";
