/* CredEnumerateW finds a credential that only the prefix's registry holds (runtime patch 0064).
 *
 * Xbox sign-in (XAL, Forza Horizon 6) keeps its device key as a generic credential and looks it
 * up with CredEnumerateW("Xbl|DeviceKey*"). The Mac's keychain, which Wine asks too, has nothing
 * that matches, and that used to fail the whole call with ERROR_NOT_FOUND. A filter without a
 * '*' (an exact name) used to crash the keychain search in mountmgr.
 *
 * Prints "cred-enumerate: ok ..." on success, or what failed. */

#include <windows.h>
#include <wincred.h>
#include <stdio.h>

#define TARGET L"FineWineTest|DeviceKey"

static int find( const WCHAR *filter, DWORD *count_out )
{
    CREDENTIALW **creds;
    DWORD count = 0, i;
    int found = 0;

    if (!CredEnumerateW( filter, 0, &count, &creds ))
    {
        printf( "cred-enumerate: CredEnumerateW(%ls) failed, error %lu\n", filter ? filter : L"NULL", GetLastError() );
        return -1;
    }
    for (i = 0; i < count; i++)
        if (creds[i]->TargetName && !lstrcmpiW( creds[i]->TargetName, TARGET ) && creds[i]->Type == CRED_TYPE_GENERIC)
            found = 1;
    CredFree( creds );
    *count_out = count;
    return found;
}

int main( void )
{
    static const BYTE blob[] = { 1, 2, 3, 4, 5, 6, 7, 8 };
    CREDENTIALW cred = { 0 };
    DWORD filtered = 0, exact = 0, all = 0;
    int a, b, c, ok;

    cred.Type = CRED_TYPE_GENERIC;
    cred.TargetName = (WCHAR *)TARGET;
    cred.CredentialBlobSize = sizeof(blob);
    cred.CredentialBlob = (BYTE *)blob;
    cred.Persist = CRED_PERSIST_LOCAL_MACHINE;
    cred.UserName = (WCHAR *)L"finewine";

    if (!CredWriteW( &cred, 0 ))
    {
        printf( "cred-enumerate: CredWriteW failed, error %lu\n", GetLastError() );
        return 1;
    }

    a = find( L"FineWineTest|DeviceKey*", &filtered );
    b = find( NULL, &all );
    c = find( TARGET, &exact );

    if (!CredDeleteW( TARGET, CRED_TYPE_GENERIC, 0 ))
        printf( "cred-enumerate: CredDeleteW failed, error %lu\n", GetLastError() );

    ok = a == 1 && b == 1 && c == 1 && filtered == 1 && exact == 1;
    if (ok) printf( "cred-enumerate: ok (filter: %lu found, exact name: %lu found, no filter: found among %lu)\n", filtered, exact, all );
    else
    {
        if (a == 0) printf( "cred-enumerate: the filter did not find the credential\n" );
        else if (a == 1 && filtered != 1) printf( "cred-enumerate: the filter found %lu credentials, expected 1\n", filtered );
        if (b == 0) printf( "cred-enumerate: no filter did not find the credential\n" );
        if (c == 0) printf( "cred-enumerate: the exact name did not find the credential\n" );
        else if (c == 1 && exact != 1) printf( "cred-enumerate: the exact name found %lu credentials, expected 1\n", exact );
        printf( "cred-enumerate: failed\n" );
    }
    return ok ? 0 : 1;
}
