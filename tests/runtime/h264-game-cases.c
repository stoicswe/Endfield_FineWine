/* Proton's H.264 decoder game cases (runtime patch 0121): with SteamGameId=4115450 (Phantom
 * Blade Zero) the decoder does not offer Direct3D 11 output; for other programs it does.
 * Prints "h264-cases: d3d11aware=<0|1>". */
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <mfapi.h>
#include <mftransform.h>
#include <wmcodecdsp.h>
#include <stdio.h>

DEFINE_GUID(CLSID_FW_MSH264DecoderMFT, 0x62ce7e72, 0x4c71, 0x4d20, 0xb1, 0x5d, 0x45, 0x28, 0x31, 0xa8, 0x7d, 0x9d);
DEFINE_GUID(FW_MF_SA_D3D11_AWARE, 0x206b4fc8, 0xfcf9, 0x4c51, 0xaf, 0xe3, 0x97, 0x64, 0x36, 0x9e, 0x33, 0xa0);

int main(void)
{
    IMFTransform *transform = NULL;
    IMFAttributes *attributes = NULL;
    UINT32 value = 2;
    HRESULT hr;

    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    MFStartup(MF_VERSION, MFSTARTUP_FULL);
    hr = CoCreateInstance(&CLSID_FW_MSH264DecoderMFT, NULL, CLSCTX_INPROC_SERVER, &IID_IMFTransform, (void **)&transform);
    if (FAILED(hr) || FAILED(hr = IMFTransform_GetAttributes(transform, &attributes)))
    {
        printf("h264-cases: FAILED (%#lx)\n", (unsigned long)hr);
        return 1;
    }
    if (FAILED(IMFAttributes_GetUINT32(attributes, &FW_MF_SA_D3D11_AWARE, &value))) value = 0;
    printf("h264-cases: d3d11aware=%u\n", value);
    IMFAttributes_Release(attributes);
    IMFTransform_Release(transform);
    return 0;
}
