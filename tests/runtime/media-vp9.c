/* Checks what games ask Media Foundation for before they play a VP9 .webm cutscene (runtime
 * patch 0083). MacGameFix found that Ninja Gaiden 4 asks MFTEnumEx for a decoder that takes
 * MFVideoFormat_VP90 and quits when there is none, and that players opening a file by its name
 * look for a byte stream handler for its extension or MIME type.
 *
 *   1. MFTEnumEx finds a video decoder with VP90 input; it is made from the first one found,
 *      and it takes VP90 at 320x240 as input and NV12 as output.
 *   2. The byte stream handler registration from the patch: the .webm and .mkv keys under
 *      HKLM\Software\Microsoft\Windows Media Foundation\ByteStreamHandlers name Wine's
 *      GStreamer handler, and MFGetSupportedMimeTypes (mf.dll, which reads those keys) lists
 *      video/webm.
 *   3. If a .webm file is given: the source resolver turns its path into a media source
 *      (CreateObjectFromURL), and a source reader on it gives a native video type, which is
 *      printed. This step does not test the patch: unpatched Wine opens a .webm too, through
 *      the resolver's fallback to the GStreamer handler. Wine's GStreamer media source decodes
 *      inside the source, so games that read a .webm through the source reader get raw video
 *      and never use the decoder transform.
 *   4. If an .ivf file is given (raw VP9 frames, as ffmpeg -f ivf writes them): its frames go
 *      through the decoder transform until one NV12 frame comes out. This is the path a game
 *      with its own demuxer takes.
 *   5. If a second .ivf file is given (raw VP8 frames): the same with a decoder set to VP80.
 *
 * Usage: media-vp9.exe [<clip.webm>|- [<clip.ivf>|- [<clip-vp8.ivf>]]]. The last line is
 * "media-vp9: ok mft=MSVPx|other webm=<native subtype or -> frame=<w>x<h> <bytes>|- vp8=<w>x<h> <bytes>|-",
 * or "media-vp9: FAILED <what>". */
#define COBJMACROS
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <mftransform.h>
#include <propvarutil.h>
#include <stdio.h>
#include <string.h>

static const GUID vp90 = {0x30395056, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
static const GUID vp80 = {0x30385056, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
static const GUID nv12 = {0x3231564e, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
/* CLSID_MSVPxDecoder, Microsoft's VP9 Video Extensions decoder (mfidl.idl). */
static const GUID msvpx_clsid = {0xe3aaf548, 0xc9a4, 0x4c6e, {0x23, 0x4d, 0x5a, 0xda, 0x37, 0x4b, 0x00, 0x00}};

static int failed(const char *what, HRESULT hr)
{
    printf("media-vp9: FAILED %s (%#lx)\n", what, hr);
    return 1;
}

static void fourcc(const GUID *subtype, char out[8])
{
    DWORD f = subtype->Data1;
    if (f >= 0x20202020 && f < 0x7f7f7f7f)
        snprintf(out, 8, "%c%c%c%c", (char)f, (char)(f >> 8), (char)(f >> 16), (char)(f >> 24));
    else
        snprintf(out, 8, "%lu", f);
}

static HRESULT set_nv12_output(IMFTransform *mft)
{
    IMFMediaType *type;
    GUID subtype;
    DWORD i;
    HRESULT hr;

    for (i = 0; SUCCEEDED(hr = IMFTransform_GetOutputAvailableType(mft, 0, i, &type)); i++)
    {
        if (SUCCEEDED(IMFMediaType_GetGUID(type, &MF_MT_SUBTYPE, &subtype)) && IsEqualGUID(&subtype, &nv12))
        {
            hr = IMFTransform_SetOutputType(mft, 0, type, 0);
            IMFMediaType_Release(type);
            return hr;
        }
        IMFMediaType_Release(type);
    }
    return hr;
}

/* Asks the decoder for output until it needs more input. Returns the bytes of the first
 * frame that came out, 0 if none; -1 on an error. */
static LONG drain_output(IMFTransform *mft, IMFSample **out_sample, DWORD *out_size)
{
    MFT_OUTPUT_DATA_BUFFER output;
    IMFMediaBuffer *buffer;
    DWORD status, bytes = 0;
    HRESULT hr;
    int tries;

    for (tries = 0; tries < 4; tries++)
    {
        MFT_OUTPUT_STREAM_INFO info = {0};
        IMFTransform_GetOutputStreamInfo(mft, 0, &info);
        if (!*out_sample || info.cbSize > *out_size)
        {
            if (*out_sample) IMFSample_Release(*out_sample);
            *out_size = info.cbSize ? info.cbSize : 320 * 240 * 3 / 2;
            MFCreateSample(out_sample);
            MFCreateMemoryBuffer(*out_size, &buffer);
            IMFSample_AddBuffer(*out_sample, buffer);
            IMFMediaBuffer_Release(buffer);
        }
        memset(&output, 0, sizeof(output));
        output.pSample = *out_sample;
        hr = IMFTransform_ProcessOutput(mft, 0, 1, &output, &status);
        if (output.pEvents) IMFCollection_Release(output.pEvents);
        if (hr == MF_E_TRANSFORM_STREAM_CHANGE)
        {
            if (FAILED(set_nv12_output(mft))) return -1;
            continue;
        }
        if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return 0;
        if (FAILED(hr)) return -1;
        IMFSample_GetTotalLength(*out_sample, &bytes);
        if (bytes) return bytes;
    }
    return 0;
}

/* Raw VP9 frames from an IVF file: a 32-byte header, then per frame a 4-byte size and an 8-byte
 * time stamp before the frame. Returns the number of bytes of the first NV12 frame, 0 if none. */
static DWORD decode_ivf(IMFTransform *mft, const WCHAR *file, UINT32 *width, UINT32 *height)
{
    IMFMediaBuffer *buffer;
    IMFSample *sample, *out_sample = NULL;
    unsigned char header[32], frame_header[12];
    DWORD bytes = 0, frame_size, out_size = 0;
    IMFMediaType *type;
    LONGLONG time = 0;
    LONG got;
    BYTE *data;
    HRESULT hr;
    FILE *f;
    int frames = 0;

    if (!(f = _wfopen(file, L"rb"))) return 0;
    if (fread(header, 1, sizeof(header), f) != sizeof(header) || memcmp(header, "DKIF", 4)) { fclose(f); return 0; }

    while (!bytes && frames < 60 && fread(frame_header, 1, sizeof(frame_header), f) == sizeof(frame_header))
    {
        frame_size = frame_header[0] | frame_header[1] << 8 | frame_header[2] << 16 | (DWORD)frame_header[3] << 24;
        if (!frame_size || frame_size > 8 << 20) break;
        if (FAILED(MFCreateMemoryBuffer(frame_size, &buffer))) break;
        IMFMediaBuffer_Lock(buffer, &data, NULL, NULL);
        if (fread(data, 1, frame_size, f) != frame_size) { IMFMediaBuffer_Unlock(buffer); IMFMediaBuffer_Release(buffer); break; }
        IMFMediaBuffer_Unlock(buffer);
        IMFMediaBuffer_SetCurrentLength(buffer, frame_size);
        MFCreateSample(&sample);
        IMFSample_AddBuffer(sample, buffer);
        IMFMediaBuffer_Release(buffer);
        IMFSample_SetSampleTime(sample, time);
        IMFSample_SetSampleDuration(sample, 333333);
        time += 333333;
        frames++;
        hr = IMFTransform_ProcessInput(mft, 0, sample, 0);
        if (hr == MF_E_NOTACCEPTING)
        {
            /* The decoder is full: take its output, then give it the same frame again. */
            if ((got = drain_output(mft, &out_sample, &out_size)) < 0) { IMFSample_Release(sample); break; }
            bytes = got;
            if (!bytes) hr = IMFTransform_ProcessInput(mft, 0, sample, 0);
        }
        IMFSample_Release(sample);
        if (bytes) break;
        if (FAILED(hr)) break;

        if ((got = drain_output(mft, &out_sample, &out_size)) < 0) break;
        bytes = got;
    }
    fclose(f);
    if (out_sample) IMFSample_Release(out_sample);

    if (bytes && SUCCEEDED(IMFTransform_GetOutputCurrentType(mft, 0, &type)))
    {
        UINT64 size = 0;
        IMFMediaType_GetUINT64(type, &MF_MT_FRAME_SIZE, &size);
        *width = size >> 32;
        *height = (UINT32)size;
        IMFMediaType_Release(type);
    }
    return bytes;
}

/* A decoder from the first MFTEnumEx result for this input type, set to 320x240 in and NV12 out. */
static int make_decoder(const GUID *subtype, const char *name, IMFTransform **mft, GUID *clsid)
{
    MFT_REGISTER_TYPE_INFO input = {MFMediaType_Video, *subtype};
    IMFActivate **activates = NULL;
    IMFMediaType *type;
    UINT32 count = 0, i;
    char what[64];
    HRESULT hr;

    /* As Ninja Gaiden 4 asks for it (MacGameFix: flags 0x3F). */
    hr = MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER, 0x3f, &input, NULL, &activates, &count);
    snprintf(what, sizeof(what), "MFTEnumEx found no %s decoder", name);
    if (FAILED(hr) || !count) return failed(what, hr);
    printf("media-vp9: MFTEnumEx found %u %s decoder(s)\n", count, name);
    IMFActivate_GetGUID(activates[0], &MFT_TRANSFORM_CLSID_Attribute, clsid);
    hr = IMFActivate_ActivateObject(activates[0], &IID_IMFTransform, (void **)mft);
    for (i = 0; i < count; i++) IMFActivate_Release(activates[i]);
    CoTaskMemFree(activates);
    snprintf(what, sizeof(what), "to make the %s decoder", name);
    if (FAILED(hr)) return failed(what, hr);

    MFCreateMediaType(&type);
    IMFMediaType_SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
    IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, subtype);
    IMFMediaType_SetUINT64(type, &MF_MT_FRAME_SIZE, (UINT64)320 << 32 | 240);
    IMFMediaType_SetUINT64(type, &MF_MT_FRAME_RATE, (UINT64)30 << 32 | 1);
    hr = IMFTransform_SetInputType(*mft, 0, type, 0);
    IMFMediaType_Release(type);
    snprintf(what, sizeof(what), "SetInputType %s 320x240", name);
    if (FAILED(hr)) return failed(what, hr);
    if (FAILED(hr = set_nv12_output(*mft))) return failed("SetOutputType NV12", hr);
    return 0;
}

/* The patch's registry key for one extension names Wine's GStreamer byte stream handler. */
static BOOL handler_registered(const WCHAR *extension)
{
    WCHAR path[128] = L"Software\\Microsoft\\Windows Media Foundation\\ByteStreamHandlers\\";
    HKEY key;
    LONG ret;

    wcscat(path, extension);
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, path, 0, KEY_READ, &key)) return FALSE;
    ret = RegQueryValueExW(key, L"{317df618-5e5a-468a-9f15-d827a9a08162}", NULL, NULL, NULL, NULL);
    RegCloseKey(key);
    return !ret;
}

int wmain(int argc, WCHAR **argv)
{
    HRESULT (WINAPI *get_mime_types)(PROPVARIANT *);
    char webm[16] = "-", frame[64] = "-", vp8[64] = "-";
    IMFTransform *mft = NULL;
    IMFMediaType *type;
    UINT32 i, width = 0, height = 0;
    PROPVARIANT mimes;
    HMODULE mf;
    BOOL found;
    GUID clsid = {0};
    HRESULT hr;

    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr = MFStartup(MF_VERSION, MFSTARTUP_FULL))) return failed("MFStartup", hr);

    /* 1. The VP9 decoder. */
    if (make_decoder(&vp90, "VP90", &mft, &clsid)) return 1;

    /* 2. The registered byte stream handlers: the keys, and as mf.dll lists them. */
    if (!handler_registered(L".webm")) return failed("no GStreamer byte stream handler registered for .webm", E_FAIL);
    if (!handler_registered(L".mkv")) return failed("no GStreamer byte stream handler registered for .mkv", E_FAIL);
    found = FALSE;
    if ((mf = LoadLibraryW(L"mf.dll")) && (get_mime_types = (void *)GetProcAddress(mf, "MFGetSupportedMimeTypes")))
    {
        PropVariantInit(&mimes);
        if (SUCCEEDED(get_mime_types(&mimes)) && mimes.vt == (VT_VECTOR | VT_LPWSTR))
        {
            for (i = 0; i < mimes.calpwstr.cElems; i++)
                if (!_wcsicmp(mimes.calpwstr.pElems[i], L"video/webm")) found = TRUE;
        }
        PropVariantClear(&mimes);
    }
    if (!found) return failed("MFGetSupportedMimeTypes does not list video/webm", E_FAIL);

    /* 3. The .webm by its path ("-" skips it). */
    if (argc > 1 && wcscmp(argv[1], L"-"))
    {
        IMFSourceResolver *resolver;
        IMFMediaSource *source = NULL;
        IMFSourceReader *reader = NULL;
        MF_OBJECT_TYPE object_type;
        IUnknown *object = NULL;
        GUID subtype;

        if (FAILED(hr = MFCreateSourceResolver(&resolver))) return failed("MFCreateSourceResolver", hr);
        hr = IMFSourceResolver_CreateObjectFromURL(resolver, argv[1], MF_RESOLUTION_MEDIASOURCE, NULL, &object_type, &object);
        IMFSourceResolver_Release(resolver);
        if (FAILED(hr) || object_type != MF_OBJECT_MEDIASOURCE) return failed("CreateObjectFromURL on the .webm", hr);
        IUnknown_QueryInterface(object, &IID_IMFMediaSource, (void **)&source);
        IUnknown_Release(object);
        if (!source) return failed("the .webm's object is not a media source", E_NOINTERFACE);
        if (FAILED(hr = MFCreateSourceReaderFromMediaSource(source, NULL, &reader)))
        {
            IMFMediaSource_Shutdown(source);
            IMFMediaSource_Release(source);
            return failed("MFCreateSourceReaderFromMediaSource on the .webm", hr);
        }
        hr = IMFSourceReader_GetNativeMediaType(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, 0, &type);
        if (SUCCEEDED(hr))
        {
            IMFMediaType_GetGUID(type, &MF_MT_SUBTYPE, &subtype);
            fourcc(&subtype, webm);
            IMFMediaType_Release(type);
        }
        IMFSourceReader_Release(reader);
        IMFMediaSource_Shutdown(source);
        IMFMediaSource_Release(source);
        if (FAILED(hr)) return failed("the .webm's source reader has no native video type", hr);
        printf("media-vp9: the .webm opened by its path; the source reader's native video type is %s\n", webm);
    }

    /* 4. Raw VP9 frames through the decoder. */
    if (argc > 2 && wcscmp(argv[2], L"-"))
    {
        DWORD bytes = decode_ivf(mft, argv[2], &width, &height);
        if (!bytes) return failed("no frame came out of the VP9 decoder", E_FAIL);
        snprintf(frame, sizeof(frame), "%ux%u %lu", width, height, bytes);
    }
    IMFTransform_Release(mft);

    /* 5. Raw VP8 frames through a decoder set to VP80. */
    if (argc > 3)
    {
        IMFTransform *vp8_mft = NULL;
        GUID vp8_clsid = {0};
        DWORD bytes;

        if (make_decoder(&vp80, "VP80", &vp8_mft, &vp8_clsid)) return 1;
        bytes = decode_ivf(vp8_mft, argv[3], &width, &height);
        IMFTransform_Release(vp8_mft);
        if (!bytes) return failed("no frame came out of the VP8 decoder", E_FAIL);
        snprintf(vp8, sizeof(vp8), "%ux%u %lu", width, height, bytes);
    }

    printf("media-vp9: ok mft=%s webm=%s frame=%s vp8=%s\n", IsEqualGUID(&clsid, &msvpx_clsid) ? "MSVPx" : "other", webm, frame, vp8);
    MFShutdown();
    return 0;
}
