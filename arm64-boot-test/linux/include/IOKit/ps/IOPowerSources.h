#pragma once
#include <CoreFoundation/CoreFoundation.h>

#define kIOPMACPowerKey "AC Power"
FRAMEWORK CFTypeRef IOPSCopyPowerSourcesInfo(void);
FRAMEWORK CFStringRef IOPSGetProvidingPowerSourceType(CFTypeRef);
FRAMEWORK CFArrayRef IOPSCopyPowerSourcesList(CFTypeRef);
FRAMEWORK CFDictionaryRef IOPSGetPowerSourceDescription(CFTypeRef, CFTypeRef);
