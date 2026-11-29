/* Opens a video file with Media Foundation's media source, without a source reader in between,
 * picks one of the source's own uncompressed video types (NV12 or I420) and checks that the samples
 * the media source hands out carry a 2D buffer, as they do on Windows (runtime patch 0067).
 * Programs such as METAL GEAR SOLID: Peace Walker ask the buffer for IMF2DBuffer2 and crash
 * when it is not there.
 *
 * NV12 rows of a 320-wide frame need no padding, so the frame is written straight into the
 * buffer; I420 rows are padded to 384 bytes, so the source writes a scratch copy and
 * ContiguousCopyFrom() places each row. The planes are checked through ContiguousCopyTo():
 * the first U and V rows must vary across the width and differ from each other, and the last
 * luma and chroma rows must not be empty.
 *
 * Usage: media-2d-buffer.exe <file> [nv12|i420]. Prints "media-2d-buffer: ok <subtype>
 * <width>x<height> pitch <pitch> length <contiguous length>" or what failed. */
#define COBJMACROS
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mferror.h>
#include <stdio.h>
#include <stdlib.h>

static HRESULT get_event(IMFMediaEventGenerator *gen, MediaEventType want, PROPVARIANT *value)
{
    IMFMediaEvent *event;
    MediaEventType type;
    HRESULT hr, status;
    int waited = 0;

    for (;;)
    {
        hr = IMFMediaEventGenerator_GetEvent(gen, MF_EVENT_FLAG_NO_WAIT, &event);
        if (hr == MF_E_NO_EVENTS_AVAILABLE)
        {
            if ((waited += 10) > 15000) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
            Sleep(10);
            continue;
        }
        if (FAILED(hr)) return hr;
        IMFMediaEvent_GetType(event, &type);
        IMFMediaEvent_GetStatus(event, &status);
        if (type == want)
        {
            if (value) IMFMediaEvent_GetValue(event, value);
            IMFMediaEvent_Release(event);
            return status;
        }
        IMFMediaEvent_Release(event);
        if (type == MEError || type == MEEndOfStream) return FAILED(status) ? status : MF_E_END_OF_STREAM;
    }
}

int wmain(int argc, WCHAR **argv)
{
    const GUID *want = &MFVideoFormat_NV12;
    const char *name = "nv12";
    IMFPresentationDescriptor *pd = NULL;
    IMFSourceResolver *resolver = NULL;
    IMFMediaSource *source = NULL;
    IMFMediaStream *stream = NULL;
    IMFMediaBuffer *buffer = NULL;
    IMF2DBuffer2 *buffer2 = NULL;
    IMF2DBuffer *buffer_2d = NULL;
    IMFSample *sample = NULL;
    MF_OBJECT_TYPE obj_type;
    PROPVARIANT var, empty;
    DWORD count, i, length = 0;
    BOOL found = FALSE;
    UINT64 size = 0;
    IUnknown *unk;
    BYTE *scanline0;
    LONG pitch = 0;
    HRESULT hr;

    if (argc < 2) return 2;
    if (argc > 2 && !wcscmp(argv[2], L"i420")) { want = &MFVideoFormat_I420; name = "i420"; }

    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    MFStartup(MF_VERSION, MFSTARTUP_FULL);

    if (FAILED(hr = MFCreateSourceResolver(&resolver))
            || FAILED(hr = IMFSourceResolver_CreateObjectFromURL(resolver, argv[1], MF_RESOLUTION_MEDIASOURCE,
                    NULL, &obj_type, &unk)))
    {
        printf("media-2d-buffer: FAILED to open the file (%#lx)\n", hr);
        return 1;
    }
    IUnknown_QueryInterface(unk, &IID_IMFMediaSource, (void **)&source);
    IUnknown_Release(unk);
    if (FAILED(hr = IMFMediaSource_CreatePresentationDescriptor(source, &pd)))
    {
        printf("media-2d-buffer: FAILED to get the presentation descriptor (%#lx)\n", hr);
        return 1;
    }

    IMFPresentationDescriptor_GetStreamDescriptorCount(pd, &count);
    for (i = 0; i < count; i++)
    {
        IMFStreamDescriptor *sd;
        IMFMediaTypeHandler *handler;
        BOOL selected;
        GUID major;

        IMFPresentationDescriptor_GetStreamDescriptorByIndex(pd, i, &selected, &sd);
        IMFStreamDescriptor_GetMediaTypeHandler(sd, &handler);
        IMFMediaTypeHandler_GetMajorType(handler, &major);
        if (!found && IsEqualGUID(&major, &MFMediaType_Video))
        {
            DWORD types = 0, j;
            IMFMediaTypeHandler_GetMediaTypeCount(handler, &types);
            for (j = 0; j < types && !found; j++)
            {
                IMFMediaType *type;
                GUID subtype;
                if (FAILED(IMFMediaTypeHandler_GetMediaTypeByIndex(handler, j, &type))) continue;
                if (SUCCEEDED(IMFMediaType_GetGUID(type, &MF_MT_SUBTYPE, &subtype)) && IsEqualGUID(&subtype, want)
                        && SUCCEEDED(IMFMediaTypeHandler_SetCurrentMediaType(handler, type)))
                {
                    IMFMediaType_GetUINT64(type, &MF_MT_FRAME_SIZE, &size);
                    found = TRUE;
                }
                IMFMediaType_Release(type);
            }
            if (found) IMFPresentationDescriptor_SelectStream(pd, i);
        }
        else
            IMFPresentationDescriptor_DeselectStream(pd, i);
        IMFMediaTypeHandler_Release(handler);
        IMFStreamDescriptor_Release(sd);
    }
    if (!found)
    {
        printf("media-2d-buffer: FAILED, the media source offers no %s video type\n", name);
        return 1;
    }

    PropVariantInit(&empty);
    if (FAILED(hr = IMFMediaSource_Start(source, pd, NULL, &empty)))
    {
        printf("media-2d-buffer: FAILED to start the source (%#lx)\n", hr);
        return 1;
    }
    PropVariantInit(&var);
    if (FAILED(hr = get_event((IMFMediaEventGenerator *)source, MENewStream, &var)) || var.vt != VT_UNKNOWN
            || FAILED(IUnknown_QueryInterface(var.punkVal, &IID_IMFMediaStream, (void **)&stream)))
    {
        printf("media-2d-buffer: FAILED, no video stream started (%#lx)\n", hr);
        return 1;
    }
    PropVariantClear(&var);

    if (FAILED(hr = IMFMediaStream_RequestSample(stream, NULL))
            || FAILED(hr = get_event((IMFMediaEventGenerator *)stream, MEMediaSample, &var)) || var.vt != VT_UNKNOWN
            || FAILED(IUnknown_QueryInterface(var.punkVal, &IID_IMFSample, (void **)&sample)))
    {
        printf("media-2d-buffer: FAILED, no sample from the media source (%#lx)\n", hr);
        return 1;
    }
    PropVariantClear(&var);

    if (FAILED(hr = IMFSample_GetBufferByIndex(sample, 0, &buffer)))
    {
        printf("media-2d-buffer: FAILED, the sample has no buffer (%#lx)\n", hr);
        return 1;
    }
    if (FAILED(hr = IMFMediaBuffer_QueryInterface(buffer, &IID_IMF2DBuffer, (void **)&buffer_2d)))
    {
        printf("media-2d-buffer: FAILED, the %s sample's buffer is not an IMF2DBuffer (%#lx)\n", name, hr);
        return 1;
    }
    if (FAILED(hr = IMFMediaBuffer_QueryInterface(buffer, &IID_IMF2DBuffer2, (void **)&buffer2)))
    {
        printf("media-2d-buffer: FAILED, the %s sample's buffer is not an IMF2DBuffer2 (%#lx)\n", name, hr);
        return 1;
    }
    IMF2DBuffer_GetContiguousLength(buffer_2d, &length);
    if (FAILED(hr = IMF2DBuffer_Lock2D(buffer_2d, &scanline0, &pitch)))
    {
        printf("media-2d-buffer: FAILED, Lock2D (%#lx)\n", hr);
        return 1;
    }
    else
    {
        /* testsrc is a colour pattern: the first rows must not all be zero. */
        unsigned int sum = 0, x, w = (unsigned int)(size >> 32);
        for (x = 0; x < w; x++) sum += scanline0[x];
        IMF2DBuffer_Unlock2D(buffer_2d);
        if (!sum)
        {
            printf("media-2d-buffer: FAILED, the first row of the frame is empty\n");
            return 1;
        }
    }

    /* Check the planes, not just the first luma row: a chroma plane written at
     * the wrong offset, or a padded frame not written back row by row, would
     * still pass the check above. testsrc's colour pattern changes hue across
     * the width, so the first U and V rows are not constant and differ from
     * each other, and no plane's last row is all zero. */
    {
        unsigned int w = (unsigned int)(size >> 32), h = (unsigned int)size, x, cw = w / 2, ch = h / 2;
        unsigned int u_min = 255, u_max = 0, v_min = 255, v_max = 0, diff = 0, sum_y = 0, sum_c = 0;
        BYTE *copy, *y_plane, *c_plane;

        if (length < w * h + 2 * cw * ch || !(copy = malloc(length)))
        {
            printf("media-2d-buffer: FAILED, contiguous length %lu is too small for %ux%u\n", length, w, h);
            return 1;
        }
        if (FAILED(hr = IMF2DBuffer_ContiguousCopyTo(buffer_2d, copy, length)))
        {
            printf("media-2d-buffer: FAILED, ContiguousCopyTo (%#lx)\n", hr);
            return 1;
        }
        y_plane = copy;
        c_plane = copy + w * h;
        for (x = 0; x < cw; x++)
        {
            /* NV12: one plane of U,V pairs; I420: a U plane, then a V plane. */
            BYTE u = want == &MFVideoFormat_NV12 ? c_plane[2 * x] : c_plane[x];
            BYTE v = want == &MFVideoFormat_NV12 ? c_plane[2 * x + 1] : c_plane[cw * ch + x];
            if (u < u_min) u_min = u;
            if (u > u_max) u_max = u;
            if (v < v_min) v_min = v;
            if (v > v_max) v_max = v;
            diff += u > v ? u - v : v - u;
        }
        for (x = 0; x < w; x++) sum_y += y_plane[(h - 1) * w + x];
        for (x = 0; x < (want == &MFVideoFormat_NV12 ? w : cw); x++)
            sum_c += want == &MFVideoFormat_NV12 ? c_plane[(ch - 1) * w + x] : c_plane[2 * cw * ch - cw + x];
        free(copy);
        if (u_max - u_min < 16 || v_max - v_min < 16 || diff < cw)
        {
            printf("media-2d-buffer: FAILED, the %s chroma looks misplaced (U %u-%u, V %u-%u, |U-V| %u)\n",
                    name, u_min, u_max, v_min, v_max, diff);
            return 1;
        }
        if (!sum_y || !sum_c)
        {
            printf("media-2d-buffer: FAILED, the %s frame's last %s row is empty\n", name, sum_y ? "chroma" : "luma");
            return 1;
        }
    }

    printf("media-2d-buffer: ok %s %ux%u pitch %ld length %lu\n", name, (unsigned)(size >> 32), (unsigned)size,
            pitch, length);

    IMF2DBuffer2_Release(buffer2);
    IMF2DBuffer_Release(buffer_2d);
    IMFMediaBuffer_Release(buffer);
    IMFSample_Release(sample);
    IMFMediaStream_Release(stream);
    IMFMediaSource_Shutdown(source);
    IMFPresentationDescriptor_Release(pd);
    IMFMediaSource_Release(source);
    IMFSourceResolver_Release(resolver);
    MFShutdown();
    return 0;
}
