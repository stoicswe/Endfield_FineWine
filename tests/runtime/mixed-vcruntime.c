/* Issue 167: loading Wine's ARM64EC msvcp140 in an x64 process can jump to
 * msvcp140+0 if its memcpy comes from Microsoft's vcruntime140. See doc 61.
 * Let msvcp140 pull in its own dependency; don't load vcruntime140 ourselves. */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <wchar.h>

#ifndef __x86_64__
#error This probe must be built for x64
#endif

/* Same in-memory signature Wine's loader uses in build_module. */
static int builtin(HMODULE module)
{
    const IMAGE_DOS_HEADER *dos = (const IMAGE_DOS_HEADER *)module;
    return !memcmp(dos + 1, "Wine builtin DLL", sizeof("Wine builtin DLL"));
}

int main(void)
{
    HMODULE cpp = LoadLibraryA("msvcp140.dll"), vc;
    WCHAR path[MAX_PATH];
    DWORD len;
    /* Wine's std::_Yarn<char> constructor copies a runtime-sized string with
     * memcpy, so the test still exercises the import if DLL startup changes. */
    typedef struct { char *str; char empty; } yarn;
    yarn *(__cdecl *construct)(yarn *, const char *);
    void (__cdecl *destroy)(yarn *);
    static const char text[] = "a string copied by msvcp140 through vcruntime140";
    yarn copy;
    int ok;

    if (!cpp)
    {
        fprintf(stderr, "LoadLibrary(msvcp140.dll) failed: %lu\n", GetLastError());
        return 1;
    }
    vc = GetModuleHandleA("vcruntime140.dll");
    if (!builtin(cpp) || !vc || builtin(vc))
    {
        fprintf(stderr, "expected builtin msvcp140 and native vcruntime140, got %s and %s\n",
                builtin(cpp) ? "builtin" : "native", !vc ? "missing" : builtin(vc) ? "builtin" : "native");
        return 1;
    }
    len = GetModuleFileNameW(vc, path, MAX_PATH);
    if (!len || len >= MAX_PATH || _wcsicmp(path, L"C:\\windows\\system32\\vcruntime140.dll"))
    {
        fprintf(stderr, "did not load the staged vcruntime140 from system32\n");
        return 1;
    }
    construct = (void *)GetProcAddress(cpp, "??0?$_Yarn@D@std@@QEAA@PEBD@Z");
    destroy = (void *)GetProcAddress(cpp, "??1?$_Yarn@D@std@@QEAA@XZ");
    if (!construct || !destroy)
    {
        fprintf(stderr, "missing msvcp140 _Yarn<char> exports\n");
        return 1;
    }
    construct(&copy, text);
    ok = copy.str && copy.str != text && !strcmp(copy.str, text);
    destroy(&copy);
    if (!ok)
    {
        fprintf(stderr, "msvcp140 string copy failed\n");
        return 1;
    }
    puts("mixed-vcruntime: ok");
    return 0;
}
