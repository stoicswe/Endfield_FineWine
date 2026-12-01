/* wintrust-finewine-nvngx.c: proves that runtime patch 0099 (the "Let Streamline load FineWine's
 * DLSS" prefix setting) is as narrow as it claims. It checks a file the way NVIDIA's Streamline
 * NGX loader does: CryptQueryObject(CERT_QUERY_OBJECT_FILE, CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_
 * EMBED, CERT_QUERY_FORMAT_FLAG_BINARY) must find an embedded signature, then WinVerifyTrust
 * (WINTRUST_ACTION_GENERIC_VERIFY_V2, no UI, no revocation) must accept the file. No GPU work.
 *
 * scripts/build-dxmt.sh signs FineWine's nvngx.dll (a Wine built-in) with a throwaway key.
 * Patch 0099 shows that signature only for the file opened as C:\windows\system32\nvngx.dll and
 * only when the prefix set FINEWINE_TRUST_FINEWINE_NVNGX=1; otherwise a Wine built-in's signature
 * is treated as absent. Files that are not Wine built-ins are never touched. This program reads
 * the variable and sets its expectations from it, so it is run twice: once with the variable
 * unset and once with it "1".
 *
 *   argv[1]  work directory the program may write into (a throwaway folder, as a Windows path)
 *
 * Cases (the system file must be the signed shim; the program says "skipped" if it is unsigned):
 *   1. C:\windows\system32\nvngx.dll                        -> signature found and trusted only
 *                                                              when opted in
 *   2. the same bytes copied to another path                 -> no signature (path gate)
 *   3. a handle to that copy passed with the system path     -> no signature (the handle, not the
 *      string, decides)
 *   4. the shim with one code byte changed, at system32      -> opted in: signature found but the
 *                                                              digest fails; else no signature
 *   5. the shim with its built-in marker removed, elsewhere  -> not a built-in, so untouched:
 *                                                              signature found in both runs, and
 *                                                              the digest fails (bytes changed)
 * Prints "wintrust-finewine-nvngx: ok" when every case matched. */
#include <windows.h>
#include <wincrypt.h>
#include <wintrust.h>
#include <softpub.h>
#include <imagehlp.h>
#include <stdio.h>
#include <string.h>

static int failed;

static BOOL query_embedded(const WCHAR *path)
{
    DWORD encoding = 0, content = 0, format = 0;
    HCERTSTORE store = NULL;
    HCRYPTMSG msg = NULL;
    BOOL ret = CryptQueryObject(CERT_QUERY_OBJECT_FILE, path, CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED,
                                CERT_QUERY_FORMAT_FLAG_BINARY, 0, &encoding, &content, &format,
                                &store, &msg, NULL);
    if (store) CertCloseStore(store, 0);
    if (msg) CryptMsgClose(msg);
    return ret;
}

static LONG verify(const WCHAR *path, HANDLE handle)
{
    WINTRUST_FILE_INFO file = { sizeof(file), path, handle };
    WINTRUST_DATA wd = { sizeof(wd) };
    GUID action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    LONG trust;
    wd.dwUIChoice = WTD_UI_NONE;
    wd.fdwRevocationChecks = WTD_REVOKE_NONE;
    wd.dwUnionChoice = WTD_CHOICE_FILE;
    wd.pFile = &file;
    wd.dwStateAction = WTD_STATEACTION_VERIFY;
    trust = WinVerifyTrust(NULL, &action, &wd);
    wd.dwStateAction = WTD_STATEACTION_CLOSE;
    WinVerifyTrust(NULL, &action, &wd);
    return trust;
}

/* want_found: CryptQueryObject finds a signature; want_trust: WinVerifyTrust's exact result. */
static void check(const char *what, const WCHAR *path, HANDLE handle, BOOL want_found, LONG want_trust)
{
    BOOL found = handle ? want_found : query_embedded(path);
    LONG trust = verify(path, handle);
    int ok = (found == want_found && trust == want_trust);
    printf("%s %-46s signature %-9s WinVerifyTrust 0x%08lx (wanted %s, 0x%08lx)\n",
           ok ? "ok  " : "FAIL", what, found ? "found" : "not found", (unsigned long)trust,
           want_found ? "found" : "not found", (unsigned long)want_trust);
    if (!ok) failed = 1;
}

/* Copy a file and change one byte at `offset` (0 = no change). */
static int copy_file(const WCHAR *from, const WCHAR *to, DWORD offset, BYTE value)
{
    HANDLE out;
    DWORD put = 0;
    if (!CopyFileW(from, to, FALSE)) return 0;
    if (!offset) return 1;
    out = CreateFileW(to, GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    if (out == INVALID_HANDLE_VALUE) return 0;
    SetFilePointer(out, offset, NULL, FILE_BEGIN);
    WriteFile(out, &value, 1, &put, NULL);
    CloseHandle(out);
    return put == 1;
}

static BOOL has_embedded_certificate(const WCHAR *path)
{
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    DWORD count = 0;
    BOOL ret;
    if (h == INVALID_HANDLE_VALUE) return FALSE;
    ret = ImageEnumerateCertificates(h, CERT_SECTION_TYPE_ANY, &count, NULL, 0) && count > 0;
    CloseHandle(h);
    return ret;
}

int main(int argc, char **argv)
{
    const WCHAR *system_nvngx = L"C:\\windows\\system32\\nvngx.dll";
    WCHAR work[MAX_PATH], copy[MAX_PATH], backup[MAX_PATH], stripped[MAX_PATH], env[8];
    int opted_in = (GetEnvironmentVariableW(L"FINEWINE_TRUST_FINEWINE_NVNGX", env, 8) == 1 && env[0] == '1');
    HANDLE h;

    if (argc < 2) { printf("usage: wintrust-finewine-nvngx <workdir>\n"); return 2; }
    MultiByteToWideChar(CP_UTF8, 0, argv[1], -1, work, MAX_PATH);
    printf("info FINEWINE_TRUST_FINEWINE_NVNGX = %s\n", opted_in ? "1" : "(unset)");
    if (GetFileAttributesW(system_nvngx) == INVALID_FILE_ATTRIBUTES)
    { printf("wintrust-finewine-nvngx: no %ls (place the shim there first)\n", system_nvngx); return 1; }
    if (!has_embedded_certificate(system_nvngx))
    { printf("wintrust-finewine-nvngx: skipped (this nvngx.dll is not signed; scripts/build-dxmt.sh install signs it)\n"); return 0; }

    /* 1: the one allowed file. */
    check("system32\\nvngx.dll", system_nvngx, NULL, opted_in, opted_in ? 0 : TRUST_E_NOSIGNATURE);

    /* 2: the same bytes at another path. */
    lstrcpyW(copy, work); lstrcatW(copy, L"\\nvngx.dll");
    if (copy_file(system_nvngx, copy, 0, 0))
        check("the same file at another path", copy, NULL, FALSE, TRUST_E_NOSIGNATURE);
    else { printf("FAIL could not copy nvngx for the path case\n"); failed = 1; }

    /* 3: a handle to the copy, with the system path given beside it. */
    h = CreateFileW(copy, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (h != INVALID_HANDLE_VALUE)
    {
        check("handle to the copy + system32 path string", system_nvngx, h, FALSE, TRUST_E_NOSIGNATURE);
        CloseHandle(h);
    }
    else { printf("FAIL could not open the copy\n"); failed = 1; }

    /* 4: a changed shim at the system path (one byte in the first section's data, well past the
     * headers; the built-in marker stays). Back up the real shim and restore it afterwards. */
    lstrcpyW(backup, work); lstrcatW(backup, L"\\nvngx-real.dll");
    if (CopyFileW(system_nvngx, backup, FALSE) && copy_file(backup, system_nvngx, 0x2000, 0xcc))
    {
        check("changed shim at system32\\nvngx.dll", system_nvngx, NULL, opted_in,
              opted_in ? TRUST_E_BAD_DIGEST : TRUST_E_NOSIGNATURE);
        CopyFileW(backup, system_nvngx, FALSE);
    }
    else { printf("FAIL could not set up the changed-file case\n"); failed = 1; }

    /* 5: not a Wine built-in any more (marker at 0x40 broken): untouched by the patch. */
    lstrcpyW(stripped, work); lstrcatW(stripped, L"\\notbuiltin.dll");
    if (copy_file(backup, stripped, 0x40, 'X'))
        check("signed non-built-in elsewhere (untouched)", stripped, NULL, TRUE, TRUST_E_BAD_DIGEST);
    else { printf("FAIL could not set up the non-built-in case\n"); failed = 1; }

    DeleteFileW(copy); DeleteFileW(backup); DeleteFileW(stripped);
    printf("wintrust-finewine-nvngx: %s\n", failed ? "failed" : "ok");
    return failed;
}
