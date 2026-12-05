/* A builtin DLL loaded in place of a program's own copy, with a search limited to the DLL's
 * folder (LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR), finds its own imports in system32: Wine's
 * d3dcompiler_47 imports wined3d, which Microsoft's does not (Tom Clancy's The Division loads
 * its d3dcompiler_47 that way for Direct3D 12 and falls back to Direct3D 11 when it fails).
 *
 *   builtin-import-search <folder>   copies system32\d3dcompiler_47.dll into <folder> and
 *                                     loads it from there: prints
 *                                     "builtin-import-search: loaded=1 compile=1"
 */
#include <windows.h>
#include <stdio.h>

typedef HRESULT (WINAPI *D3DCOMPILE)(const void *, SIZE_T, const char *, const void *, void *,
                                     const char *, const char *, UINT, UINT, void **, void **);

int main(int argc, char **argv)
{
    char system[MAX_PATH], from[MAX_PATH], to[MAX_PATH];
    static const char shader[] = "float4 main() : SV_Target { return 1; }";
    void *blob = NULL, *errors = NULL;
    D3DCOMPILE compile;
    HMODULE module;
    int compiled = 0;

    if (argc < 2) return 1;
    if (GetModuleHandleA("wined3d.dll")) { printf("builtin-import-search: wined3d already loaded\n"); return 1; }
    GetSystemDirectoryA(system, sizeof(system));
    snprintf(from, sizeof(from), "%s\\d3dcompiler_47.dll", system);
    snprintf(to, sizeof(to), "%s\\d3dcompiler_47.dll", argv[1]);
    CreateDirectoryA(argv[1], NULL);
    CopyFileA(from, to, FALSE);

    module = LoadLibraryExA(to, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR);
    if (module && (compile = (D3DCOMPILE)GetProcAddress(module, "D3DCompile")))
        compiled = compile(shader, sizeof(shader) - 1, NULL, NULL, NULL, "main", "ps_4_0", 0, 0, &blob, &errors) == S_OK;
    printf("builtin-import-search: loaded=%d compile=%d\n", module != NULL, compiled);
    fflush(stdout);
    return 0;
}
