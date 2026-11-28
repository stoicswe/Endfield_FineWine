/* Reads a Windows Media, WebM or Ogg file the way a game does and asks for decoded audio and
 * decoded video. macOS has no decoder for WMV, WMA, VP9 or Opus; the runtime decodes them with
 * FFmpeg through GStreamer's libav plugin, and splits ASF files with GStreamer's asfdemux.
 * Ogg files (.ogg music with Vorbis, .ogv cutscenes with Theora and Vorbis) go through
 * GStreamer's own oggdemux, vorbisdec and theoradec, on libogg, libvorbis and libtheora; only
 * the mf way is for them (tests/runtime/make-ogg.c makes the files).
 *
 * Three ways in, because games use all of them:
 *   mf      Media Foundation's source reader (newer games, Unreal and Unity players): NV12
 *           video and PCM sound, as tests/runtime/media.c asks for.
 *   wmsync  Windows Media's synchronous reader, IWMSyncReader from wmvcore.dll (older games'
 *           WMV cutscenes). Its default output: RGB24 video and PCM sound.
 *   dmo     Windows Media's decoders on their own, as a game's own DirectShow graph uses them
 *           (Nioh: an ASF reader feeding the WMV decoder DMO). The two readers above decode
 *           inside the media source, with GStreamer's decodebin; these decoders go through
 *           Wine's wg_transform instead, which picks its GStreamer element another way. The
 *           compressed samples come from IWMSyncReader, and the WMV decoder (CWMVDecMediaObject)
 *           and the WMA decoder (CWMADecMediaObject) turn them into NV12 and PCM. Making the WMV
 *           decoder is itself the check Nioh fails on: Wine refuses to make it when GStreamer
 *           cannot turn WMV3 into I420.
 *
 * Usage: media-wm.exe mf|wmsync|dmo <file>. Prints "media-wm: <mode> audio=<bytes of the first
 * decoded audio sample> video=<width>x<height> <bytes of the first decoded frame>", with 0 for a
 * stream that is missing or could not be decoded, or "media-wm: <mode> FAILED ..." when the file
 * could not be opened or a decoder could not be made. */
#define COBJMACROS
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <initguid.h>   /* the interface ids below, which come with no import library */
#include <wmsdkidl.h>
#include <mediaobj.h>
#include <mediaerr.h>
#include <amvideo.h>
#include <stdio.h>

#define COUNT(a) (sizeof(a) / sizeof((a)[0]))

/* Windows Media's major types: the same values as DirectShow's MEDIATYPE_Video and _Audio.
 * Defined here so that no import library is needed for them. */
static const GUID video_type = {0x73646976, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
static const GUID audio_type = {0x73647561, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};

/* Windows Media's decoders (wmcodecdsp.h) and the DMO interfaces, defined here so that no
 * further import library is needed. */
static const GUID wmv_decoder_clsid = {0x82d353df, 0x90bd, 0x4382, {0x8b, 0xc2, 0x3f, 0x61, 0x92, 0xb7, 0x6e, 0x34}};
static const GUID wma_decoder_clsid = {0x2eeb4adf, 0x4578, 0x4d10, {0xbc, 0xa7, 0xbb, 0x95, 0x5f, 0x56, 0x32, 0x0a}};
static const GUID media_object_iid = {0xd8ad0f58, 0x5494, 0x4102, {0x97, 0xc5, 0xec, 0x79, 0x8e, 0x59, 0xbc, 0xf4}};
static const GUID media_buffer_iid = {0x59eff8b9, 0x938c, 0x4a26, {0x82, 0xf2, 0x95, 0xcb, 0x84, 0xcd, 0xc8, 0x37}};
static const GUID unknown_iid = {0x00000000, 0x0000, 0x0000, {0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};

static DWORD first_sample_size(IMFSourceReader *reader, DWORD stream)
{
    DWORD total = 0, flags = 0, actual;
    IMFSample *sample = NULL;
    LONGLONG time;
    int tries;

    for (tries = 0; tries < 50 && !sample; tries++)
    {
        if (FAILED(IMFSourceReader_ReadSample(reader, stream, 0, &actual, &flags, &time, &sample))) return 0;
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    }
    if (!sample) return 0;
    IMFSample_GetTotalLength(sample, &total);
    IMFSample_Release(sample);
    return total;
}

static int read_mf(const WCHAR *file)
{
    IMFSourceReader *reader = NULL;
    IMFMediaType *type = NULL;
    DWORD audio = 0, video = 0;
    UINT64 size = 0;
    HRESULT hr;

    MFStartup(MF_VERSION, MFSTARTUP_FULL);
    if (FAILED(hr = MFCreateSourceReaderFromURL(file, NULL, &reader)))
    {
        printf("media-wm: mf FAILED to open the file (%#lx)\n", hr);
        return 1;
    }

    MFCreateMediaType(&type);
    IMFMediaType_SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio);
    IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, &MFAudioFormat_PCM);
    if (SUCCEEDED(IMFSourceReader_SetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM, NULL, type)))
        audio = first_sample_size(reader, MF_SOURCE_READER_FIRST_AUDIO_STREAM);
    IMFMediaType_Release(type);

    MFCreateMediaType(&type);
    IMFMediaType_SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
    IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, &MFVideoFormat_NV12);
    if (SUCCEEDED(IMFSourceReader_SetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, NULL, type)))
    {
        IMFMediaType *current = NULL;
        video = first_sample_size(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM);
        if (SUCCEEDED(IMFSourceReader_GetCurrentMediaType(reader, MF_SOURCE_READER_FIRST_VIDEO_STREAM, &current)))
        {
            IMFMediaType_GetUINT64(current, &MF_MT_FRAME_SIZE, &size);
            IMFMediaType_Release(current);
        }
    }
    IMFMediaType_Release(type);

    printf("media-wm: mf audio=%lu video=%ux%u %lu\n", audio, (unsigned)(size >> 32), (unsigned)size, video);
    IMFSourceReader_Release(reader);
    MFShutdown();
    return 0;
}

/* What an output of the WM reader carries: 1 for video (with its frame size), 2 for audio. */
static int output_kind(IWMSyncReader *reader, DWORD output, LONG *width, LONG *height)
{
    IWMOutputMediaProps *props = NULL;
    WM_MEDIA_TYPE *mt;
    DWORD size = 0;
    GUID major;
    int kind = 0;

    if (FAILED(IWMSyncReader_GetOutputProps(reader, output, &props))) return 0;
    if (SUCCEEDED(IWMOutputMediaProps_GetType(props, &major)))
    {
        if (IsEqualGUID(&major, &audio_type)) kind = 2;
        else if (IsEqualGUID(&major, &video_type))
        {
            kind = 1;
            IWMOutputMediaProps_GetMediaType(props, NULL, &size);
            if (size && (mt = malloc(size)))
            {
                if (SUCCEEDED(IWMOutputMediaProps_GetMediaType(props, mt, &size))
                        && mt->cbFormat >= sizeof(VIDEOINFOHEADER) && mt->pbFormat)
                {
                    const VIDEOINFOHEADER *vih = (const VIDEOINFOHEADER *)mt->pbFormat;
                    *width = vih->bmiHeader.biWidth;
                    *height = vih->bmiHeader.biHeight < 0 ? -vih->bmiHeader.biHeight : vih->bmiHeader.biHeight;
                }
                free(mt);
            }
        }
    }
    IWMOutputMediaProps_Release(props);
    return kind;
}

static int read_wmsync(const WCHAR *file)
{
    HRESULT (WINAPI *create)(IUnknown *, DWORD, IWMSyncReader **);
    DWORD audio = 0, video = 0, count = 0, output, flags, length, i;
    LONG width = 0, height = 0;
    int kinds[16] = {0}, tries;
    IWMSyncReader *reader = NULL;
    QWORD time, duration;
    INSSBuffer *sample;
    HMODULE wmvcore;
    WORD stream;
    HRESULT hr;

    /* No import library for wmvcore.dll comes with llvm-mingw. */
    if (!(wmvcore = LoadLibraryW(L"wmvcore.dll"))
            || !(create = (void *)GetProcAddress(wmvcore, "WMCreateSyncReader")))
    {
        printf("media-wm: wmsync FAILED: no WMCreateSyncReader\n");
        return 1;
    }
    if (FAILED(hr = create(NULL, 0, &reader)))
    {
        printf("media-wm: wmsync FAILED to make a reader (%#lx)\n", hr);
        return 1;
    }
    if (FAILED(hr = IWMSyncReader_Open(reader, file)))
    {
        printf("media-wm: wmsync FAILED to open the file (%#lx)\n", hr);
        IWMSyncReader_Release(reader);
        return 1;
    }
    IWMSyncReader_GetOutputCount(reader, &count);
    for (i = 0; i < count && i < COUNT(kinds); i++)
        kinds[i] = output_kind(reader, i, &width, &height);

    /* Samples come in file order, from every stream: read until one of each has come. */
    for (tries = 0; tries < 400 && (!audio || !video); tries++)
    {
        sample = NULL;
        hr = IWMSyncReader_GetNextSample(reader, 0, &sample, &time, &duration, &flags, &output, &stream);
        if (FAILED(hr)) break;   /* NS_E_NO_MORE_SAMPLES at the end */
        if (!sample) continue;
        length = 0;
        INSSBuffer_GetLength(sample, &length);
        if (output < COUNT(kinds))
        {
            if (kinds[output] == 1 && !video) video = length;
            if (kinds[output] == 2 && !audio) audio = length;
        }
        INSSBuffer_Release(sample);
    }

    printf("media-wm: wmsync audio=%lu video=%ldx%ld %lu\n", audio, width, height, video);
    IWMSyncReader_Close(reader);
    IWMSyncReader_Release(reader);
    return 0;
}

/* The smallest IMediaBuffer a DMO takes: memory of a fixed size. The decoder may keep a
 * reference to an input buffer after ProcessInput returns, so each one is counted. */
struct buffer
{
    IMediaBuffer IMediaBuffer_iface;
    LONG refcount;
    DWORD length, max_length;
    BYTE data[];
};

static struct buffer *impl_from_IMediaBuffer(IMediaBuffer *iface)
{
    return CONTAINING_RECORD(iface, struct buffer, IMediaBuffer_iface);
}

static HRESULT WINAPI buffer_QueryInterface(IMediaBuffer *iface, REFIID iid, void **out)
{
    if (IsEqualGUID(iid, &unknown_iid) || IsEqualGUID(iid, &media_buffer_iid))
    {
        IMediaBuffer_AddRef(iface);
        *out = iface;
        return S_OK;
    }
    *out = NULL;
    return E_NOINTERFACE;
}

static ULONG WINAPI buffer_AddRef(IMediaBuffer *iface)
{
    return InterlockedIncrement(&impl_from_IMediaBuffer(iface)->refcount);
}

static ULONG WINAPI buffer_Release(IMediaBuffer *iface)
{
    struct buffer *buffer = impl_from_IMediaBuffer(iface);
    ULONG refcount = InterlockedDecrement(&buffer->refcount);
    if (!refcount) free(buffer);
    return refcount;
}

static HRESULT WINAPI buffer_SetLength(IMediaBuffer *iface, DWORD length)
{
    struct buffer *buffer = impl_from_IMediaBuffer(iface);
    if (length > buffer->max_length) return E_INVALIDARG;
    buffer->length = length;
    return S_OK;
}

static HRESULT WINAPI buffer_GetMaxLength(IMediaBuffer *iface, DWORD *length)
{
    *length = impl_from_IMediaBuffer(iface)->max_length;
    return S_OK;
}

static HRESULT WINAPI buffer_GetBufferAndLength(IMediaBuffer *iface, BYTE **data, DWORD *length)
{
    struct buffer *buffer = impl_from_IMediaBuffer(iface);
    if (data) *data = buffer->data;
    if (length) *length = buffer->length;
    return S_OK;
}

static IMediaBufferVtbl buffer_vtbl =
{
    buffer_QueryInterface, buffer_AddRef, buffer_Release,
    buffer_SetLength, buffer_GetMaxLength, buffer_GetBufferAndLength,
};

static struct buffer *buffer_create(DWORD max_length)
{
    struct buffer *buffer;
    if (!(buffer = calloc(1, sizeof(*buffer) + max_length))) return NULL;
    buffer->IMediaBuffer_iface.lpVtbl = &buffer_vtbl;
    buffer->refcount = 1;
    buffer->max_length = max_length;
    return buffer;
}

/* One compressed stream of the file and the decoder it goes to. */
struct dmo_stream
{
    WORD number;
    int kind;             /* 1 video, 2 audio */
    IMediaObject *dmo;
    DWORD output_size;    /* bytes of the first decoded output, 0 until there is one */
    LONG width, height;
};

/* Sets the decoder's input to the stream's own type (with its codec data) and its output to NV12
 * for video, or the one PCM type the WMA decoder offers. Setting the output is where Wine makes
 * the GStreamer pipeline. */
static HRESULT dmo_set_types(struct dmo_stream *stream, const WM_MEDIA_TYPE *in)
{
    DMO_MEDIA_TYPE input = {0}, output;
    DWORD i;
    HRESULT hr;

    input.majortype = in->majortype;
    input.subtype = in->subtype;
    input.bFixedSizeSamples = in->bFixedSizeSamples;
    input.bTemporalCompression = in->bTemporalCompression;
    input.lSampleSize = in->lSampleSize;
    input.formattype = in->formattype;
    input.cbFormat = in->cbFormat;
    input.pbFormat = in->pbFormat;
    if (FAILED(hr = IMediaObject_SetInputType(stream->dmo, 0, &input, 0))) return hr;

    for (i = 0; ; i++)
    {
        memset(&output, 0, sizeof(output));
        if (FAILED(hr = IMediaObject_GetOutputType(stream->dmo, 0, i, &output))) return hr;
        if (stream->kind == 2 || IsEqualGUID(&output.subtype, &MFVideoFormat_NV12)) break;
        CoTaskMemFree(output.pbFormat);
    }
    if (stream->kind == 1 && output.cbFormat >= sizeof(VIDEOINFOHEADER) && output.pbFormat)
    {
        const VIDEOINFOHEADER *vih = (const VIDEOINFOHEADER *)output.pbFormat;
        stream->width = vih->bmiHeader.biWidth;
        stream->height = vih->bmiHeader.biHeight < 0 ? -vih->bmiHeader.biHeight : vih->bmiHeader.biHeight;
    }
    hr = IMediaObject_SetOutputType(stream->dmo, 0, &output, 0);
    CoTaskMemFree(output.pbFormat);
    return hr;
}

/* Takes what the decoder has ready; records the size of the first output that is not empty. */
static void dmo_drain(struct dmo_stream *stream)
{
    DMO_OUTPUT_DATA_BUFFER out;
    DWORD status, size = 0, alignment = 0, length;
    struct buffer *buffer;
    int i;

    IMediaObject_GetOutputSizeInfo(stream->dmo, 0, &size, &alignment);
    if (size < 1024 * 1024) size = 1024 * 1024;
    for (i = 0; i < 16; i++)
    {
        if (!(buffer = buffer_create(size))) return;
        memset(&out, 0, sizeof(out));
        out.pBuffer = &buffer->IMediaBuffer_iface;
        status = 0;
        if (IMediaObject_ProcessOutput(stream->dmo, 0, 1, &out, &status) != S_OK)
        {
            IMediaBuffer_Release(&buffer->IMediaBuffer_iface);
            return;
        }
        length = buffer->length;
        IMediaBuffer_Release(&buffer->IMediaBuffer_iface);
        if (length && !stream->output_size) stream->output_size = length;
        if (!(out.dwStatus & DMO_OUTPUT_DATA_BUFFERF_INCOMPLETE)) return;
    }
}

static void dmo_push(struct dmo_stream *stream, INSSBuffer *sample, QWORD time, QWORD duration, DWORD flags)
{
    struct buffer *buffer;
    DWORD length = 0;
    BYTE *data = NULL;
    HRESULT hr;

    if (FAILED(INSSBuffer_GetBufferAndLength(sample, &data, &length)) || !data) return;
    if (!(buffer = buffer_create(length))) return;
    memcpy(buffer->data, data, length);
    buffer->length = length;
    flags = (flags & WM_SF_CLEANPOINT) ? DMO_INPUT_DATA_BUFFERF_SYNCPOINT : 0;
    flags |= DMO_INPUT_DATA_BUFFERF_TIME | DMO_INPUT_DATA_BUFFERF_TIMELENGTH;
    hr = IMediaObject_ProcessInput(stream->dmo, 0, &buffer->IMediaBuffer_iface, flags, time, duration);
    if (hr == (HRESULT)DMO_E_NOTACCEPTING)
    {
        /* It still holds output: take it, then give it the sample again. */
        dmo_drain(stream);
        IMediaObject_ProcessInput(stream->dmo, 0, &buffer->IMediaBuffer_iface, flags, time, duration);
    }
    IMediaBuffer_Release(&buffer->IMediaBuffer_iface);
    dmo_drain(stream);
}

static int read_dmo(const WCHAR *file)
{
    HRESULT (WINAPI *create)(IUnknown *, DWORD, IWMSyncReader **);
    struct dmo_stream streams[8] = {{0}};
    DWORD stream_count = 0, count = 0, flags, output, i;
    IWMSyncReader *reader = NULL;
    IWMProfile *profile = NULL;
    QWORD time, duration;
    struct dmo_stream *video = NULL, *audio = NULL;
    INSSBuffer *sample;
    HMODULE wmvcore;
    WORD number;
    HRESULT hr;
    int tries;

    MFStartup(MF_VERSION, MFSTARTUP_FULL);
    /* Before the file: making the WMV decoder is what Nioh checks, and it fails on its own when
     * GStreamer has nothing for WMV3. */
    {
        IMediaObject *probe = NULL;
        if (FAILED(hr = CoCreateInstance(&wmv_decoder_clsid, NULL, CLSCTX_INPROC_SERVER, &media_object_iid, (void **)&probe)))
        {
            printf("media-wm: dmo FAILED to make the WMV decoder (%#lx)\n", hr);
            return 1;
        }
        IMediaObject_Release(probe);
    }

    if (!(wmvcore = LoadLibraryW(L"wmvcore.dll"))
            || !(create = (void *)GetProcAddress(wmvcore, "WMCreateSyncReader")))
    {
        printf("media-wm: dmo FAILED: no WMCreateSyncReader\n");
        return 1;
    }
    if (FAILED(hr = create(NULL, 0, &reader)) || FAILED(hr = IWMSyncReader_Open(reader, file)))
    {
        printf("media-wm: dmo FAILED to open the file (%#lx)\n", hr);
        if (reader) IWMSyncReader_Release(reader);
        return 1;
    }
    if (FAILED(hr = IWMSyncReader_QueryInterface(reader, &IID_IWMProfile, (void **)&profile)))
    {
        printf("media-wm: dmo FAILED: no IWMProfile (%#lx)\n", hr);
        IWMSyncReader_Release(reader);
        return 1;
    }
    IWMProfile_GetStreamCount(profile, &count);

    /* Compressed samples, as an ASF reader filter hands them on. */
    for (i = 0; i < count && stream_count < COUNT(streams); i++)
    {
        IWMStreamConfig *config = NULL;
        if (FAILED(IWMProfile_GetStream(profile, i, &config))) continue;
        if (SUCCEEDED(IWMStreamConfig_GetStreamNumber(config, &number)))
        {
            streams[stream_count].number = number;
            IWMSyncReader_SetReadStreamSamples(reader, number, TRUE);
            stream_count++;
        }
        IWMStreamConfig_Release(config);
    }

    for (i = 0; i < stream_count; i++)
    {
        struct dmo_stream *stream = &streams[i];
        IWMStreamConfig *config = NULL;
        IWMMediaProps *props = NULL;
        WM_MEDIA_TYPE *mt = NULL;
        DWORD size = 0;

        if (FAILED(IWMProfile_GetStreamByNumber(profile, stream->number, &config))) continue;
        if (SUCCEEDED(IWMStreamConfig_QueryInterface(config, &IID_IWMMediaProps, (void **)&props)))
        {
            IWMMediaProps_GetMediaType(props, NULL, &size);
            if (size && (mt = malloc(size)) && SUCCEEDED(IWMMediaProps_GetMediaType(props, mt, &size)))
            {
                const GUID *clsid = NULL;
                if (IsEqualGUID(&mt->majortype, &video_type) && !video) { stream->kind = 1; clsid = &wmv_decoder_clsid; }
                else if (IsEqualGUID(&mt->majortype, &audio_type) && !audio) { stream->kind = 2; clsid = &wma_decoder_clsid; }
                if (clsid)
                {
                    if (FAILED(hr = CoCreateInstance(clsid, NULL, CLSCTX_INPROC_SERVER, &media_object_iid, (void **)&stream->dmo)))
                        printf("media-wm: dmo: no %s decoder (%#lx)\n", stream->kind == 1 ? "video" : "audio", hr);
                    else if (FAILED(hr = dmo_set_types(stream, mt)))
                    {
                        printf("media-wm: dmo: the %s decoder refused the stream's types (%#lx)\n",
                                stream->kind == 1 ? "video" : "audio", hr);
                        IMediaObject_Release(stream->dmo);
                        stream->dmo = NULL;
                    }
                    if (stream->dmo) { if (stream->kind == 1) video = stream; else audio = stream; }
                }
            }
            free(mt);
            IWMMediaProps_Release(props);
        }
        IWMStreamConfig_Release(config);
    }

    for (tries = 0; tries < 400 && ((video && !video->output_size) || (audio && !audio->output_size)); tries++)
    {
        sample = NULL;
        hr = IWMSyncReader_GetNextSample(reader, 0, &sample, &time, &duration, &flags, &output, &number);
        if (FAILED(hr)) break;   /* NS_E_NO_MORE_SAMPLES at the end */
        if (!sample) continue;
        for (i = 0; i < stream_count; i++)
            if (streams[i].number == number && streams[i].dmo)
                dmo_push(&streams[i], sample, time, duration, flags);
        INSSBuffer_Release(sample);
    }

    printf("media-wm: dmo audio=%lu video=%ldx%ld %lu\n", audio ? audio->output_size : 0,
            video ? video->width : 0, video ? video->height : 0, video ? video->output_size : 0);
    for (i = 0; i < stream_count; i++)
        if (streams[i].dmo) IMediaObject_Release(streams[i].dmo);
    IWMProfile_Release(profile);
    IWMSyncReader_Close(reader);
    IWMSyncReader_Release(reader);
    MFShutdown();
    return 0;
}

int wmain(int argc, WCHAR **argv)
{
    int ret;

    if (argc < 3) return 2;
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (!wcscmp(argv[1], L"wmsync")) ret = read_wmsync(argv[2]);
    else if (!wcscmp(argv[1], L"dmo")) ret = read_dmo(argv[2]);
    else ret = read_mf(argv[2]);
    CoUninitialize();
    return ret;
}
