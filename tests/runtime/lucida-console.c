/* Runtime patch 0129: "Lucida Console" is a monospaced font.
 * Asks GDI for Lucida Console and checks it is fixed-pitch and that 'i' is as wide as 'W'.
 * Without the replacement Wine falls back to a proportional font and both checks fail.
 * Prints "lucida-console: ok" when they hold. */
#include <windows.h>
#include <stdio.h>

int main(void)
{
    HDC dc = CreateCompatibleDC(NULL);
    LOGFONTA lf = { 0 };
    HFONT font, old;
    TEXTMETRICA tm;
    SIZE si, sw;
    char face[LF_FACESIZE] = "";
    int fixed, same;

    lf.lfHeight = -16;
    lf.lfCharSet = DEFAULT_CHARSET;
    strcpy(lf.lfFaceName, "Lucida Console");
    font = CreateFontIndirectA(&lf);
    old = SelectObject(dc, font);
    GetTextFaceA(dc, sizeof(face), face);
    GetTextMetricsA(dc, &tm);
    GetTextExtentPoint32A(dc, "iiiiiiiiii", 10, &si);
    GetTextExtentPoint32A(dc, "WWWWWWWWWW", 10, &sw);
    /* TMPF_FIXED_PITCH set means variable pitch (the name is the wrong way round). */
    fixed = !(tm.tmPitchAndFamily & TMPF_FIXED_PITCH);
    same = si.cx == sw.cx;
    printf("face \"%s\", fixed pitch %d, width of 10 i %ld, of 10 W %ld\n", face, fixed, si.cx, sw.cx);
    SelectObject(dc, old);
    DeleteObject(font);
    DeleteDC(dc);
    printf("lucida-console: %s\n", fixed && same ? "ok" : "FAIL");
    return fixed && same ? 0 : 1;
}
