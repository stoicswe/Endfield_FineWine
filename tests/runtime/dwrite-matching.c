/* IDWriteFontSet::GetMatchingFonts by family, weight, stretch and style (runtime patch 0066).
 * It returned E_NOTIMPL, and programs built on GPUI (Zed, the Swofty launcher) found none of
 * their fonts. Asks the system font set for Arial, or the family of its first font when there
 * is no Arial, at normal weight, and checks that the fonts it gets back are of that family and
 * that an exact match, when there is one, comes first. Then asks for bold and for italic and
 * checks that such a face comes first when the family has one.
 * Prints "dwrite-matching: ok ..." on success. */
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <dwrite_3.h>
#include <stdio.h>
#include <wchar.h>

#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))

static int failures;

static void failed(const char *what, HRESULT hr)
{
    printf("dwrite-matching: %s failed, 0x%08lx\n", what, (unsigned long)hr);
    failures++;
}

static BOOL has_name(IDWriteLocalizedStrings *names, const WCHAR *name)
{
    UINT32 i, count = IDWriteLocalizedStrings_GetCount(names);
    WCHAR buffer[256];

    for (i = 0; i < count; ++i)
    {
        if (FAILED(IDWriteLocalizedStrings_GetString(names, i, buffer, ARRAY_SIZE(buffer)))) continue;
        if (!_wcsicmp(buffer, name)) return TRUE;
    }
    return FALSE;
}

/* Whether a font of a set carries the family under one of the names it is matched on. */
static BOOL is_of_family(IDWriteFontSet *set, UINT32 index, const WCHAR *family)
{
    static const DWRITE_FONT_PROPERTY_ID ids[] =
    {
        DWRITE_FONT_PROPERTY_ID_WEIGHT_STRETCH_STYLE_FAMILY_NAME,
        DWRITE_FONT_PROPERTY_ID_TYPOGRAPHIC_FAMILY_NAME,
        DWRITE_FONT_PROPERTY_ID_WIN32_FAMILY_NAME,
    };
    IDWriteLocalizedStrings *names;
    BOOL exists, ret = FALSE;
    UINT32 i;

    for (i = 0; i < ARRAY_SIZE(ids) && !ret; ++i)
    {
        if (FAILED(IDWriteFontSet_GetPropertyValues(set, index, ids[i], &exists, &names)) || !exists) continue;
        ret = has_name(names, family);
        IDWriteLocalizedStrings_Release(names);
    }
    return ret;
}

/* The weight, stretch and style of one font of a set, with its simulations on top. */
static BOOL get_props(IDWriteFontSet *set, UINT32 index, DWRITE_FONT_WEIGHT *weight,
        DWRITE_FONT_STRETCH *stretch, DWRITE_FONT_STYLE *style)
{
    IDWriteFontFaceReference *ref;
    DWRITE_FONT_SIMULATIONS simulations;
    IDWriteFontFace3 *face;
    BOOL ret = FALSE;

    if (FAILED(IDWriteFontSet_GetFontFaceReference(set, index, &ref))) return FALSE;
    simulations = IDWriteFontFaceReference_GetSimulations(ref);
    if (SUCCEEDED(IDWriteFontFaceReference_CreateFontFace(ref, &face)))
    {
        *weight = IDWriteFontFace3_GetWeight(face);
        *stretch = IDWriteFontFace3_GetStretch(face);
        *style = IDWriteFontFace3_GetStyle(face);
        if (simulations & DWRITE_FONT_SIMULATIONS_BOLD) *weight = DWRITE_FONT_WEIGHT_BOLD;
        if (simulations & DWRITE_FONT_SIMULATIONS_OBLIQUE) *style = DWRITE_FONT_STYLE_OBLIQUE;
        IDWriteFontFace3_Release(face);
        ret = TRUE;
    }
    IDWriteFontFaceReference_Release(ref);
    return ret;
}

/* Asks for the family at one weight and style; checks that the first font has that weight
 * (bold) or style (italic) when the family has such a face of normal stretch. */
static void check_first(IDWriteFontSet *set, const WCHAR *family, DWRITE_FONT_WEIGHT want_weight,
        DWRITE_FONT_STYLE want_style, BOOL has_face, const char *what)
{
    DWRITE_FONT_WEIGHT weight;
    DWRITE_FONT_STRETCH stretch;
    DWRITE_FONT_STYLE style;
    IDWriteFontSet *matched;
    HRESULT hr;

    hr = IDWriteFontSet_GetMatchingFonts_(set, family, want_weight, DWRITE_FONT_STRETCH_NORMAL, want_style, &matched);
    if (FAILED(hr)) { failed(what, hr); return; }
    if (has_face)
    {
        if (!IDWriteFontSet_GetFontCount(matched) || !get_props(matched, 0, &weight, &stretch, &style))
        {
            printf("dwrite-matching: %s gave no first font\n", what);
            failures++;
        }
        else if (want_weight >= DWRITE_FONT_WEIGHT_SEMI_BOLD ? weight < DWRITE_FONT_WEIGHT_SEMI_BOLD
                : style == DWRITE_FONT_STYLE_NORMAL)
        {
            printf("dwrite-matching: %s put weight %d, style %d first\n", what, weight, style);
            failures++;
        }
    }
    IDWriteFontSet_Release(matched);
}

int main(void)
{
    IDWriteFactory3 *factory;
    IDWriteFontSet *set, *matched;
    IDWriteLocalizedStrings *names;
    WCHAR family[256] = L"Arial";
    DWRITE_FONT_WEIGHT weight;
    DWRITE_FONT_STRETCH stretch;
    DWRITE_FONT_STYLE style;
    UINT32 i, count, other = 0;
    BOOL exists, exact = FALSE, first_exact = FALSE, has_bold = FALSE, has_italic = FALSE;
    HRESULT hr;

    hr = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, &IID_IDWriteFactory3, (IUnknown **)&factory);
    if (FAILED(hr)) { failed("DWriteCreateFactory(IDWriteFactory3)", hr); return 1; }
    hr = IDWriteFactory3_GetSystemFontSet(factory, &set);
    if (FAILED(hr)) { failed("GetSystemFontSet", hr); return 1; }
    if (!IDWriteFontSet_GetFontCount(set)) { printf("dwrite-matching: the system font set is empty\n"); return 1; }

    hr = IDWriteFontSet_GetMatchingFonts_(set, family, DWRITE_FONT_WEIGHT_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL, DWRITE_FONT_STYLE_NORMAL, &matched);
    if (FAILED(hr)) { failed("GetMatchingFonts(Arial)", hr); return 1; }
    if (!IDWriteFontSet_GetFontCount(matched))
    {
        /* No Arial: the family of the set's first font. */
        IDWriteFontSet_Release(matched);
        hr = IDWriteFontSet_GetPropertyValues(set, 0, DWRITE_FONT_PROPERTY_ID_WIN32_FAMILY_NAME, &exists, &names);
        if (FAILED(hr) || !exists) { failed("GetPropertyValues(0, WIN32_FAMILY_NAME)", hr); return 1; }
        hr = IDWriteLocalizedStrings_GetString(names, 0, family, ARRAY_SIZE(family));
        IDWriteLocalizedStrings_Release(names);
        if (FAILED(hr)) { failed("GetString", hr); return 1; }
        hr = IDWriteFontSet_GetMatchingFonts_(set, family, DWRITE_FONT_WEIGHT_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL, DWRITE_FONT_STYLE_NORMAL, &matched);
        if (FAILED(hr)) { failed("GetMatchingFonts(first family)", hr); return 1; }
    }

    count = IDWriteFontSet_GetFontCount(matched);
    if (!count) { printf("dwrite-matching: no fonts for family %ls\n", family); return 1; }

    for (i = 0; i < count; ++i)
    {
        if (!is_of_family(matched, i, family)) other++;
        if (!get_props(matched, i, &weight, &stretch, &style)) continue;
        if (weight == DWRITE_FONT_WEIGHT_NORMAL && stretch == DWRITE_FONT_STRETCH_NORMAL
                && style == DWRITE_FONT_STYLE_NORMAL)
        {
            exact = TRUE;
            if (!i) first_exact = TRUE;
        }
        if (stretch == DWRITE_FONT_STRETCH_NORMAL && style == DWRITE_FONT_STYLE_NORMAL
                && weight >= DWRITE_FONT_WEIGHT_SEMI_BOLD)
            has_bold = TRUE;
        if (stretch == DWRITE_FONT_STRETCH_NORMAL && style != DWRITE_FONT_STYLE_NORMAL
                && weight == DWRITE_FONT_WEIGHT_NORMAL)
            has_italic = TRUE;
    }
    IDWriteFontSet_Release(matched);
    if (other) { printf("dwrite-matching: %u of %u fonts are not of family %ls\n", other, count, family); failures++; }
    if (exact && !first_exact) { printf("dwrite-matching: the normal face of %ls is not first\n", family); failures++; }

    /* The sorting: a bold face first when bold is asked for, an italic one for italic. */
    check_first(set, family, DWRITE_FONT_WEIGHT_BOLD, DWRITE_FONT_STYLE_NORMAL, has_bold, "GetMatchingFonts(bold)");
    check_first(set, family, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STYLE_ITALIC, has_italic, "GetMatchingFonts(italic)");

    /* No family is an error, and the call gives back no set. */
    matched = (IDWriteFontSet *)0xdeadbeef;
    hr = IDWriteFontSet_GetMatchingFonts_(set, NULL, DWRITE_FONT_WEIGHT_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL, DWRITE_FONT_STYLE_NORMAL, &matched);
    if (hr != E_INVALIDARG || matched) { printf("dwrite-matching: a NULL family gave 0x%08lx, %p\n", (unsigned long)hr, matched); failures++; }

    IDWriteFontSet_Release(set);
    IDWriteFactory3_Release(factory);

    if (failures) return 1;
    printf("dwrite-matching: ok, %u fonts of %ls, normal face first: %s, bold checked: %s, italic checked: %s\n",
            count, family, exact ? "yes" : "no exact match", has_bold ? "yes" : "no bold face",
            has_italic ? "yes" : "no italic face");
    return 0;
}
