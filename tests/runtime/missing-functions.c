/* Functions games and launchers ask for (runtime patch 0065):
 *   - SetThreadIdealProcessorEx works for group 0 and says ERROR_INVALID_PARAMETER for others;
 *   - kernel32 has FindPackagesByPackageFamily, which finds no packages;
 *   - user32 has GetPointerDevice, which fails without crashing;
 *   - cfgmgr32 answers CM_DRP_ENUMERATOR_NAME from a device's instance id.
 *
 * Prints "missing-functions: ok ..." on success, or what failed. */

#include <windows.h>
#include <cfgmgr32.h>
#include <stdio.h>
#include <string.h>

typedef LONG (WINAPI *find_packages_fn)( const WCHAR *, UINT32, UINT32 *, WCHAR **, UINT32 *, WCHAR *, UINT32 * );
typedef BOOL (WINAPI *get_pointer_device_fn)( HANDLE, void * );

static int failures;

#define FAIL(...) do { printf( "missing-functions: " __VA_ARGS__ ); printf( "\n" ); failures++; } while (0)

static void test_ideal_processor( void )
{
    PROCESSOR_NUMBER ideal = { 0 }, previous;
    BOOL ret;

    ideal.Group = 0;
    ideal.Number = 0;
    memset( &previous, 0xcc, sizeof(previous) );
    ret = SetThreadIdealProcessorEx( GetCurrentThread(), &ideal, &previous );
    if (!ret) FAIL( "SetThreadIdealProcessorEx(group 0) failed, error %lu", GetLastError() );
    else if (previous.Group != 0 || previous.Number >= MAXIMUM_PROCESSORS)
        FAIL( "SetThreadIdealProcessorEx(group 0) gave previous group %u number %u", previous.Group, previous.Number );

    ret = SetThreadIdealProcessorEx( GetCurrentThread(), &ideal, NULL );
    if (!ret) FAIL( "SetThreadIdealProcessorEx(group 0, no previous) failed, error %lu", GetLastError() );

    ideal.Group = 1;
    SetLastError( 0xdeadbeef );
    ret = SetThreadIdealProcessorEx( GetCurrentThread(), &ideal, &previous );
    if (ret) FAIL( "SetThreadIdealProcessorEx(group 1) succeeded" );
    else if (GetLastError() != ERROR_INVALID_PARAMETER)
        FAIL( "SetThreadIdealProcessorEx(group 1) error %lu, expected %lu", GetLastError(), (unsigned long)ERROR_INVALID_PARAMETER );

    memset( &ideal, 0xcc, sizeof(ideal) );
    if (!GetThreadIdealProcessorEx( GetCurrentThread(), &ideal ))
        FAIL( "GetThreadIdealProcessorEx failed, error %lu", GetLastError() );
    else if (ideal.Group != 0)
        FAIL( "GetThreadIdealProcessorEx gave group %u", ideal.Group );
}

static void test_find_packages( void )
{
    find_packages_fn find = (find_packages_fn)GetProcAddress( GetModuleHandleW( L"kernel32.dll" ), "FindPackagesByPackageFamily" );
    UINT32 count = 5, len = 5;
    LONG ret;

    if (!find)
    {
        FAIL( "kernel32 has no FindPackagesByPackageFamily" );
        return;
    }
    ret = find( L"FineWine.Test_8wekyb3d8bbwe", 0x10 /* PACKAGE_FILTER_HEAD */, &count, NULL, &len, NULL, NULL );
    if (ret != ERROR_SUCCESS) FAIL( "FindPackagesByPackageFamily returned %ld", ret );
    else if (count || len) FAIL( "FindPackagesByPackageFamily gave count %u length %u", count, len );
}

static void test_pointer_device( void )
{
    get_pointer_device_fn get = (get_pointer_device_fn)GetProcAddress( LoadLibraryW( L"user32.dll" ), "GetPointerDevice" );
    static BYTE info[4096];

    if (!get)
    {
        FAIL( "user32 has no GetPointerDevice" );
        return;
    }
    if (get( (HANDLE)0x1234, info )) FAIL( "GetPointerDevice succeeded for a made-up device" );
}

/* The enumerator of each device in the list must be the first component of its instance id. */
static int test_enumerator_name( void )
{
    WCHAR *list, *id, name[MAX_DEVICE_ID_LEN], expect[MAX_DEVICE_ID_LEN], *slash;
    char nameA[MAX_DEVICE_ID_LEN];
    ULONG size = 0, len, type;
    DEVINST node;
    CONFIGRET cr;
    int checked = 0;

    if ((cr = CM_Get_Device_ID_List_SizeW( &size, NULL, CM_GETIDLIST_FILTER_NONE )) || !size)
    {
        FAIL( "CM_Get_Device_ID_List_Size returned %#lx, size %lu", cr, size );
        return 0;
    }
    list = HeapAlloc( GetProcessHeap(), 0, size * sizeof(WCHAR) );
    if ((cr = CM_Get_Device_ID_ListW( NULL, list, size, CM_GETIDLIST_FILTER_NONE )))
    {
        FAIL( "CM_Get_Device_ID_List returned %#lx", cr );
        HeapFree( GetProcessHeap(), 0, list );
        return 0;
    }

    for (id = list; *id && checked < 8; id += lstrlenW( id ) + 1)
    {
        if (CM_Locate_DevNodeW( &node, id, CM_LOCATE_DEVNODE_NORMAL )) continue;
        lstrcpynW( expect, id, MAX_DEVICE_ID_LEN );
        if (!(slash = wcschr( expect, '\\' ))) continue;
        *slash = 0;

        /* The size first, as EA SPORTS FC 27 asks. */
        len = 0;
        cr = CM_Get_DevNode_Registry_PropertyW( node, CM_DRP_ENUMERATOR_NAME, &type, NULL, &len, 0 );
        if (cr != CR_BUFFER_SMALL || len != (lstrlenW( expect ) + 1) * sizeof(WCHAR))
        {
            FAIL( "%ls: size query returned %#lx, length %lu", id, cr, len );
            continue;
        }

        len = sizeof(name);
        type = 0;
        cr = CM_Get_DevNode_Registry_PropertyW( node, CM_DRP_ENUMERATOR_NAME, &type, name, &len, 0 );
        if (cr || type != REG_SZ || !name[0] || lstrcmpiW( name, expect ))
        {
            FAIL( "%ls: CM_DRP_ENUMERATOR_NAME returned %#lx, type %lu, \"%ls\"", id, cr, type, cr ? L"" : name );
            continue;
        }

        len = sizeof(nameA);
        cr = CM_Get_DevNode_Registry_PropertyA( node, CM_DRP_ENUMERATOR_NAME, &type, nameA, &len, 0 );
        if (cr || type != REG_SZ || len != strlen( nameA ) + 1 || len != (ULONG)lstrlenW( expect ) + 1)
        {
            FAIL( "%ls: CM_DRP_ENUMERATOR_NAME (ANSI) returned %#lx, type %lu, length %lu", id, cr, type, len );
            continue;
        }
        checked++;
    }
    HeapFree( GetProcessHeap(), 0, list );
    if (!checked && !failures) FAIL( "no device to ask CM_DRP_ENUMERATOR_NAME of" );
    return checked;
}

int main( void )
{
    int devices;

    test_ideal_processor();
    test_find_packages();
    test_pointer_device();
    devices = test_enumerator_name();

    if (failures)
    {
        printf( "missing-functions: failed (%d)\n", failures );
        return 1;
    }
    printf( "missing-functions: ok (enumerator name of %d devices)\n", devices );
    return 0;
}
