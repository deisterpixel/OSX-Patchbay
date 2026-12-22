// Virtual stereo devices: whatever is played to the output appears at the input.
// OSX Patchbay plays app audio into them; GarageBand, Logic etc. record it.
#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <string.h>

enum { kDevices = 4, kFirst = 10, kStep = 10, kInput = 1, kOutput = 2, kChannels = 2, kRing = 65536, kPeriod = 16384 };

static const char *const kNames[kDevices] = { "Patchbay – GarageBand", "Patchbay – Logic Pro", "Patchbay 1", "Patchbay 2" };
static const char *const kUIDs[kDevices] = { "OSXPatchbay:GarageBand", "OSXPatchbay:Logic", "OSXPatchbay:1", "OSXPatchbay:2" };
static const Float64 kRates[] = { 44100, 48000, 88200, 96000 };
enum { kRateCount = 4 };

typedef struct {
    pthread_mutex_t lock;
    Float64 rate;
    UInt32 clients;
    UInt64 anchor, periods, seed;
    _Atomic SInt64 writeEnd;
    Float32 ring[kRing * kChannels];
} Device;

static Device gDevices[kDevices];
static AudioServerPlugInHostRef gHost;
static _Atomic UInt32 gRefs = 1;
static Float64 gTicksPerSecond;

static Device *deviceFor(AudioObjectID id, UInt32 *index, UInt32 *part) {
    if (id < kFirst) return NULL;
    UInt32 i = (id - kFirst) / kStep, p = (id - kFirst) % kStep;
    if (i >= kDevices || p > kOutput) return NULL;
    if (index) *index = i;
    if (part) *part = p;
    return &gDevices[i];
}

static Boolean rateOK(Float64 rate) {
    for (int i = 0; i < kRateCount; i++) if (kRates[i] == rate) return true;
    return false;
}

static AudioStreamBasicDescription formatFor(Float64 rate) {
    AudioStreamBasicDescription f = { rate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked,
        kChannels * 4, 1, kChannels * 4, kChannels, 32, 0 };
    return f;
}

#pragma mark Properties

#define VALUE(type, value) do { *size = sizeof(type); if (data) { \
    if (max < sizeof(type)) return kAudioHardwareBadPropertySizeError; *(type *)data = (value); } return 0; } while (0)
#define STRING(text) do { *size = sizeof(CFStringRef); if (data) { \
    if (max < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError; \
    *(CFStringRef *)data = CFStringCreateWithCString(NULL, (text), kCFStringEncodingUTF8); } return 0; } while (0)

static OSStatus list(const void *items, UInt32 count, UInt32 each, UInt32 max, UInt32 *size, void *data) {
    UInt32 total = count * each;
    if (data) { UInt32 fit = max / each * each; if (total > fit) total = fit; if (total) memcpy(data, items, total); }
    *size = total;
    return 0;
}

static OSStatus pluginProperty(const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 max, UInt32 *size, void *data) {
    switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: VALUE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: VALUE(AudioClassID, kAudioPlugInClassID);
        case kAudioObjectPropertyOwner: VALUE(AudioObjectID, kAudioObjectUnknown);
        case kAudioObjectPropertyManufacturer: STRING("OSX Patchbay");
        case kAudioPlugInPropertyResourceBundle: STRING("");
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList: {
            AudioObjectID ids[kDevices];
            for (UInt32 i = 0; i < kDevices; i++) ids[i] = kFirst + i * kStep;
            return list(ids, kDevices, sizeof(AudioObjectID), max, size, data);
        }
        case kAudioPlugInPropertyBoxList:
        case kAudioPlugInPropertyClockDeviceList: *size = 0; return 0;
        case kAudioPlugInPropertyTranslateUIDToBox:
        case kAudioPlugInPropertyTranslateUIDToClockDevice: VALUE(AudioObjectID, kAudioObjectUnknown);
        case kAudioPlugInPropertyTranslateUIDToDevice: {
            AudioObjectID found = kAudioObjectUnknown;
            if (data) {
                if (qSize != sizeof(CFStringRef) || !q) return kAudioHardwareBadPropertySizeError;
                for (UInt32 i = 0; i < kDevices; i++) {
                    CFStringRef uid = CFStringCreateWithCString(NULL, kUIDs[i], kCFStringEncodingUTF8);
                    if (CFEqual(uid, *(const CFStringRef *)q)) found = kFirst + i * kStep;
                    CFRelease(uid);
                }
            }
            VALUE(AudioObjectID, found);
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus deviceProperty(Device *d, UInt32 index, const AudioObjectPropertyAddress *a, UInt32 max, UInt32 *size, void *data) {
    AudioObjectID self = kFirst + index * kStep;
    switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: VALUE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: VALUE(AudioClassID, kAudioDeviceClassID);
        case kAudioObjectPropertyOwner: VALUE(AudioObjectID, kAudioObjectPlugInObject);
        case kAudioObjectPropertyName: STRING(kNames[index]);
        case kAudioObjectPropertyManufacturer: STRING("OSX Patchbay");
        case kAudioDevicePropertyDeviceUID: STRING(kUIDs[index]);
        case kAudioDevicePropertyModelUID: STRING("OSXPatchbay:Model");
        case kAudioDevicePropertyTransportType: VALUE(UInt32, kAudioDeviceTransportTypeVirtual);
        case kAudioDevicePropertyRelatedDevices: return list(&self, 1, sizeof self, max, size, data);
        case kAudioDevicePropertyClockDomain: VALUE(UInt32, 0);
        case kAudioDevicePropertyDeviceIsAlive: VALUE(UInt32, 1);
        case kAudioDevicePropertyDeviceIsRunning: {
            pthread_mutex_lock(&d->lock); UInt32 on = d->clients > 0; pthread_mutex_unlock(&d->lock);
            VALUE(UInt32, on);
        }
        // Only selectable as an input, so nobody sends the system sound here by accident.
        case kAudioDevicePropertyDeviceCanBeDefaultDevice: VALUE(UInt32, a->mScope == kAudioObjectPropertyScopeInput);
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: VALUE(UInt32, 0);
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset: VALUE(UInt32, 0);
        case kAudioDevicePropertyIsHidden: VALUE(UInt32, 0);
        case kAudioDevicePropertyZeroTimeStampPeriod: VALUE(UInt32, kPeriod);
        case kAudioObjectPropertyControlList: *size = 0; return 0;
        case kAudioObjectPropertyOwnedObjects:
        case kAudioDevicePropertyStreams: {
            AudioObjectID ids[2]; UInt32 n = 0;
            if (a->mScope != kAudioObjectPropertyScopeOutput) ids[n++] = self + kInput;
            if (a->mScope != kAudioObjectPropertyScopeInput) ids[n++] = self + kOutput;
            return list(ids, n, sizeof(AudioObjectID), max, size, data);
        }
        case kAudioDevicePropertyNominalSampleRate: {
            pthread_mutex_lock(&d->lock); Float64 rate = d->rate; pthread_mutex_unlock(&d->lock);
            VALUE(Float64, rate);
        }
        case kAudioDevicePropertyAvailableNominalSampleRates: {
            AudioValueRange r[kRateCount];
            for (int i = 0; i < kRateCount; i++) r[i].mMinimum = r[i].mMaximum = kRates[i];
            return list(r, kRateCount, sizeof(AudioValueRange), max, size, data);
        }
        case kAudioDevicePropertyPreferredChannelsForStereo: {
            UInt32 pair[2] = { 1, 2 };
            return list(pair, 2, sizeof(UInt32), max, size, data);
        }
        case kAudioDevicePropertyPreferredChannelLayout: {
            UInt32 need = offsetof(AudioChannelLayout, mChannelDescriptions) + kChannels * sizeof(AudioChannelDescription);
            *size = need;
            if (!data) return 0;
            if (max < need) return kAudioHardwareBadPropertySizeError;
            memset(data, 0, need);
            AudioChannelLayout *l = data;
            l->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
            l->mNumberChannelDescriptions = kChannels;
            l->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Left;
            l->mChannelDescriptions[1].mChannelLabel = kAudioChannelLabel_Right;
            return 0;
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus streamProperty(Device *d, UInt32 index, UInt32 part, const AudioObjectPropertyAddress *a, UInt32 max, UInt32 *size, void *data) {
    switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: VALUE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: VALUE(AudioClassID, kAudioStreamClassID);
        case kAudioObjectPropertyOwner: VALUE(AudioObjectID, kFirst + index * kStep);
        case kAudioObjectPropertyOwnedObjects: *size = 0; return 0;
        case kAudioStreamPropertyIsActive: VALUE(UInt32, 1);
        case kAudioStreamPropertyDirection: VALUE(UInt32, part == kInput);
        case kAudioStreamPropertyTerminalType: VALUE(UInt32, part == kInput ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeSpeaker);
        case kAudioStreamPropertyStartingChannel: VALUE(UInt32, 1);
        case kAudioStreamPropertyLatency: VALUE(UInt32, 0);
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat: {
            pthread_mutex_lock(&d->lock); Float64 rate = d->rate; pthread_mutex_unlock(&d->lock);
            VALUE(AudioStreamBasicDescription, formatFor(rate));
        }
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats: {
            AudioStreamRangedDescription r[kRateCount];
            for (int i = 0; i < kRateCount; i++) {
                r[i].mFormat = formatFor(kRates[i]);
                r[i].mSampleRateRange.mMinimum = r[i].mSampleRateRange.mMaximum = kRates[i];
            }
            return list(r, kRateCount, sizeof(AudioStreamRangedDescription), max, size, data);
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus property(AudioObjectID id, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 max, UInt32 *size, void *data) {
    if (id == kAudioObjectPlugInObject) return pluginProperty(a, qSize, q, max, size, data);
    UInt32 index, part;
    Device *d = deviceFor(id, &index, &part);
    if (!d) return kAudioHardwareBadObjectError;
    return part ? streamProperty(d, index, part, a, max, size, data) : deviceProperty(d, index, a, max, size, data);
}

static Boolean HasProperty(AudioServerPlugInDriverRef r, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a) {
    UInt32 size;
    return a && property(id, a, 0, NULL, 0, &size, NULL) == 0;
}

static OSStatus IsPropertySettable(AudioServerPlugInDriverRef r, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a, Boolean *out) {
    if (!a || !out) return kAudioHardwareIllegalOperationError;
    if (!HasProperty(r, id, pid, a)) return kAudioHardwareUnknownPropertyError;
    *out = a->mSelector == kAudioDevicePropertyNominalSampleRate || a->mSelector == kAudioStreamPropertyVirtualFormat
        || a->mSelector == kAudioStreamPropertyPhysicalFormat;
    return 0;
}

static OSStatus GetPropertyDataSize(AudioServerPlugInDriverRef r, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 *size) {
    if (!a || !size) return kAudioHardwareIllegalOperationError;
    return property(id, a, qSize, q, 0, size, NULL);
}

static OSStatus GetPropertyData(AudioServerPlugInDriverRef r, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 max, UInt32 *size, void *data) {
    if (!a || !size || !data) return kAudioHardwareIllegalOperationError;
    return property(id, a, qSize, q, max, size, data);
}

static OSStatus SetPropertyData(AudioServerPlugInDriverRef r, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 size, const void *data) {
    if (!a || !data) return kAudioHardwareIllegalOperationError;
    UInt32 index, part;
    Device *d = deviceFor(id, &index, &part);
    if (!d) return kAudioHardwareBadObjectError;
    Float64 rate;
    if (!part && a->mSelector == kAudioDevicePropertyNominalSampleRate) {
        if (size != sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        rate = *(const Float64 *)data;
        if (!rateOK(rate)) return kAudioHardwareIllegalOperationError;
    } else if (part && (a->mSelector == kAudioStreamPropertyVirtualFormat || a->mSelector == kAudioStreamPropertyPhysicalFormat)) {
        if (size != sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
        const AudioStreamBasicDescription *f = data;
        rate = f->mSampleRate;
        if (f->mFormatID != kAudioFormatLinearPCM || f->mChannelsPerFrame != kChannels || f->mBitsPerChannel != 32 || !rateOK(rate))
            return kAudioDeviceUnsupportedFormatError;
    } else return kAudioHardwareUnknownPropertyError;
    pthread_mutex_lock(&d->lock); Boolean change = d->rate != rate; pthread_mutex_unlock(&d->lock);
    // The system stops the audio first and then calls PerformDeviceConfigurationChange.
    return change ? gHost->RequestDeviceConfigurationChange(gHost, kFirst + index * kStep, (UInt64)rate, NULL) : 0;
}

#pragma mark Audio

static void restart(Device *d) {
    d->anchor = mach_absolute_time();
    d->periods = 0;
    d->seed++;
    atomic_store(&d->writeEnd, 0);
    memset(d->ring, 0, sizeof d->ring);
}

static OSStatus PerformDeviceConfigurationChange(AudioServerPlugInDriverRef r, AudioObjectID id, UInt64 action, void *info) {
    Device *d = deviceFor(id, NULL, NULL);
    if (!d) return kAudioHardwareBadObjectError;
    if (!rateOK((Float64)action)) return kAudioHardwareIllegalOperationError;
    pthread_mutex_lock(&d->lock); d->rate = (Float64)action; restart(d); pthread_mutex_unlock(&d->lock);
    return 0;
}
static OSStatus AbortDeviceConfigurationChange(AudioServerPlugInDriverRef r, AudioObjectID id, UInt64 action, void *info) { return 0; }

static OSStatus StartIO(AudioServerPlugInDriverRef r, AudioObjectID id, UInt32 client) {
    Device *d = deviceFor(id, NULL, NULL);
    if (!d) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&d->lock); if (d->clients++ == 0) restart(d); pthread_mutex_unlock(&d->lock);
    return 0;
}
static OSStatus StopIO(AudioServerPlugInDriverRef r, AudioObjectID id, UInt32 client) {
    Device *d = deviceFor(id, NULL, NULL);
    if (!d) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&d->lock); if (d->clients) d->clients--; pthread_mutex_unlock(&d->lock);
    return 0;
}

static OSStatus GetZeroTimeStamp(AudioServerPlugInDriverRef r, AudioObjectID id, UInt32 client, Float64 *sample, UInt64 *host, UInt64 *seed) {
    Device *d = deviceFor(id, NULL, NULL);
    if (!d) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&d->lock);
    Float64 ticks = gTicksPerSecond / d->rate * kPeriod;
    UInt64 passed = mach_absolute_time() - d->anchor;
    d->periods = (UInt64)((Float64)passed / ticks);
    *sample = (Float64)(d->periods * kPeriod);
    *host = d->anchor + (UInt64)((Float64)d->periods * ticks);
    *seed = d->seed;
    pthread_mutex_unlock(&d->lock);
    return 0;
}

static OSStatus WillDoIOOperation(AudioServerPlugInDriverRef r, AudioObjectID id, UInt32 client, UInt32 op, Boolean *will, Boolean *inPlace) {
    if (will) *will = op == kAudioServerPlugInIOOperationReadInput || op == kAudioServerPlugInIOOperationWriteMix;
    if (inPlace) *inPlace = true;
    return 0;
}
static OSStatus BeginIOOperation(AudioServerPlugInDriverRef r, AudioObjectID id, UInt32 c, UInt32 op, UInt32 n, const AudioServerPlugInIOCycleInfo *i) { return 0; }
static OSStatus EndIOOperation(AudioServerPlugInDriverRef r, AudioObjectID id, UInt32 c, UInt32 op, UInt32 n, const AudioServerPlugInIOCycleInfo *i) { return 0; }

static Float32 *slot(Device *d, SInt64 frame) { return &d->ring[((UInt64)frame % kRing) * kChannels]; }

static OSStatus DoIOOperation(AudioServerPlugInDriverRef r, AudioObjectID id, AudioObjectID stream, UInt32 client, UInt32 op,
                              UInt32 frames, const AudioServerPlugInIOCycleInfo *info, void *main, void *secondary) {
    Device *d = deviceFor(id, NULL, NULL);
    if (!d || !main) return kAudioHardwareBadObjectError;
    if (frames > kRing / 2) return kAudioHardwareIllegalOperationError;
    Float32 *buffer = main;
    SInt64 end = atomic_load(&d->writeEnd);
    if (op == kAudioServerPlugInIOOperationWriteMix) {
        SInt64 start = (SInt64)info->mOutputTime.mSampleTime;
        // Fill gaps since the last write with silence.
        SInt64 gap = end > start - kRing ? end : start - kRing;
        for (SInt64 f = gap; f < start; f++) memset(slot(d, f), 0, kChannels * sizeof(Float32));
        for (UInt32 i = 0; i < frames; i++) memcpy(slot(d, start + i), buffer + i * kChannels, kChannels * sizeof(Float32));
        if (start + frames > end) atomic_store(&d->writeEnd, start + frames);
    } else if (op == kAudioServerPlugInIOOperationReadInput) {
        SInt64 start = (SInt64)info->mInputTime.mSampleTime;
        for (UInt32 i = 0; i < frames; i++) {
            SInt64 f = start + i;
            Boolean valid = f >= 0 && f < end && f >= end - kRing;
            if (valid) memcpy(buffer + i * kChannels, slot(d, f), kChannels * sizeof(Float32));
            else memset(buffer + i * kChannels, 0, kChannels * sizeof(Float32));
        }
    }
    return 0;
}

#pragma mark Entry point

static HRESULT QueryInterface(void *self, REFIID iid, LPVOID *out);
static ULONG AddRef(void *self) { return ++gRefs; }
static ULONG Release(void *self) { return gRefs > 1 ? --gRefs : gRefs; }

static OSStatus Initialize(AudioServerPlugInDriverRef r, AudioServerPlugInHostRef host) {
    gHost = host;
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    gTicksPerSecond = 1e9 * base.denom / base.numer;
    for (int i = 0; i < kDevices; i++) { pthread_mutex_init(&gDevices[i].lock, NULL); gDevices[i].rate = 44100; }
    return 0;
}
static OSStatus CreateDevice(AudioServerPlugInDriverRef r, CFDictionaryRef d, const AudioServerPlugInClientInfo *c, AudioObjectID *o) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus DestroyDevice(AudioServerPlugInDriverRef r, AudioObjectID o) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus AddDeviceClient(AudioServerPlugInDriverRef r, AudioObjectID o, const AudioServerPlugInClientInfo *c) { return 0; }
static OSStatus RemoveDeviceClient(AudioServerPlugInDriverRef r, AudioObjectID o, const AudioServerPlugInClientInfo *c) { return 0; }

static AudioServerPlugInDriverInterface gInterface = {
    NULL, QueryInterface, AddRef, Release, Initialize, CreateDevice, DestroyDevice, AddDeviceClient, RemoveDeviceClient,
    PerformDeviceConfigurationChange, AbortDeviceConfigurationChange, HasProperty, IsPropertySettable, GetPropertyDataSize,
    GetPropertyData, SetPropertyData, StartIO, StopIO, GetZeroTimeStamp, WillDoIOOperation, BeginIOOperation, DoIOOperation, EndIOOperation
};
static AudioServerPlugInDriverInterface *gInterfacePtr = &gInterface;

static HRESULT QueryInterface(void *self, REFIID iid, LPVOID *out) {
    CFUUIDRef wanted = CFUUIDCreateFromUUIDBytes(NULL, iid);
    Boolean ok = CFEqual(wanted, IUnknownUUID) || CFEqual(wanted, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(wanted);
    if (!ok) { *out = NULL; return E_NOINTERFACE; }
    AddRef(self);
    *out = &gInterfacePtr;
    return S_OK;
}

__attribute__((visibility("default"))) void *OSXPatchbay_Create(CFAllocatorRef allocator, CFUUIDRef type) {
    return CFEqual(type, kAudioServerPlugInTypeUUID) ? &gInterfacePtr : NULL;
}
