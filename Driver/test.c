// Tests the driver without installing it, by calling it the way Core Audio would.
#include "PatchbayDriver.c"
#include <stdio.h>
#include <unistd.h>
static int bad;
#define OK(c, t) do { int ok = (c); printf("%s %s\n", ok ? "OK     " : "FAILED ", t); bad += !ok; } while (0)
static UInt64 asked;
static OSStatus request(AudioServerPlugInHostRef h, AudioObjectID d, UInt64 a, void *i) { asked = a; return 0; }
int main(void) {
    AudioServerPlugInHostInterface host = { 0 };
    host.RequestDeviceConfigurationChange = request;
    AudioServerPlugInDriverInterface **p = OSXPatchbay_Create(NULL, kAudioServerPlugInTypeUUID), **driver = NULL;
    OK(p && (*p)->QueryInterface(p, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID), (LPVOID *)&driver) == 0 && driver, "Interface available");
    (*driver)->Initialize(driver, &host);
    AudioObjectPropertyAddress a = { kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectID ids[8]; UInt32 size = 0;
    (*driver)->GetPropertyData(driver, 1, 0, &a, 0, NULL, sizeof ids, &size, ids);
    OK(size == 4 * sizeof(AudioObjectID), "Four devices");
    const AudioObjectPropertySelector sel[] = { kAudioObjectPropertyBaseClass, kAudioObjectPropertyClass, kAudioObjectPropertyOwner, kAudioObjectPropertyName, kAudioObjectPropertyManufacturer, kAudioDevicePropertyDeviceUID, kAudioDevicePropertyModelUID, kAudioDevicePropertyTransportType, kAudioDevicePropertyRelatedDevices, kAudioDevicePropertyClockDomain, kAudioDevicePropertyDeviceIsAlive, kAudioDevicePropertyDeviceIsRunning, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioDevicePropertyDeviceCanBeDefaultSystemDevice, kAudioDevicePropertyLatency, kAudioDevicePropertyStreams, kAudioObjectPropertyControlList, kAudioDevicePropertySafetyOffset, kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyAvailableNominalSampleRates, kAudioDevicePropertyIsHidden, kAudioDevicePropertyPreferredChannelsForStereo, kAudioDevicePropertyPreferredChannelLayout, kAudioDevicePropertyZeroTimeStampPeriod };
    int fine = 1; char data[1024];
    for (UInt32 i = 0; i < 4; i++) for (UInt32 s = 0; s < sizeof sel / sizeof *sel; s++) {
        a.mSelector = sel[s]; UInt32 want = 0, got = 0;
        if (!(*driver)->HasProperty(driver, ids[i], 0, &a) || (*driver)->GetPropertyDataSize(driver, ids[i], 0, &a, 0, NULL, &want)
            || (*driver)->GetPropertyData(driver, ids[i], 0, &a, 0, NULL, want, &got, data) || want != got) fine = 0;
    }
    OK(fine, "All device properties readable");
    AudioObjectID dev = ids[0]; Float64 rate = 48000, wrong = 12345;
    a.mSelector = kAudioDevicePropertyNominalSampleRate;
    OK((*driver)->SetPropertyData(driver, dev, 0, &a, 0, NULL, 8, &wrong) != 0, "Unknown sample rate rejected");
    (*driver)->SetPropertyData(driver, dev, 0, &a, 0, NULL, 8, &rate);
    (*driver)->PerformDeviceConfigurationChange(driver, dev, asked, NULL);
    (*driver)->GetPropertyData(driver, dev, 0, &a, 0, NULL, 8, &size, &wrong);
    OK(wrong == 48000, "Sample rate changes");
    (*driver)->StartIO(driver, dev, 1);
    static Float32 in[1024], out[1024]; AudioServerPlugInIOCycleInfo info = { 0 };
    int same = 1; Float32 n = 0;
    for (int c = 0; c < 400; c++) {   // wraps around the ring buffer several times
        for (int i = 0; i < 1024; i++) in[i] = ++n;
        info.mOutputTime.mSampleTime = info.mInputTime.mSampleTime = c * 512;
        (*driver)->DoIOOperation(driver, dev, dev + 2, 1, kAudioServerPlugInIOOperationWriteMix, 512, &info, in, NULL);
        (*driver)->DoIOOperation(driver, dev, dev + 1, 1, kAudioServerPlugInIOOperationReadInput, 512, &info, out, NULL);
        if (memcmp(in, out, sizeof in)) same = 0;
    }
    OK(same, "Output reaches the input unchanged");
    info.mInputTime.mSampleTime = 400 * 512;
    (*driver)->DoIOOperation(driver, dev, dev + 1, 1, kAudioServerPlugInIOOperationReadInput, 512, &info, out, NULL);
    int silent = 1; for (int i = 0; i < 1024; i++) if (out[i]) silent = 0;
    info.mInputTime.mSampleTime = 0;
    (*driver)->DoIOOperation(driver, ids[1], ids[1] + 1, 1, kAudioServerPlugInIOOperationReadInput, 512, &info, out, NULL);
    for (int i = 0; i < 1024; i++) if (out[i]) silent = 0;
    OK(silent, "Silence without new audio, devices are separate");
    Float64 s1, s2; UInt64 h1, h2, seed;
    (*driver)->GetZeroTimeStamp(driver, dev, 1, &s1, &h1, &seed); usleep(800000);
    (*driver)->GetZeroTimeStamp(driver, dev, 1, &s2, &h2, &seed);
    Float64 measured = (s2 - s1) / ((h2 - h1) / gTicksPerSecond);
    OK(s2 > s1 && measured > 47999 && measured < 48001, "Clock runs at the sample rate");
    return bad != 0;
}
