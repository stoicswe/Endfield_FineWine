/* Makes the two Ogg files tests/runtime/media-wm.c reads: a .ogg with Vorbis sound and a .ogv
 * with Theora video and Vorbis sound, 2 seconds each. A Mac program, not a Windows one: it
 * encodes with the GStreamer that scripts/build-finewine-deps.sh builds (theoraenc, vorbisenc
 * and oggmux, which come with the decoders), because Homebrew's ffmpeg has no Theora encoder
 * (it is built without libtheora and libvorbis; its own Vorbis encoder is experimental).
 *
 * The frames and the sound are made here and pushed through appsrc: the test sources
 * (videotestsrc, audiotestsrc) are not built. Video is 320x240 I420 at 30 frames a second, a
 * moving gradient; sound is a 440 Hz tone, 44.1 kHz stereo.
 *
 * Build:  clang -o make-ogg make-ogg.c $(PKG_CONFIG_LIBDIR=<deps>/lib/pkgconfig pkg-config
 *         --cflags --libs gstreamer-1.0 gstreamer-app-1.0) -Wl,-rpath,<deps>/lib
 * Run with GST_PLUGIN_SYSTEM_PATH_1_0=<deps>/lib/gstreamer-1.0 and GST_REGISTRY_1_0 set to a
 * file of its own, so that the user's own GStreamer registry is not touched.
 * Usage:  make-ogg <file.ogg> <file.ogv>. Prints "make-ogg: ok" when both were written. */
#include <gst/gst.h>
#include <gst/app/gstappsrc.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#define WIDTH 320
#define HEIGHT 240
#define FPS 30
#define RATE 44100
#define SECONDS 2

static void push_video(GstAppSrc *src)
{
    const gsize size = WIDTH * HEIGHT * 3 / 2;
    int frame, x, y;

    for (frame = 0; frame < FPS * SECONDS; frame++)
    {
        GstBuffer *buffer = gst_buffer_new_allocate(NULL, size, NULL);
        GstMapInfo map;

        gst_buffer_map(buffer, &map, GST_MAP_WRITE);
        for (y = 0; y < HEIGHT; y++)
            for (x = 0; x < WIDTH; x++)
                map.data[y * WIDTH + x] = (guint8)(x + y + frame * 4);
        memset(map.data + WIDTH * HEIGHT, 96, WIDTH * HEIGHT / 4);
        memset(map.data + WIDTH * HEIGHT * 5 / 4, 160, WIDTH * HEIGHT / 4);
        gst_buffer_unmap(buffer, &map);
        GST_BUFFER_PTS(buffer) = gst_util_uint64_scale(frame, GST_SECOND, FPS);
        GST_BUFFER_DURATION(buffer) = gst_util_uint64_scale(1, GST_SECOND, FPS);
        gst_app_src_push_buffer(src, buffer);
    }
    gst_app_src_end_of_stream(src);
}

static void push_audio(GstAppSrc *src)
{
    const int block = 1024;
    int start, i;

    for (start = 0; start < RATE * SECONDS; start += block)
    {
        GstBuffer *buffer = gst_buffer_new_allocate(NULL, block * 2 * sizeof(float), NULL);
        GstMapInfo map;
        float *out;

        gst_buffer_map(buffer, &map, GST_MAP_WRITE);
        out = (float *)map.data;
        for (i = 0; i < block; i++)
            out[2 * i] = out[2 * i + 1] = 0.3f * sinf(2.0f * (float)M_PI * 440.0f * (float)(start + i) / RATE);
        gst_buffer_unmap(buffer, &map);
        GST_BUFFER_PTS(buffer) = gst_util_uint64_scale(start, GST_SECOND, RATE);
        GST_BUFFER_DURATION(buffer) = gst_util_uint64_scale(block, GST_SECOND, RATE);
        gst_app_src_push_buffer(src, buffer);
    }
    gst_app_src_end_of_stream(src);
}

static int make(const char *file, gboolean video)
{
    GstElement *pipe, *el;
    GstMessage *msg;
    GstBus *bus;
    GError *error = NULL;
    char *desc;
    int ret = 0;

    desc = g_strdup_printf(
        "oggmux name=mux ! filesink name=sink "
        "appsrc name=a format=time caps=audio/x-raw,format=F32LE,layout=interleaved,rate=%d,channels=2 "
        "! audioconvert ! vorbisenc quality=0.3 ! queue ! mux. %s",
        RATE, video ? "appsrc name=v format=time caps=video/x-raw,format=I420,width=320,height=240,framerate=30/1 "
                      "! theoraenc ! queue ! mux." : "");
    pipe = gst_parse_launch(desc, &error);
    g_free(desc);
    if (!pipe || error)
    {
        printf("make-ogg: FAILED to make the pipeline: %s\n", error ? error->message : "?");
        return 1;
    }
    el = gst_bin_get_by_name(GST_BIN(pipe), "sink");
    g_object_set(el, "location", file, NULL);
    gst_object_unref(el);

    gst_element_set_state(pipe, GST_STATE_PLAYING);
    el = gst_bin_get_by_name(GST_BIN(pipe), "a");
    push_audio(GST_APP_SRC(el));
    gst_object_unref(el);
    if (video)
    {
        el = gst_bin_get_by_name(GST_BIN(pipe), "v");
        push_video(GST_APP_SRC(el));
        gst_object_unref(el);
    }
    bus = gst_element_get_bus(pipe);
    msg = gst_bus_timed_pop_filtered(bus, 30 * GST_SECOND, GST_MESSAGE_EOS | GST_MESSAGE_ERROR);
    gst_object_unref(bus);
    if (!msg)
    {
        printf("make-ogg: FAILED: %s took too long\n", file);
        ret = 1;
    }
    else if (GST_MESSAGE_TYPE(msg) == GST_MESSAGE_ERROR)
    {
        GError *e = NULL;
        gst_message_parse_error(msg, &e, NULL);
        printf("make-ogg: FAILED to write %s: %s\n", file, e ? e->message : "?");
        ret = 1;
    }
    if (msg) gst_message_unref(msg);
    gst_element_set_state(pipe, GST_STATE_NULL);
    gst_object_unref(pipe);
    return ret;
}

int main(int argc, char **argv)
{
    gst_init(&argc, &argv);
    if (argc < 3)
    {
        printf("usage: make-ogg <file.ogg> <file.ogv>\n");
        return 2;
    }
    if (make(argv[1], FALSE) || make(argv[2], TRUE)) return 1;
    printf("make-ogg: ok\n");
    return 0;
}
