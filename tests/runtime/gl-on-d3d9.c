/* gl-on-d3d9.c: OpenGL 1.x the way a 2003 game uses it, for GLDirect (OpenGL on Direct3D 9,
 * scripts/build-gldirect.sh). A small window, a WGL context, a clear, and one textured triangle
 * with fog and an alpha test, read back with glReadPixels before the swap. Only OpenGL 1.1
 * calls: GLDirect's Mesa 6.0 is OpenGL 1.x, and so are the games it is for.
 *
 * The triangle covers the lower left half of the view. Its texture is opaque red on the left
 * and fully transparent green on the right; GL_MODULATE with a white vertex colour, linear fog
 * from 0 to 1 in eye space and the triangle at eye depth 0.5, so the red half comes out half
 * fogged to white. The alpha test (GL_GREATER 0.5) must drop the green half, which leaves the
 * blue of the clear there. Without the alpha test that half would be pale green; without fog
 * the left half would be pure red. Both were wrong through DXVK before Siliconium moved them
 * into GLDirect's pixel shader.
 *
 * The same program also runs on Wine's own OpenGL, so it checks that the test itself is right.
 * GL_RENDERER tells the two apart: GLDirect's starts with "GLDirect".
 * A small window is shown for a moment. Prints "gl-on-d3d9: ok <renderer>" on success. */
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { VIEW = 64 };

static int failures;

/* Hands the window its pending messages. */
static void pump(void)
{
    MSG msg;
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageW(&msg); }
}
static void check(int ok, const char *what) { if (!ok) { failures++; printf("FAIL %s\n", what); } }

/* Pixel (x, y) from the bottom left, as glReadPixels gives it, against an RGB value. */
static int close_to(const unsigned char *pixels, int x, int y, int r, int g, int b, const char *what)
{
    const unsigned char *p = pixels + (y * VIEW + x) * 4;
    int ok = abs(p[0] - r) <= 12 && abs(p[1] - g) <= 12 && abs(p[2] - b) <= 12;
    if (!ok) printf("%s at %d,%d: %d,%d,%d, expected %d,%d,%d\n", what, x, y, p[0], p[1], p[2], r, g, b);
    return ok;
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    WNDCLASSW wc = {0};
    wc.style = CS_OWNDC; wc.lpfnWndProc = DefWindowProcW; wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = L"FineWineGLOnD3D9";
    RegisterClassW(&wc);
    RECT rect = { 0, 0, VIEW, VIEW };
    AdjustWindowRect(&rect, WS_OVERLAPPEDWINDOW, FALSE);
    HWND window = CreateWindowExW(0, wc.lpszClassName, L"FineWine OpenGL on Direct3D 9 check", WS_OVERLAPPEDWINDOW,
                                  80, 80, rect.right - rect.left, rect.bottom - rect.top, NULL, NULL, wc.hInstance, NULL);
    if (!window) { printf("gl-on-d3d9: no window\n"); return 1; }
    ShowWindow(window, SW_SHOWNOACTIVATE);
    UpdateWindow(window);
    pump();

    HDC dc = GetDC(window);
    PIXELFORMATDESCRIPTOR pfd = { sizeof(pfd), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER,
                                  PFD_TYPE_RGBA, 32 };
    pfd.cDepthBits = 24;
    int format = ChoosePixelFormat(dc, &pfd);
    if (!format || !SetPixelFormat(dc, format, &pfd)) { printf("gl-on-d3d9: no pixel format\n"); return 1; }
    HGLRC rc = wglCreateContext(dc);
    if (!rc || !wglMakeCurrent(dc, rc)) { printf("gl-on-d3d9: no OpenGL context\n"); return 1; }
    /* a copy: the string need not outlive the context */
    char renderer[256];
    const char *name = (const char *)glGetString(GL_RENDERER);
    snprintf(renderer, sizeof(renderer), "%s", name ? name : "(no renderer)");
    printf("renderer: %s, version %s\n", renderer, (const char *)glGetString(GL_VERSION));

    /* One cleared frame shown and the messages handled first, so that the Mac side of the
       window has its drawable before the frame that is read back. Without that the first
       read could see a view that is not ready yet, which says nothing about the drawing. */
    glClearColor(0, 0, 0, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    SwapBuffers(dc);
    pump();

    glViewport(0, 0, VIEW, VIEW);
    glMatrixMode(GL_PROJECTION); glLoadIdentity();
    glMatrixMode(GL_MODELVIEW); glLoadIdentity();
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_CULL_FACE);
    glClearColor(0, 0, 1, 1);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

    /* 2x2: the left column opaque red, the right one transparent green */
    static const unsigned char texels[2 * 2 * 4] = {
        255, 0, 0, 255,   0, 255, 0, 0,
        255, 0, 0, 255,   0, 255, 0, 0,
    };
    GLuint texture;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 2, 2, 0, GL_RGBA, GL_UNSIGNED_BYTE, texels);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP);
    glTexEnvi(GL_TEXTURE_ENV, GL_TEXTURE_ENV_MODE, GL_MODULATE);
    glEnable(GL_TEXTURE_2D);

    glEnable(GL_ALPHA_TEST);
    glAlphaFunc(GL_GREATER, 0.5f);

    static const GLfloat fog_colour[4] = { 1, 1, 1, 1 };
    glEnable(GL_FOG);
    glFogi(GL_FOG_MODE, GL_LINEAR);
    glFogf(GL_FOG_START, 0.0f);
    glFogf(GL_FOG_END, 1.0f);
    glFogfv(GL_FOG_COLOR, fog_colour);
    glHint(GL_FOG_HINT, GL_NICEST);

    /* eye depth 0.5 everywhere: fog factor (1 - 0.5) / (1 - 0) = 0.5 */
    glColor4f(1, 1, 1, 1);
    glBegin(GL_TRIANGLES);
    glTexCoord2f(0, 0); glVertex3f(-1, -1, -0.5f);
    glTexCoord2f(1, 0); glVertex3f( 1, -1, -0.5f);
    glTexCoord2f(0, 1); glVertex3f(-1,  1, -0.5f);
    glEnd();
    check(glGetError() == GL_NO_ERROR, "draw");
    glFinish();

    static unsigned char pixels[VIEW * VIEW * 4];
    memset(pixels, 0x55, sizeof(pixels));
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadBuffer(GL_BACK);
    glReadPixels(0, 0, VIEW, VIEW, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
    check(glGetError() == GL_NO_ERROR, "glReadPixels");
    /* x + y < 64 is inside the triangle; the texture's left column is x < 32 */
    check(close_to(pixels, 56, 56, 0, 0, 255, "the clear outside the triangle"), "clear colour");
    check(close_to(pixels, 12, 20, 255, 128, 128, "red texture with fog"), "textured, fogged, kept by the alpha test");
    check(close_to(pixels, 40, 8, 0, 0, 255, "transparent texture"), "dropped by the alpha test");

    SwapBuffers(dc);
    check(glGetError() == GL_NO_ERROR, "swap");

    wglMakeCurrent(NULL, NULL);
    wglDeleteContext(rc);
    ReleaseDC(window, dc);
    DestroyWindow(window);
    if (failures) { printf("gl-on-d3d9: %d failures (%s)\n", failures, renderer); return 1; }
    printf("gl-on-d3d9: ok %s\n", renderer);
    return 0;
}
