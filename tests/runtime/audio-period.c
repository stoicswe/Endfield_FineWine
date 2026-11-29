/* audio-period.c: opens the default output device in shared mode, reports the device period
 * and the buffer size the stream got, and plays half a second of silence.
 *
 * Runtime patch 0072 makes a playback stream's period at least as long as the block the Mac's
 * device really takes data in (512 frames, 11.6 ms, on Bluetooth and other 44.1 kHz devices).
 * A shared stream's buffer is three periods, so the buffer must hold at least three default
 * periods. Nothing is heard: the buffers are marked silent.
 *
 * The second check is the one patch 0072 changes: a stream at another rate than the device's
 * (48 kHz on a 44.1 kHz device, or 44.1 kHz on any other) must ask the device for a block of
 * its period in the device's frames. Before, it asked in its own frames and the device's
 * block, which GetDevicePeriod reports, grew by the ratio of the rates (512 frames became 557).
 * If the device does not take that format, the second check is skipped and a note is printed.
 *
 * Prints "audio-period: ok rate <Hz> default <100 ns> minimum <100 ns> buffer <frames>
 * latency <100 ns> other <Hz> default <100 ns> buffer <frames>" (or "other skipped") or what
 * went wrong.
 * Build: x86_64-w64-mingw32-clang -O1 -o audio-period.exe audio-period.c -lole32 */
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <stdio.h>

#define CHECK(hr, what) do { if (FAILED(hr)) { printf("audio-period: %s failed 0x%08lx\n", what, (unsigned long)(hr)); return 1; } } while (0)

int main(void)
{
    IMMDeviceEnumerator *enumerator = NULL;
    IMMDevice *device = NULL;
    IAudioClient *client = NULL;
    IAudioRenderClient *render = NULL;
    WAVEFORMATEX *format = NULL;
    REFERENCE_TIME def_period = 0, min_period = 0, latency = 0, def_period2 = 0, min_period2 = 0;
    UINT32 buffer_frames = 0, buffer_frames2 = 0, padding = 0, room, needed, rate, other_rate;
    char other[160] = " other skipped";
    DWORD end;
    BYTE *data;
    HRESULT hr;

    setvbuf(stdout, NULL, _IONBF, 0);
    hr = CoInitializeEx(NULL, COINIT_MULTITHREADED); CHECK(hr, "CoInitializeEx");
    hr = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&enumerator);
    CHECK(hr, "creating the device enumerator");
    hr = IMMDeviceEnumerator_GetDefaultAudioEndpoint(enumerator, eRender, eConsole, &device);
    if (hr == E_NOTFOUND || hr == HRESULT_FROM_WIN32(ERROR_NOT_FOUND)) { printf("audio-period: no output device\n"); return 2; }
    CHECK(hr, "getting the default output device");
    hr = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&client); CHECK(hr, "activating the audio client");
    hr = IAudioClient_GetMixFormat(client, &format); CHECK(hr, "GetMixFormat");
    hr = IAudioClient_GetDevicePeriod(client, &def_period, &min_period); CHECK(hr, "GetDevicePeriod");
    if (def_period <= 0 || min_period <= 0 || min_period > def_period)
    {
        printf("audio-period: odd device periods default %lld minimum %lld\n", (long long)def_period, (long long)min_period);
        return 1;
    }

    /* no duration and no period: Wine's own, three periods of the device's default */
    hr = IAudioClient_Initialize(client, AUDCLNT_SHAREMODE_SHARED, 0, 0, 0, format, NULL); CHECK(hr, "Initialize");
    hr = IAudioClient_GetBufferSize(client, &buffer_frames); CHECK(hr, "GetBufferSize");
    hr = IAudioClient_GetStreamLatency(client, &latency); CHECK(hr, "GetStreamLatency");
    hr = IAudioClient_GetService(client, &IID_IAudioRenderClient, (void **)&render); CHECK(hr, "GetService");

    /* three default periods, less a frame for each rounding */
    needed = (UINT32)(3 * def_period * format->nSamplesPerSec / 10000000);
    needed = needed > 3 ? needed - 3 : 0;
    if (buffer_frames < needed)
    {
        printf("audio-period: buffer of %u frames is shorter than three periods of %lld (%u frames)\n",
               buffer_frames, (long long)def_period, needed);
        return 1;
    }

    hr = IAudioRenderClient_GetBuffer(render, buffer_frames, &data); CHECK(hr, "GetBuffer");
    hr = IAudioRenderClient_ReleaseBuffer(render, buffer_frames, AUDCLNT_BUFFERFLAGS_SILENT); CHECK(hr, "ReleaseBuffer");
    hr = IAudioClient_Start(client); CHECK(hr, "Start");
    for (end = GetTickCount() + 500; GetTickCount() < end; Sleep(5))
    {
        hr = IAudioClient_GetCurrentPadding(client, &padding); CHECK(hr, "GetCurrentPadding");
        if (!(room = buffer_frames - padding)) continue;
        hr = IAudioRenderClient_GetBuffer(render, room, &data); CHECK(hr, "GetBuffer");
        hr = IAudioRenderClient_ReleaseBuffer(render, room, AUDCLNT_BUFFERFLAGS_SILENT); CHECK(hr, "ReleaseBuffer");
    }
    hr = IAudioClient_Stop(client); CHECK(hr, "Stop");

    IAudioRenderClient_Release(render);
    render = NULL;
    IAudioClient_Release(client);
    client = NULL;

    /* a stream at another rate than the device's: the device's block must not grow */
    rate = format->nSamplesPerSec;
    other_rate = rate == 44100 ? 48000 : 44100;
    hr = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&client); CHECK(hr, "activating the second audio client");
    format->nSamplesPerSec = other_rate;
    format->nAvgBytesPerSec = other_rate * format->nBlockAlign;
    hr = IAudioClient_Initialize(client, AUDCLNT_SHAREMODE_SHARED,
                                 AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                                 0, 0, format, NULL);
    if (FAILED(hr))
        printf("audio-period: note: a stream at %u Hz could not be made (0x%08lx), second check skipped\n",
               other_rate, (unsigned long)hr);
    else
    {
        hr = IAudioClient_GetDevicePeriod(client, &def_period2, &min_period2); CHECK(hr, "second GetDevicePeriod");
        hr = IAudioClient_GetBufferSize(client, &buffer_frames2); CHECK(hr, "second GetBufferSize");
        if (def_period2 > def_period + 100)
        {
            printf("audio-period: a %u Hz stream made the device's block longer: default %lld, was %lld\n",
                   other_rate, (long long)def_period2, (long long)def_period);
            return 1;
        }
        needed = (UINT32)((3 * def_period * other_rate + 9999999) / 10000000);
        needed = needed > 3 ? needed - 3 : 0;
        if (buffer_frames2 < needed)
        {
            printf("audio-period: %u Hz buffer of %u frames is shorter than three periods of %lld (%u frames)\n",
                   other_rate, buffer_frames2, (long long)def_period, needed);
            return 1;
        }
        sprintf(other, " other %u default %lld buffer %u", other_rate, (long long)def_period2, buffer_frames2);
    }
    printf("audio-period: ok rate %lu default %lld minimum %lld buffer %u latency %lld%s\n",
           (unsigned long)rate, (long long)def_period,
           (long long)min_period, buffer_frames, (long long)latency, other);

    IAudioClient_Release(client);
    IMMDevice_Release(device);
    IMMDeviceEnumerator_Release(enumerator);
    CoTaskMemFree(format);
    CoUninitialize();
    return 0;
}
