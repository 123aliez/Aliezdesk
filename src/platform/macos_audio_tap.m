#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include <stdbool.h>

#if __has_include(<CoreAudio/AudioHardwareTapping.h>) && __has_include(<CoreAudio/CATapDescription.h>)
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#define ALIEZ_HAS_PROCESS_TAP 1
#endif

// A process tap with CATapMutedWhenTapped captures the system mix and keeps it off
// the speakers while it is read, so the remote side hears it and the Mac stays quiet.
// The tap and the private aggregate device die with this process if it crashes.

static AudioObjectID gTapID = kAudioObjectUnknown;
static AudioObjectID gAggregateID = kAudioObjectUnknown;

void AliezStopSystemAudioTap(void) {
    if (gAggregateID != kAudioObjectUnknown) {
        AudioHardwareDestroyAggregateDevice(gAggregateID);
        gAggregateID = kAudioObjectUnknown;
    }
#ifdef ALIEZ_HAS_PROCESS_TAP
    if (gTapID != kAudioObjectUnknown) {
        if (@available(macOS 14.2, *)) {
            AudioHardwareDestroyProcessTap(gTapID);
        }
    }
#endif
    gTapID = kAudioObjectUnknown;
}

#ifdef ALIEZ_HAS_PROCESS_TAP
static NSString *DefaultOutputDeviceUID(void) {
    AudioObjectPropertyAddress addr = {kAudioHardwarePropertyDefaultOutputDevice,
                                       kAudioObjectPropertyScopeGlobal,
                                       kAudioObjectPropertyElementMain};
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &size, &device) != noErr ||
        device == kAudioObjectUnknown) {
        return nil;
    }
    addr.mSelector = kAudioDevicePropertyDeviceUID;
    CFStringRef uid = NULL;
    size = sizeof(uid);
    if (AudioObjectGetPropertyData(device, &addr, 0, NULL, &size, &uid) != noErr || uid == NULL) {
        return nil;
    }
    return (__bridge_transfer NSString *)uid;
}
#endif

bool AliezStartSystemAudioTap(const char *name) {
    AliezStopSystemAudioTap();
#ifdef ALIEZ_HAS_PROCESS_TAP
    if (@available(macOS 14.2, *)) {
        @autoreleasepool {
            NSString *outputUID = DefaultOutputDeviceUID();
            if (outputUID == nil) {
                NSLog(@"AliezDesk: no default output device for the system audio tap");
                return false;
            }
            CATapDescription *desc = [[CATapDescription alloc] initStereoGlobalTapButExcludeProcesses:@[]];
            desc.muteBehavior = CATapMutedWhenTapped;
            AudioObjectID tapID = kAudioObjectUnknown;
            OSStatus err = AudioHardwareCreateProcessTap(desc, &tapID);
            if (err != noErr) {
                NSLog(@"AliezDesk: AudioHardwareCreateProcessTap failed: %d", (int)err);
                return false;
            }
            gTapID = tapID;
            NSDictionary *aggregate = @{
                @kAudioAggregateDeviceNameKey : [NSString stringWithUTF8String:name],
                @kAudioAggregateDeviceUIDKey : [[NSUUID UUID] UUIDString],
                @kAudioAggregateDeviceMainSubDeviceKey : outputUID,
                @kAudioAggregateDeviceIsPrivateKey : @YES,
                @kAudioAggregateDeviceIsStackedKey : @NO,
                @kAudioAggregateDeviceTapAutoStartKey : @YES,
                @kAudioAggregateDeviceSubDeviceListKey : @[ @{@kAudioSubDeviceUIDKey : outputUID} ],
                @kAudioAggregateDeviceTapListKey : @[ @{
                    @kAudioSubTapDriftCompensationKey : @YES,
                    @kAudioSubTapUIDKey : desc.UUID.UUIDString,
                } ],
            };
            AudioObjectID aggregateID = kAudioObjectUnknown;
            err = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregate, &aggregateID);
            if (err != noErr) {
                NSLog(@"AliezDesk: AudioHardwareCreateAggregateDevice failed: %d", (int)err);
                AliezStopSystemAudioTap();
                return false;
            }
            gAggregateID = aggregateID;
            return true;
        }
    }
#endif
    return false;
}
