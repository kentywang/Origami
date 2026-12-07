// SPDX-License-Identifier: GPL-3.0-or-later
//
// Types used by the private MultitouchSupport framework.
//
// Only the data layout lives here. The functions themselves are looked up at
// run time with dlsym (see MultitouchSource.swift), so the app still launches
// if a future macOS renames or removes one of them. The prototypes are kept
// below as documentation, inside a comment so nothing links against them.
//
// Layout cross-checked against three maintained projects:
// OpenMultitouchSupport, MiddleClick and Subsurface.

#ifndef ORIGAMI_MULTITOUCH_H
#define ORIGAMI_MULTITOUCH_H

#include <stdint.h>

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

// Values of MTTouch.state:
//   0 not tracking, 1 start in range, 2 hover in range, 3 make touch,
//   4 touching, 5 break touch, 6 linger in range, 7 out of range.

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;   // stable for the life of one touch on one device
    int32_t state;        // see the list above
    int32_t fingerID;
    int32_t handID;
    MTVector normalized;  // 0…1, origin bottom-left
    float total;          // total capacitance, roughly the contact size
    float pressure;
    float angle;
    float majorAxis;
    float minorAxis;
    MTVector absolute;    // millimetres
    int32_t field14;
    int32_t field15;
    float density;
} MTTouch;                // 96 bytes on x86_64 and arm64

_Static_assert(sizeof(MTTouch) == 96, "MTTouch layout changed");

typedef void *MTDeviceRef;

typedef void (*MTFrameCallbackFunction)(MTDeviceRef device,
                                        MTTouch *touches,
                                        int32_t numTouches,
                                        double timestamp,
                                        int32_t frame);

/*
 CFMutableArrayRef MTDeviceCreateList(void);                 // Create rule
 OSStatus          MTDeviceStart(MTDeviceRef, int32_t mode); // mode 0
 OSStatus          MTDeviceStop(MTDeviceRef);
 bool              MTDeviceIsRunning(MTDeviceRef);
 OSStatus          MTDeviceGetSensorSurfaceDimensions(MTDeviceRef, int32_t *width, int32_t *height); // 1/100 mm
 void              MTRegisterContactFrameCallback(MTDeviceRef, MTFrameCallbackFunction);
 void              MTUnregisterContactFrameCallback(MTDeviceRef, MTFrameCallbackFunction);
*/

#endif
