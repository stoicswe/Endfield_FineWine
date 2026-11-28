/* Conversions to 64bppRGBA in windowscodecs (runtime patch 0074).
 *
 * Black Ops III Mod Tools convert their TIFF textures to 64bppRGBA through WIC. This converts
 * a 32bppBGRA bitmap with WICConvertBitmapSource and with IWICFormatConverter, and a
 * 16bppGray bitmap, which must keep all 16 bits of gray (it used to go through 8 bits).
 * It also checks IWICFormatConverter_CanConvert: 8bppGray (sent through 32bppBGRA) must be
 * supported, and 32bppPRGBA, which 32bppBGRA cannot take in Wine, must not (Wine-specific;
 * before the patch CanConvert said yes and only CopyPixels failed).
 *
 * Prints "wic-64bpp: ok ..." on success, or what failed. */

#define COBJMACROS
#include <windows.h>
#include <wincodec.h>
#include <stdio.h>

static int failed;

static void check_pixels( const char *what, const USHORT *got, const USHORT *expect, UINT count )
{
    UINT i;

    for (i = 0; i < count; i++)
    {
        if (got[i] == expect[i]) continue;
        printf( "wic-64bpp: %s: value %u is %#x, expected %#x\n", what, i, got[i], expect[i] );
        failed = 1;
        return;
    }
}

static IWICBitmap *make_bitmap( IWICImagingFactory *factory, const GUID *format, UINT width,
                                UINT stride, BYTE *data )
{
    IWICBitmap *bitmap = NULL;
    HRESULT hr;

    hr = IWICImagingFactory_CreateBitmapFromMemory( factory, width, 1, format, stride, stride, data, &bitmap );
    if (FAILED(hr))
    {
        printf( "wic-64bpp: CreateBitmapFromMemory failed, hr %#lx\n", hr );
        failed = 1;
        return NULL;
    }
    return bitmap;
}

int main( void )
{
    /* B, G, R, A */
    static BYTE bgra[] = { 0x00, 0x80, 0xff, 0xff,  0x10, 0x20, 0x30, 0x40 };
    static const USHORT bgra_expect[] = { 0xffff, 0x8080, 0x0000, 0xffff,  0x3030, 0x2020, 0x1010, 0x4040 };
    static USHORT gray[] = { 0x0000, 0x1234, 0xfffe };
    static const USHORT gray_expect[] = { 0x0000, 0x0000, 0x0000, 0xffff,
                                          0x1234, 0x1234, 0x1234, 0xffff,
                                          0xfffe, 0xfffe, 0xfffe, 0xffff };
    IWICImagingFactory *factory;
    IWICFormatConverter *converter = NULL;
    IWICBitmapSource *source;
    IWICBitmap *bitmap;
    WICPixelFormatGUID format;
    WICRect rect;
    USHORT out[12];
    BOOL can;
    HRESULT hr;

    CoInitializeEx( NULL, COINIT_APARTMENTTHREADED );
    hr = CoCreateInstance( &CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER,
                           &IID_IWICImagingFactory, (void **)&factory );
    if (FAILED(hr))
    {
        printf( "wic-64bpp: cannot create the WIC factory, hr %#lx\n", hr );
        return 1;
    }

    /* 32bppBGRA through WICConvertBitmapSource */
    if ((bitmap = make_bitmap( factory, &GUID_WICPixelFormat32bppBGRA, 2, 8, bgra )))
    {
        hr = WICConvertBitmapSource( &GUID_WICPixelFormat64bppRGBA, (IWICBitmapSource *)bitmap, &source );
        if (FAILED(hr))
        {
            printf( "wic-64bpp: WICConvertBitmapSource 32bppBGRA failed, hr %#lx\n", hr );
            failed = 1;
        }
        else
        {
            IWICBitmapSource_GetPixelFormat( source, &format );
            if (!IsEqualGUID( &format, &GUID_WICPixelFormat64bppRGBA ))
            {
                printf( "wic-64bpp: WICConvertBitmapSource gave another format\n" );
                failed = 1;
            }
            rect.X = 0; rect.Y = 0; rect.Width = 2; rect.Height = 1;
            memset( out, 0xcc, sizeof(out) );
            hr = IWICBitmapSource_CopyPixels( source, &rect, 16, 16, (BYTE *)out );
            if (FAILED(hr))
            {
                printf( "wic-64bpp: CopyPixels 32bppBGRA failed, hr %#lx\n", hr );
                failed = 1;
            }
            else check_pixels( "WICConvertBitmapSource 32bppBGRA", out, bgra_expect, 8 );
            IWICBitmapSource_Release( source );
        }
        IWICBitmap_Release( bitmap );
    }

    /* 32bppBGRA through IWICFormatConverter */
    if ((bitmap = make_bitmap( factory, &GUID_WICPixelFormat32bppBGRA, 2, 8, bgra )))
    {
        hr = IWICImagingFactory_CreateFormatConverter( factory, &converter );
        if (SUCCEEDED(hr))
            hr = IWICFormatConverter_Initialize( converter, (IWICBitmapSource *)bitmap, &GUID_WICPixelFormat64bppRGBA,
                                                 WICBitmapDitherTypeNone, NULL, 0.0, WICBitmapPaletteTypeCustom );
        if (FAILED(hr))
        {
            printf( "wic-64bpp: IWICFormatConverter 32bppBGRA failed, hr %#lx\n", hr );
            failed = 1;
        }
        else
        {
            rect.X = 0; rect.Y = 0; rect.Width = 2; rect.Height = 1;
            memset( out, 0xcc, sizeof(out) );
            hr = IWICFormatConverter_CopyPixels( converter, &rect, 16, 16, (BYTE *)out );
            if (FAILED(hr))
            {
                printf( "wic-64bpp: IWICFormatConverter CopyPixels failed, hr %#lx\n", hr );
                failed = 1;
            }
            else check_pixels( "IWICFormatConverter 32bppBGRA", out, bgra_expect, 8 );
        }
        if (converter) IWICFormatConverter_Release( converter );
        IWICBitmap_Release( bitmap );
    }

    /* 16bppGray keeps 16 bits */
    if ((bitmap = make_bitmap( factory, &GUID_WICPixelFormat16bppGray, 3, 6, (BYTE *)gray )))
    {
        hr = WICConvertBitmapSource( &GUID_WICPixelFormat64bppRGBA, (IWICBitmapSource *)bitmap, &source );
        if (FAILED(hr))
        {
            printf( "wic-64bpp: WICConvertBitmapSource 16bppGray failed, hr %#lx\n", hr );
            failed = 1;
        }
        else
        {
            rect.X = 0; rect.Y = 0; rect.Width = 3; rect.Height = 1;
            memset( out, 0xcc, sizeof(out) );
            hr = IWICBitmapSource_CopyPixels( source, &rect, 24, 24, (BYTE *)out );
            if (FAILED(hr))
            {
                printf( "wic-64bpp: CopyPixels 16bppGray failed, hr %#lx\n", hr );
                failed = 1;
            }
            else check_pixels( "16bppGray", out, gray_expect, 12 );
            IWICBitmapSource_Release( source );
        }
        IWICBitmap_Release( bitmap );
    }

    /* CanConvert asks the 32bppBGRA conversion for formats it sends that way */
    converter = NULL;
    hr = IWICImagingFactory_CreateFormatConverter( factory, &converter );
    if (FAILED(hr))
    {
        printf( "wic-64bpp: CreateFormatConverter failed, hr %#lx\n", hr );
        failed = 1;
    }
    else
    {
        can = FALSE;
        hr = IWICFormatConverter_CanConvert( converter, &GUID_WICPixelFormat8bppGray,
                                             &GUID_WICPixelFormat64bppRGBA, &can );
        if (hr != S_OK || !can)
        {
            printf( "wic-64bpp: CanConvert 8bppGray gave hr %#lx, can %d, expected S_OK, TRUE\n", hr, can );
            failed = 1;
        }

        /* Wine-specific: 32bppBGRA cannot take 32bppPRGBA */
        can = TRUE;
        hr = IWICFormatConverter_CanConvert( converter, &GUID_WICPixelFormat32bppPRGBA,
                                             &GUID_WICPixelFormat64bppRGBA, &can );
        if (SUCCEEDED(hr) && can)
        {
            printf( "wic-64bpp: CanConvert 32bppPRGBA gave hr %#lx, can %d, expected unsupported\n", hr, can );
            failed = 1;
        }
        IWICFormatConverter_Release( converter );
    }

    IWICImagingFactory_Release( factory );
    CoUninitialize();
    if (failed) return 1;
    printf( "wic-64bpp: ok, 32bppBGRA (two ways) and 16bppGray convert to 64bppRGBA, CanConvert checks the 32bppBGRA path\n" );
    return 0;
}
