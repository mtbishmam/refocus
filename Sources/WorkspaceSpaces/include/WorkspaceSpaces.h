#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>
#include <stdbool.h>

CFArrayRef RFWorkspaceCopyDisplays(void) CF_RETURNS_RETAINED;
CFArrayRef RFWorkspaceCopyWindowSpaces(uint32_t window) CF_RETURNS_RETAINED;
uint32_t RFWorkspaceWindowID(CFTypeRef accessibilityWindow);
bool RFWorkspaceCanMove(void);
bool RFWorkspaceRequestMove(uint32_t window, uint64_t space);
