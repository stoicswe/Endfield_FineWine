/* FineWine hang snapshot: where are the threads of a frozen Windows program?
 *
 * macOS's `sample` sees an x64 program under FEX only as generated ARM64 code it cannot name.
 * This program asks Wine instead: it stops each thread of the program for a moment
 * (SuspendThread), reads its x64 registers (GetThreadContext) and the top of its stack, starts it
 * again, and names what it found by the modules loaded in the program. It does that several
 * times. A waiting thread is stopped inside a system call (ntdll/win32u) with the same registers
 * every time; a thread that is running (spinning in a loop) is stopped outside them, or its
 * registers change between samples. Wine on macOS cannot report another process's per-thread
 * processor time, so this is how busy threads are told apart.
 *
 * For each thread it prints the instruction pointer as module+offset (and the nearest export
 * name, when the module has one), and the return addresses found on its stack: words on the
 * stack that point just after a call instruction in a loaded module. That is a scan, not an
 * unwind, so an old return address left on the stack can show up too; the call check keeps
 * most of the noise out.
 *
 * For threads that look busy it adds every distinct stack seen and, for each sample, the
 * registers, the top of the stack (where a loop's local variables are) and the memory each
 * register points to, all read while the thread was stopped. Comparing the samples shows which
 * values a loop changes and which stay put. It also writes out the whole code of the functions
 * the busy threads were in, and of the functions that called them, found through the module's
 * unwind table (.pdata), so a loop and its exit can be disassembled afterwards (llvm-objdump
 * --triple=x86_64 on the hex). Without an unwind entry it writes 4 KB around the address.
 *
 * Version 3 adds what a loop over floating-point values needs: the SSE registers (xmm0-15) and
 * MXCSR of each sample (rounding, flush-to-zero, denormals-are-zero), the functions those
 * functions call directly (call rel32; one more level for small ones, such as getters), and for
 * every function written out the data its code refers to by address (rip-relative loads:
 * pointers, float constants, flags), read after sampling. It also takes requests:
 *
 *   --code SPEC        write out the function at SPEC too (and what it calls)
 *   --mem SPEC[:LEN]   read LEN bytes (default 64, at most 4096) at SPEC right after each sample
 *
 * SPEC is module+0xOFFSET, module!export, or 0xADDRESS, followed by any number of ",OFF": each
 * one reads the pointer at the address so far and adds OFF to it (OFF may be negative). So
 * "Game.exe+0x5410850,0xb8,0x10:32" reads the pointer at Game.exe+0x5410850, then the pointer
 * at that+0xb8, and shows 32 bytes at that+0x10. Both options can be given several times.
 *
 * Run it in the same prefix, with the same runtime and sync mode as the frozen program
 * (scripts/capture-hang.sh does that):
 *
 *   finewine-hang-snapshot.exe [--samples N] [--interval MS] [--stack BYTES] [--out FILE]
 *                              [--code SPEC]... [--mem SPEC[:LEN]]... <pid | name.exe | --busiest>
 *
 * A name picks the running process with that file name and the most threads; --busiest picks
 * the process with the most threads that is not one of Wine's own.
 * Build: x86_64-w64-mingw32-clang -O2 -municode -o finewine-hang-snapshot.exe hang-snapshot.c */
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define VERSION "3"
#define MAX_SAMPLES 200
#define MAX_FRAMES 48
#define CODE_BEFORE 96
#define CODE_AFTER 160
#define LOCALS_BYTES 1024    /* stack from rsp kept per sample */
#define POINTED_BYTES 256    /* memory kept per register that points somewhere */
#define REGISTER_COUNT 15    /* the general registers other than rsp */
#define FUNCTION_LIMIT 0x8000 /* most code written out for one function */
#define CALLEE_LIMIT 0x1000  /* most code written out for a function found as a callee */
#define LEAF_LIMIT 0x400     /* a callee without unwind entry: at most this much from its start */
#define SMALL_FUNCTION 0x300 /* callees this small have their own callees written out too */
#define MAX_FUNCTIONS 256    /* worst case about 2.5 MB of report; Collect Logs keeps 32 MB per file */
#define MAX_DATA_REFS 48     /* data references listed per function */
#define DATA_POINTED 128     /* bytes shown where a pointer loaded by the code points */
#define MAX_REQUESTS 16
#define MEM_DEFAULT 64
#define MEM_LIMIT 4096

struct module
{
    ULONG_PTR base, size;
    char name[MAX_PATH];  /* file name, UTF-8 */
    char path[MAX_PATH * 3];
    /* exports, read when first needed */
    BOOL exports_read;
    DWORD export_count;
    DWORD *export_rvas;
    char **export_names;
    /* unwind table (.pdata), read when first needed */
    BOOL pdata_read;
    DWORD function_count;
    RUNTIME_FUNCTION *functions;
};

struct sample
{
    BOOL ok;
    DWORD error;
    CONTEXT ctx;
    int frame_count;
    ULONG_PTR frames[MAX_FRAMES];
    BYTE code[CODE_BEFORE + CODE_AFTER];
    SIZE_T code_valid_from, code_valid_to; /* byte range of code[] that could be read */
    BYTE locals[LOCALS_BYTES];             /* the stack from rsp */
    SIZE_T locals_len;
    BYTE pointed[REGISTER_COUNT][POINTED_BYTES]; /* memory at each register, if readable */
    SIZE_T pointed_len[REGISTER_COUNT];
};

static const char *register_names[REGISTER_COUNT] =
    { "rax", "rbx", "rcx", "rdx", "rsi", "rdi", "rbp", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15" };

static ULONG_PTR register_value( const CONTEXT *c, int i )
{
    const DWORD64 values[REGISTER_COUNT] = { c->Rax, c->Rbx, c->Rcx, c->Rdx, c->Rsi, c->Rdi, c->Rbp, c->R8,
                                             c->R9, c->R10, c->R11, c->R12, c->R13, c->R14, c->R15 };
    return values[i];
}

struct thread
{
    DWORD tid;
    char name[256];
    HANDLE handle;
    BOOL stuck;      /* SuspendThread/GetThreadContext did not come back */
    BOOL gone;
    struct sample *samples;
};

static HANDLE process;
static struct module *modules;
static int module_count;
static struct thread *threads;
static int thread_count;
static SIZE_T stack_bytes = 16384;

/* ------------------------------------------------------------------ helpers */

static void to_utf8( const WCHAR *src, char *dst, int size )
{
    if (!WideCharToMultiByte( CP_UTF8, 0, src, -1, dst, size, NULL, NULL )) dst[0] = 0;
}

static SIZE_T read_memory( ULONG_PTR addr, void *buf, SIZE_T size )
{
    SIZE_T done = 0, got;
    /* page by page, so that an unreadable page only cuts off the rest */
    while (done < size)
    {
        SIZE_T chunk = 0x1000 - ((addr + done) & 0xfff);
        if (chunk > size - done) chunk = size - done;
        if (!ReadProcessMemory( process, (void *)(addr + done), (char *)buf + done, chunk, &got ) || !got) break;
        done += got;
    }
    return done;
}

static struct module *find_module( ULONG_PTR addr )
{
    for (int i = 0; i < module_count; i++)
        if (addr >= modules[i].base && addr < modules[i].base + modules[i].size) return &modules[i];
    return NULL;
}

static void read_exports( struct module *mod )
{
    IMAGE_DOS_HEADER dos;
    IMAGE_NT_HEADERS64 nt;
    IMAGE_EXPORT_DIRECTORY dir;
    DWORD *names = NULL, dir_rva, dir_size;
    WORD *ordinals = NULL;

    mod->exports_read = TRUE;
    if (read_memory( mod->base, &dos, sizeof(dos) ) != sizeof(dos) || dos.e_magic != IMAGE_DOS_SIGNATURE) return;
    if (read_memory( mod->base + dos.e_lfanew, &nt, sizeof(nt) ) != sizeof(nt) || nt.Signature != IMAGE_NT_SIGNATURE) return;
    if (nt.OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) return;
    if (nt.OptionalHeader.NumberOfRvaAndSizes <= IMAGE_DIRECTORY_ENTRY_EXPORT) return;
    dir_rva = nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT].VirtualAddress;
    dir_size = nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXPORT].Size;
    if (!dir_rva || !dir_size) return;
    if (read_memory( mod->base + dir_rva, &dir, sizeof(dir) ) != sizeof(dir)) return;
    if (!dir.NumberOfNames || dir.NumberOfNames > 200000 || dir.NumberOfFunctions > 200000) return;

    names = malloc( dir.NumberOfNames * sizeof(DWORD) );
    ordinals = malloc( dir.NumberOfNames * sizeof(WORD) );
    DWORD *functions = malloc( dir.NumberOfFunctions * sizeof(DWORD) );
    mod->export_rvas = malloc( dir.NumberOfNames * sizeof(DWORD) );
    mod->export_names = calloc( dir.NumberOfNames, sizeof(char *) );
    if (read_memory( mod->base + dir.AddressOfNames, names, dir.NumberOfNames * sizeof(DWORD) ) != dir.NumberOfNames * sizeof(DWORD) ||
        read_memory( mod->base + dir.AddressOfNameOrdinals, ordinals, dir.NumberOfNames * sizeof(WORD) ) != dir.NumberOfNames * sizeof(WORD) ||
        read_memory( mod->base + dir.AddressOfFunctions, functions, dir.NumberOfFunctions * sizeof(DWORD) ) != dir.NumberOfFunctions * sizeof(DWORD))
        goto done;

    for (DWORD i = 0; i < dir.NumberOfNames; i++)
    {
        char name[128];
        DWORD rva;
        SIZE_T got;
        if (ordinals[i] >= dir.NumberOfFunctions) continue;
        rva = functions[ordinals[i]];
        if (rva >= dir_rva && rva < dir_rva + dir_size) continue; /* forwarded */
        got = read_memory( mod->base + names[i], name, sizeof(name) - 1 );
        name[got] = 0;
        if (!name[0]) continue;
        mod->export_rvas[mod->export_count] = rva;
        mod->export_names[mod->export_count] = _strdup( name );
        mod->export_count++;
    }
done:
    free( names );
    free( ordinals );
    free( functions );
}

/* "module+0xoffset (Export+0xoff)" or "0xaddress (region info)" */
static const char *describe( ULONG_PTR addr, char *buf, size_t size )
{
    struct module *mod = find_module( addr );
    if (mod)
    {
        ULONG_PTR off = addr - mod->base, best = 0;
        const char *best_name = NULL;
        int n;
        if (!mod->exports_read) read_exports( mod );
        for (DWORD i = 0; i < mod->export_count; i++)
            if (mod->export_rvas[i] <= off && mod->export_rvas[i] >= best)
            {
                best = mod->export_rvas[i];
                best_name = mod->export_names[i];
            }
        n = snprintf( buf, size, "%s+0x%llx", mod->name, (unsigned long long)off );
        /* an export far before the address is probably not the function it is in */
        if (best_name && off - best < 0x4000 && n > 0 && (size_t)n < size)
            snprintf( buf + n, size - n, off - best < 0x200 ? " (%s+0x%llx)" : " (nearest export before it: %s+0x%llx)",
                      best_name, (unsigned long long)(off - best) );
        return buf;
    }
    else
    {
        MEMORY_BASIC_INFORMATION info;
        const char *kind = "not mapped";
        if (VirtualQueryEx( process, (void *)addr, &info, sizeof(info) ) && info.State == MEM_COMMIT)
        {
            DWORD p = info.Protect & 0xff;
            kind = (p == PAGE_EXECUTE || p == PAGE_EXECUTE_READ || p == PAGE_EXECUTE_READWRITE || p == PAGE_EXECUTE_WRITECOPY)
                   ? "executable memory outside modules" : "data memory";
            snprintf( buf, size, "0x%llx (%s, region 0x%llx)", (unsigned long long)addr, kind,
                      (unsigned long long)(ULONG_PTR)info.AllocationBase );
        }
        else snprintf( buf, size, "0x%llx (%s)", (unsigned long long)addr, kind );
        return buf;
    }
}

static BOOL is_code_address( ULONG_PTR addr )
{
    MEMORY_BASIC_INFORMATION info;
    DWORD p;
    if (addr < 0x10000) return FALSE;
    if (!find_module( addr )) return FALSE; /* module code only: anything else is mostly noise */
    if (!VirtualQueryEx( process, (void *)addr, &info, sizeof(info) ) || info.State != MEM_COMMIT) return FALSE;
    p = info.Protect & 0xff;
    return p == PAGE_EXECUTE || p == PAGE_EXECUTE_READ || p == PAGE_EXECUTE_READWRITE || p == PAGE_EXECUTE_WRITECOPY;
}

/* Length of the ModRM operand bytes after an FF opcode, starting at the ModRM byte. */
static int modrm_length( const BYTE *p )
{
    BYTE m = p[0], mod = m >> 6, rm = m & 7;
    int len = 1;
    if (mod == 3) return len;
    if (rm == 4) len++;                              /* SIB */
    if (mod == 0) { if (rm == 5) len += 4; else if (rm == 4 && (p[1] & 7) == 5) len += 4; }
    else if (mod == 1) len += 1;
    else len += 4;
    return len;
}

/* Does a call instruction end exactly at ret? */
static BOOL follows_call( ULONG_PTR ret )
{
    BYTE b[8];
    if (read_memory( ret - 8, b, 8 ) != 8) return FALSE;
    /* b[8 - k] is the byte k before ret */
    if (b[3] == 0xe8) return TRUE;                   /* call rel32 */
    for (int k = 2; k <= 8; k++)
    {
        const BYTE *p = b + 8 - k;
        if (p[0] == 0xff && ((p[1] >> 3) & 7) == 2 && 1 + modrm_length( p + 1 ) == k) return TRUE;
        if (k >= 3 && (p[0] & 0xf0) == 0x40 && p[1] == 0xff && ((p[2] >> 3) & 7) == 2 &&
            2 + modrm_length( p + 2 ) == k) return TRUE;
    }
    return FALSE;
}

/* The module's unwind table: one entry per function (or piece of one), sorted by address. */
static void read_pdata( struct module *mod )
{
    IMAGE_DOS_HEADER dos;
    IMAGE_NT_HEADERS64 nt;
    DWORD rva, size;

    mod->pdata_read = TRUE;
    if (read_memory( mod->base, &dos, sizeof(dos) ) != sizeof(dos) || dos.e_magic != IMAGE_DOS_SIGNATURE) return;
    if (read_memory( mod->base + dos.e_lfanew, &nt, sizeof(nt) ) != sizeof(nt) || nt.Signature != IMAGE_NT_SIGNATURE) return;
    if (nt.OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) return;
    if (nt.OptionalHeader.NumberOfRvaAndSizes <= IMAGE_DIRECTORY_ENTRY_EXCEPTION) return;
    rva = nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXCEPTION].VirtualAddress;
    size = nt.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXCEPTION].Size;
    if (!rva || size < sizeof(RUNTIME_FUNCTION) || size > 64 << 20) return;
    mod->functions = malloc( size );
    if (read_memory( mod->base + rva, mod->functions, size ) != size)
    {
        free( mod->functions );
        mod->functions = NULL;
        return;
    }
    mod->function_count = size / sizeof(RUNTIME_FUNCTION);
}

/* The unwind entry of the code at addr, or NULL. A piece of a function (chained unwind info)
 * is followed back to the function's first entry, which has the function's start. */
static const RUNTIME_FUNCTION *find_function( struct module *mod, ULONG_PTR addr, DWORD *piece_end )
{
    DWORD off = (DWORD)(addr - mod->base), lo = 0, hi;
    const RUNTIME_FUNCTION *found = NULL;

    if (!mod->pdata_read) read_pdata( mod );
    hi = mod->function_count;
    while (lo < hi)
    {
        DWORD mid = (lo + hi) / 2;
        const RUNTIME_FUNCTION *f = &mod->functions[mid];
        if (off < f->BeginAddress) hi = mid;
        else if (off >= f->EndAddress) lo = mid + 1;
        else { found = f; break; }
    }
    if (!found) return NULL;
    if (piece_end) *piece_end = found->EndAddress;
    for (int depth = 0; depth < 8; depth++)
    {
        BYTE head[4];
        ULONG_PTR info = mod->base + (found->UnwindData & ~1u);
        RUNTIME_FUNCTION parent;
        DWORD lo2 = 0, hi2 = mod->function_count;
        if (read_memory( info, head, 4 ) != 4 || !((head[0] >> 3) & UNW_FLAG_CHAININFO)) break;
        if (read_memory( info + 4 + ((head[2] + 1) & ~1) * 2, &parent, sizeof(parent) ) != sizeof(parent)) break;
        /* the entry of the parent piece, from the table, so the loop can go on from it */
        found = NULL;
        while (lo2 < hi2)
        {
            DWORD mid = (lo2 + hi2) / 2;
            const RUNTIME_FUNCTION *f = &mod->functions[mid];
            if (parent.BeginAddress < f->BeginAddress) hi2 = mid;
            else if (parent.BeginAddress >= f->EndAddress) lo2 = mid + 1;
            else { found = f; break; }
        }
        if (!found) return NULL;
    }
    return found;
}

/* ------------------------------------------------------------------ taking a snapshot */

struct job
{
    struct thread *thread;
    struct sample *sample;
    HANDLE done;
};

static DWORD WINAPI snapshot_thread( void *arg )
{
    struct job *job = arg;
    struct sample *s = job->sample;
    HANDLE h = job->thread->handle;
    BYTE *stack;
    SIZE_T got;

    memset( s, 0, sizeof(*s) );
    if (SuspendThread( h ) == (DWORD)-1)
    {
        s->error = GetLastError();
        SetEvent( job->done );
        return 0;
    }
    s->ctx.ContextFlags = CONTEXT_FULL;
    if (!GetThreadContext( h, &s->ctx ))
    {
        s->error = GetLastError();
        ResumeThread( h );
        SetEvent( job->done );
        return 0;
    }

    /* code around the instruction pointer */
    {
        ULONG_PTR start = s->ctx.Rip - CODE_BEFORE;
        SIZE_T i, first = (SIZE_T)-1, last = 0;
        for (i = 0; i < sizeof(s->code); i += 16)
        {
            if (read_memory( start + i, s->code + i, 16 ) == 16)
            {
                if (first == (SIZE_T)-1) first = i;
                last = i + 16;
            }
        }
        s->code_valid_from = first == (SIZE_T)-1 ? 0 : first;
        s->code_valid_to = last;
    }

    /* memory the registers point to, as it was at this moment */
    for (int r = 0; r < REGISTER_COUNT; r++)
    {
        ULONG_PTR v = register_value( &s->ctx, r );
        if (v >= 0x10000 && v < 0x800000000000ull)
            s->pointed_len[r] = read_memory( v, s->pointed[r], POINTED_BYTES );
    }

    /* the stack, then the thread may go on */
    stack = malloc( stack_bytes );
    got = read_memory( s->ctx.Rsp, stack, stack_bytes );
    ResumeThread( h );
    s->locals_len = got < LOCALS_BYTES ? got : LOCALS_BYTES;
    memcpy( s->locals, stack, s->locals_len );

    for (SIZE_T off = 0; off + 8 <= got && s->frame_count < MAX_FRAMES; off += 8)
    {
        ULONG_PTR value = *(ULONG_PTR *)(stack + off);
        if (is_code_address( value ) && follows_call( value )) s->frames[s->frame_count++] = value;
    }
    free( stack );
    s->ok = TRUE;
    SetEvent( job->done );
    return 0;
}

static void take_sample( int index )
{
    for (int i = 0; i < thread_count; i++)
    {
        struct thread *t = &threads[i];
        struct job *job;
        HANDLE worker;

        if (t->stuck || t->gone) { t->samples[index].ok = FALSE; continue; }
        if (WaitForSingleObject( t->handle, 0 ) == WAIT_OBJECT_0) { t->gone = TRUE; continue; }

        job = calloc( 1, sizeof(*job) ); /* left behind if the worker never comes back */
        job->thread = t;
        job->sample = &t->samples[index];
        job->done = CreateEventW( NULL, TRUE, FALSE, NULL );
        worker = CreateThread( NULL, 0, snapshot_thread, job, 0, NULL );
        if (WaitForSingleObject( job->done, 3000 ) == WAIT_TIMEOUT)
        {
            /* Suspending it or reading its registers never finished: that is a finding in
             * itself (FEX could not stop it). The worker is left waiting. */
            t->stuck = TRUE;
            CloseHandle( worker );
            continue;
        }
        WaitForSingleObject( worker, INFINITE );
        CloseHandle( worker );
        CloseHandle( job->done );
        free( job );
    }
}

/* ------------------------------------------------------------------ finding things */

/* Wine's own processes, never the frozen program */
static BOOL is_wine_process( const WCHAR *name )
{
    static const WCHAR *names[] = { L"explorer.exe", L"services.exe", L"winedevice.exe", L"plugplay.exe",
        L"svchost.exe", L"rpcss.exe", L"conhost.exe", L"lsass.exe", L"wineboot.exe", L"start.exe",
        L"winemenubuilder.exe", L"tabtip.exe", L"cmd.exe" };
    for (unsigned int i = 0; i < ARRAYSIZE(names); i++) if (!_wcsicmp( name, names[i] )) return TRUE;
    return FALSE;
}

/* the program with the most threads that is not one of Wine's own */
static DWORD find_busiest( void )
{
    PROCESSENTRY32W pe = { sizeof(pe) };
    HANDLE snap = CreateToolhelp32Snapshot( TH32CS_SNAPPROCESS, 0 );
    DWORD best = 0, best_threads = 0;
    if (snap == INVALID_HANDLE_VALUE) return 0;
    if (Process32FirstW( snap, &pe ))
        do
        {
            if (pe.th32ProcessID == GetCurrentProcessId() || is_wine_process( pe.szExeFile )) continue;
            if (pe.cntThreads > best_threads) { best = pe.th32ProcessID; best_threads = pe.cntThreads; }
        } while (Process32NextW( snap, &pe ));
    CloseHandle( snap );
    return best;
}

static DWORD find_process( const WCHAR *arg )
{
    PROCESSENTRY32W pe = { sizeof(pe) };
    HANDLE snap;
    DWORD best = 0, best_threads = 0;
    WCHAR *end;
    unsigned long pid = wcstoul( arg, &end, 0 );

    if (*arg && !*end) return pid;
    if (!wcscmp( arg, L"--busiest" )) return find_busiest();
    snap = CreateToolhelp32Snapshot( TH32CS_SNAPPROCESS, 0 );
    if (snap == INVALID_HANDLE_VALUE) return 0;
    if (Process32FirstW( snap, &pe ))
    {
        do
        {
            if (pe.th32ProcessID == GetCurrentProcessId()) continue;
            if (!_wcsicmp( pe.szExeFile, arg ) && pe.cntThreads > best_threads)
            {
                best = pe.th32ProcessID;
                best_threads = pe.cntThreads;
            }
        } while (Process32NextW( snap, &pe ));
    }
    CloseHandle( snap );
    return best;
}

static void list_processes( void )
{
    PROCESSENTRY32W pe = { sizeof(pe) };
    HANDLE snap = CreateToolhelp32Snapshot( TH32CS_SNAPPROCESS, 0 );
    char name[MAX_PATH * 3];
    if (snap == INVALID_HANDLE_VALUE) return;
    printf( "Running processes in this prefix:\n" );
    if (Process32FirstW( snap, &pe ))
        do
        {
            to_utf8( pe.szExeFile, name, sizeof(name) );
            printf( "  %6lu  %4lu threads  %s\n", pe.th32ProcessID, pe.cntThreads, name );
        } while (Process32NextW( snap, &pe ));
    CloseHandle( snap );
}

static void read_modules( DWORD pid )
{
    MODULEENTRY32W me = { sizeof(me) };
    HANDLE snap = CreateToolhelp32Snapshot( TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, pid );
    int capacity = 0;
    if (snap == INVALID_HANDLE_VALUE) return;
    if (Module32FirstW( snap, &me ))
        do
        {
            if (module_count == capacity)
            {
                capacity = capacity ? capacity * 2 : 128;
                modules = realloc( modules, capacity * sizeof(*modules) );
            }
            memset( &modules[module_count], 0, sizeof(*modules) );
            modules[module_count].base = (ULONG_PTR)me.modBaseAddr;
            modules[module_count].size = me.modBaseSize;
            to_utf8( me.szModule, modules[module_count].name, sizeof(modules[module_count].name) );
            to_utf8( me.szExePath, modules[module_count].path, sizeof(modules[module_count].path) );
            module_count++;
        } while (Module32NextW( snap, &me ));
    CloseHandle( snap );
}

static void read_threads( DWORD pid, int samples )
{
    THREADENTRY32 te = { sizeof(te) };
    HANDLE snap = CreateToolhelp32Snapshot( TH32CS_SNAPTHREAD, 0 );
    HRESULT (WINAPI *get_description)( HANDLE, WCHAR ** ) =
        (void *)GetProcAddress( GetModuleHandleW( L"kernelbase.dll" ), "GetThreadDescription" );
    int capacity = 0;

    if (snap == INVALID_HANDLE_VALUE) return;
    if (Thread32First( snap, &te ))
        do
        {
            struct thread *t;
            HANDLE h;
            if (te.th32OwnerProcessID != pid) continue;
            h = OpenThread( THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION |
                            SYNCHRONIZE, FALSE, te.th32ThreadID );
            if (!h) continue;
            if (thread_count == capacity)
            {
                capacity = capacity ? capacity * 2 : 128;
                threads = realloc( threads, capacity * sizeof(*threads) );
            }
            t = &threads[thread_count++];
            memset( t, 0, sizeof(*t) );
            t->tid = te.th32ThreadID;
            t->handle = h;
            t->samples = calloc( samples, sizeof(struct sample) );
            if (get_description)
            {
                WCHAR *desc = NULL;
                if (SUCCEEDED( get_description( h, &desc ) ) && desc)
                {
                    to_utf8( desc, t->name, sizeof(t->name) );
                    LocalFree( desc );
                }
            }
        } while (Thread32Next( snap, &te ));
    CloseHandle( snap );
}

/* ------------------------------------------------------------------ report */

static int count_distinct_rips( struct thread *t, int samples )
{
    ULONG_PTR seen[MAX_SAMPLES];
    int n = 0;
    for (int i = 0; i < samples; i++)
    {
        int j;
        if (!t->samples[i].ok) continue;
        for (j = 0; j < n; j++) if (seen[j] == t->samples[i].ctx.Rip) break;
        if (j == n) seen[n++] = t->samples[i].ctx.Rip;
    }
    return n;
}

/* Is the address in Wine's system call code? A thread waiting in Windows (for an event, a
 * lock, a message, a sleep) is stopped inside a system call there. */
static BOOL in_system_call_code( ULONG_PTR addr )
{
    struct module *mod = find_module( addr );
    return mod && (!_stricmp( mod->name, "ntdll.dll" ) || !_stricmp( mod->name, "win32u.dll" ));
}

static BOOL same_registers( const CONTEXT *a, const CONTEXT *b )
{
    return a->Rip == b->Rip && a->Rsp == b->Rsp && a->Rax == b->Rax && a->Rbx == b->Rbx &&
           a->Rcx == b->Rcx && a->Rdx == b->Rdx && a->Rsi == b->Rsi && a->Rdi == b->Rdi &&
           a->Rbp == b->Rbp && a->R8 == b->R8 && a->R9 == b->R9 && a->R10 == b->R10 &&
           a->R11 == b->R11 && a->R12 == b->R12 && a->R13 == b->R13 && a->R14 == b->R14 &&
           a->R15 == b->R15;
}

/* Why the thread looks like it is running, or NULL. Wine on macOS cannot say how much
 * processor time another process's thread used, so this goes by what was seen: a thread
 * stopped outside system calls, or whose registers changed between samples. (FEX can only stop
 * a thread at certain points of its generated code, such as the top of a loop, so a thread
 * spinning in a loop is often seen at the same address every time.) */
static const char *running_reason( struct thread *t, int samples )
{
    const struct sample *first = NULL;
    BOOL outside = FALSE, changed = FALSE;
    for (int i = 0; i < samples; i++)
    {
        const struct sample *s = &t->samples[i];
        if (!s->ok) continue;
        if (!in_system_call_code( s->ctx.Rip )) outside = TRUE;
        if (!first) first = s;
        else if (!same_registers( &first->ctx, &s->ctx )) changed = TRUE;
    }
    if (outside && changed) return "stopped outside system calls, registers changed between samples";
    if (outside) return "stopped outside system calls every time (registers did not change)";
    return NULL;
}

/* A thread always stopped in system call code whose registers changed: a wait with a timeout
 * that comes round again (a sleep loop, a timed wait for an event), not a busy thread. */
static BOOL waits_with_timeouts( struct thread *t, int samples )
{
    const struct sample *first = NULL;
    for (int i = 0; i < samples; i++)
    {
        const struct sample *s = &t->samples[i];
        if (!s->ok) continue;
        if (!first) first = s;
        else if (!same_registers( &first->ctx, &s->ctx )) return TRUE;
    }
    return FALSE;
}

static void print_stack( const struct sample *s, const char *indent )
{
    char buf[512];
    printf( "%sRIP  %s\n", indent, describe( s->ctx.Rip, buf, sizeof(buf) ) );
    for (int f = 0; f < s->frame_count; f++)
        printf( "%s ret %s\n", indent, describe( s->frames[f], buf, sizeof(buf) ) );
}

static BOOL same_stack( const struct sample *a, const struct sample *b )
{
    if (a->ctx.Rip != b->ctx.Rip || a->frame_count != b->frame_count) return FALSE;
    return !memcmp( a->frames, b->frames, a->frame_count * sizeof(a->frames[0]) );
}

static void print_busy_details( struct thread *t, int samples )
{
    char buf[512];
    const struct sample *last = NULL;
    BOOL *printed = calloc( samples, sizeof(BOOL) );

    /* where the instruction pointer was, by function-ish location */
    printf( "  instruction pointer over %d samples:\n", samples );
    for (int i = 0; i < samples; i++)
    {
        int count = 0;
        if (!t->samples[i].ok || printed[i]) continue;
        for (int j = i; j < samples; j++)
            if (t->samples[j].ok && t->samples[j].ctx.Rip == t->samples[i].ctx.Rip) { count++; printed[j] = TRUE; }
        printf( "    %3d x %s\n", count, describe( t->samples[i].ctx.Rip, buf, sizeof(buf) ) );
    }

    memset( printed, 0, samples * sizeof(BOOL) );
    printf( "  distinct stacks:\n" );
    for (int i = 0; i < samples; i++)
    {
        int count = 0;
        if (!t->samples[i].ok || printed[i]) continue;
        for (int j = i; j < samples; j++)
            if (t->samples[j].ok && same_stack( &t->samples[i], &t->samples[j] )) { count++; printed[j] = TRUE; }
        printf( "   seen %d x:\n", count );
        print_stack( &t->samples[i], "     " );
        last = &t->samples[i];
    }
    free( printed );
    if (!last) return;

    if (last->code_valid_to > last->code_valid_from)
    {
        ULONG_PTR start = last->ctx.Rip - CODE_BEFORE + last->code_valid_from;
        printf( "  code from 0x%llx (%s), RIP is %lld bytes in:\n    ", (unsigned long long)start,
                describe( start, buf, sizeof(buf) ), (long long)(last->ctx.Rip - start) );
        for (SIZE_T i = last->code_valid_from; i < last->code_valid_to; i++)
            printf( "%02x%s", last->code[i], ((i - last->code_valid_from) % 32 == 31) ? "\n    " : "" );
        printf( "\n" );
    }
}

static void print_hex_lines( const BYTE *data, SIZE_T len, ULONG_PTR label_base, const char *indent )
{
    for (SIZE_T off = 0; off < len; off += 32)
    {
        printf( "%s+%03llx ", indent, (unsigned long long)(label_base + off) );
        for (SIZE_T i = off; i < off + 32 && i < len; i++) printf( "%s%02x", (i % 8 == 0 && i != off) ? " " : "", data[i] );
        printf( "\n" );
    }
}

static float lane_float( const M128A *v, int lane )
{
    DWORD bits = (DWORD)((lane < 2 ? v->Low : (ULONGLONG)v->High) >> ((lane & 1) * 32));
    float f;
    memcpy( &f, &bits, 4 );
    return f;
}

/* MXCSR in words: a translator that gets these wrong changes float results */
static void print_mxcsr( const CONTEXT *c )
{
    static const char *rounding[4] = { "to nearest", "down", "up", "toward zero" };
    DWORD m = c->MxCsr;
    printf( "     mxcsr %08lx (round %s, flush-to-zero %s, denormals-are-zero %s, exceptions masked %02lx of 3f, flags %02lx)",
            m, rounding[(m >> 13) & 3], (m & 0x8000) ? "ON" : "off", (m & 0x40) ? "ON" : "off",
            (m >> 7) & 0x3f, m & 0x3f );
    if (c->FltSave.MxCsr != m) printf( "  [save area says %08lx]", c->FltSave.MxCsr );
    printf( "\n" );
}

/* xmm0-15: as hex (lowest lane first) and as four floats; all-zero registers on one line */
static void print_xmm( const CONTEXT *c )
{
    char zero[128] = "";
    for (int r = 0; r < 16; r++)
    {
        const M128A *v = &c->FltSave.XmmRegisters[r];
        if (!v->Low && !v->High)
        {
            size_t n = strlen( zero );
            snprintf( zero + n, sizeof(zero) - n, " xmm%d", r );
            continue;
        }
        printf( "     xmm%-2d %08lx %08lx %08lx %08lx  floats %.9g %.9g %.9g %.9g  double %.17g\n", r,
                (unsigned long)(DWORD)v->Low, (unsigned long)(DWORD)(v->Low >> 32),
                (unsigned long)(DWORD)v->High, (unsigned long)(DWORD)((ULONGLONG)v->High >> 32),
                lane_float( v, 0 ), lane_float( v, 1 ), lane_float( v, 2 ), lane_float( v, 3 ),
                *(const double *)&v->Low );
    }
    if (zero[0]) printf( "     zero:%s\n", zero );
}

static BOOL same_float_state( const CONTEXT *a, const CONTEXT *b )
{
    return a->MxCsr == b->MxCsr && !memcmp( a->FltSave.XmmRegisters, b->FltSave.XmmRegisters, sizeof(a->FltSave.XmmRegisters) );
}

/* Every sample of a busy thread: registers, the top of the stack and the memory the registers
 * point to, so what a loop changes can be told from what it leaves alone. Memory that is the
 * same as in an earlier sample (same address, same bytes) is not repeated. */
static void print_samples( struct thread *t, int samples )
{
    char buf[512];
    printf( "  each sample (registers, SSE registers, %d bytes of stack from rsp, %d bytes at each register that points to memory):\n",
            LOCALS_BYTES, POINTED_BYTES );
    for (int i = 0; i < samples; i++)
    {
        const struct sample *s = &t->samples[i];
        const CONTEXT *c = &s->ctx;
        if (!s->ok) { printf( "   sample %d: not read\n", i + 1 ); continue; }
        if (i && t->samples[i - 1].ok && same_registers( &t->samples[i - 1].ctx, c ) &&
            same_float_state( &t->samples[i - 1].ctx, c ) &&
            s->locals_len == t->samples[i - 1].locals_len && !memcmp( s->locals, t->samples[i - 1].locals, s->locals_len ) &&
            !memcmp( s->pointed_len, t->samples[i - 1].pointed_len, sizeof(s->pointed_len) ) &&
            !memcmp( s->pointed, t->samples[i - 1].pointed, sizeof(s->pointed) ))
        {
            printf( "   sample %d  the same as sample %d\n", i + 1, i );
            continue;
        }
        printf( "   sample %d  RIP %s\n", i + 1, describe( c->Rip, buf, sizeof(buf) ) );
        printf( "     rax %016llx rbx %016llx rcx %016llx rdx %016llx\n", c->Rax, c->Rbx, c->Rcx, c->Rdx );
        printf( "     rsi %016llx rdi %016llx rbp %016llx rsp %016llx\n", c->Rsi, c->Rdi, c->Rbp, c->Rsp );
        printf( "     r8  %016llx r9  %016llx r10 %016llx r11 %016llx\n", c->R8, c->R9, c->R10, c->R11 );
        printf( "     r12 %016llx r13 %016llx r14 %016llx r15 %016llx\n", c->R12, c->R13, c->R14, c->R15 );
        printf( "     rip %016llx eflags %08lx\n", c->Rip, c->EFlags );
        print_mxcsr( c );
        print_xmm( c );
        {
            int same = -1;
            for (int j = 0; j < i && same < 0; j++)
                if (t->samples[j].ok && t->samples[j].ctx.Rsp == c->Rsp && t->samples[j].locals_len == s->locals_len &&
                    !memcmp( t->samples[j].locals, s->locals, s->locals_len )) same = j;
            if (same >= 0) printf( "     stack from rsp: the same %d bytes as in sample %d\n", (int)s->locals_len, same + 1 );
            else
            {
                printf( "     stack from rsp:\n" );
                print_hex_lines( s->locals, s->locals_len, 0, "       rsp" );
            }
        }
        for (int r = 0; r < REGISTER_COUNT; r++)
        {
            ULONG_PTR v = register_value( c, r );
            int same = -1;
            if (!s->pointed_len[r]) continue;
            if (v >= c->Rsp && v < c->Rsp + s->locals_len)
            {
                printf( "     %s -> rsp+0x%llx (in the stack above)\n", register_names[r], (unsigned long long)(v - c->Rsp) );
                continue;
            }
            /* the earliest sample with the same memory at the same address was printed in full */
            for (int j = 0; j < i && same < 0; j++)
            {
                const struct sample *p = &t->samples[j];
                if (!p->ok) continue;
                for (int q = 0; q < REGISTER_COUNT; q++)
                    if (register_value( &p->ctx, q ) == v && p->pointed_len[q] == s->pointed_len[r] &&
                        !memcmp( p->pointed[q], s->pointed[r], s->pointed_len[r] ) &&
                        !(v >= p->ctx.Rsp && v < p->ctx.Rsp + p->locals_len)) { same = j; break; }
            }
            if (same >= 0 && same != i)
            {
                printf( "     %s -> %s: the same %d bytes as in sample %d\n", register_names[r], describe( v, buf, sizeof(buf) ),
                        (int)s->pointed_len[r], same + 1 );
                continue;
            }
            printf( "     %s -> %s\n", register_names[r], describe( v, buf, sizeof(buf) ) );
            print_hex_lines( s->pointed[r], s->pointed_len[r], 0, "        " );
        }
    }
}

/* ------------------------------------------------------------------ whole functions */

struct function_ref
{
    struct module *mod;
    DWORD begin, end;          /* the function (its first piece's start to the end of the piece seen) */
    const char *how;           /* how its bounds were found */
    int rip_hits, ret_hits;
    int calls_seen;            /* found as a callee: how many call instructions reach it */
    int called_from;           /* found as a callee: the function whose call found it, else -1 */
    int depth;                 /* 0 seen in a sample or asked for, 1 a callee, 2 a callee's callee */
    BOOL asked;                /* --code */
};

static struct function_ref functions_seen[MAX_FUNCTIONS];
static int functions_seen_count;

enum seen_as { SEEN_RIP, SEEN_RET, SEEN_ASKED };

static void note_function( ULONG_PTR addr, enum seen_as as )
{
    struct module *mod = find_module( addr );
    const RUNTIME_FUNCTION *f;
    DWORD begin, end, piece_end = 0, off;
    const char *how;

    if (!mod || (as != SEEN_ASKED && in_system_call_code( addr ))) return;
    off = (DWORD)(addr - mod->base);
    if ((f = find_function( mod, addr, &piece_end )))
    {
        begin = f->BeginAddress;
        end = piece_end > f->EndAddress ? piece_end : f->EndAddress;
        how = "from the unwind table";
    }
    else if (mod->function_count)
    {
        /* A leaf function (no calls, no stack of its own) has no unwind entry: it sits in the
         * gap between the entries before and after it, with other leaves and padding perhaps. */
        DWORD lo = 0, hi = mod->function_count;
        while (lo < hi)
        {
            DWORD mid = (lo + hi) / 2;
            if (mod->functions[mid].BeginAddress <= off) lo = mid + 1; else hi = mid;
        }
        begin = lo ? mod->functions[lo - 1].EndAddress : (off & ~0xfffu);
        end = lo < mod->function_count ? mod->functions[lo].BeginAddress : off + 0x800;
        how = "no unwind entry (a leaf function): the gap between the entries around it";
        if (begin > off || end <= off || end - begin > 0x1000)
        {
            begin = off > 0x800 ? off - 0x800 : 0;
            end = off + 0x800;
            how = "no unwind entry: 2 KB either side";
        }
    }
    else
    {
        begin = off > 0x800 ? off - 0x800 : 0;
        end = off + 0x800;
        how = "no unwind table: 2 KB either side";
    }
    for (int i = 0; i < functions_seen_count; i++)
    {
        struct function_ref *r = &functions_seen[i];
        if (r->mod == mod && addr - mod->base >= r->begin && addr - mod->base < r->end)
        {
            if (as == SEEN_RIP) r->rip_hits++;
            else if (as == SEEN_RET) r->ret_hits++;
            else r->asked = TRUE;
            return;
        }
    }
    if (functions_seen_count == MAX_FUNCTIONS) return;
    functions_seen[functions_seen_count++] = (struct function_ref){ mod, begin, end, how, as == SEEN_RIP, as == SEEN_RET,
                                                                    0, -1, 0, as == SEEN_ASKED };
}

/* The functions a busy thread ran in, and the two closest callers of each stack. */
static void collect_functions( struct thread *t, int samples )
{
    for (int i = 0; i < samples; i++)
    {
        const struct sample *s = &t->samples[i];
        if (!s->ok) continue;
        note_function( s->ctx.Rip, SEEN_RIP );
        for (int f = 0; f < s->frame_count && f < 2; f++) note_function( s->frames[f], SEEN_RET );
    }
}

/* Could a function start at off? Either an unwind entry starts there (and is not a piece of
 * another function), or no entry covers it and it follows padding or a ret, as a leaf would.
 * A byte scan for E8 also finds E8 bytes inside other instructions: this keeps those out. */
static BOOL plausible_start( struct module *mod, DWORD off, const RUNTIME_FUNCTION **entry, DWORD *leaf_end )
{
    DWORD lo = 0, hi;
    BYTE before;
    *entry = NULL;
    if (!mod->pdata_read) read_pdata( mod );
    hi = mod->function_count;
    while (lo < hi)
    {
        DWORD mid = (lo + hi) / 2;
        const RUNTIME_FUNCTION *f = &mod->functions[mid];
        if (off < f->BeginAddress) hi = mid;
        else if (off >= f->EndAddress) lo = mid + 1;
        else
        {
            BYTE head[4];
            if (f->BeginAddress != off) return FALSE;
            if (read_memory( mod->base + (f->UnwindData & ~1u), head, 4 ) == 4 && ((head[0] >> 3) & UNW_FLAG_CHAININFO))
                return FALSE;
            *entry = f;
            return TRUE;
        }
    }
    if (!mod->function_count) return FALSE;
    /* in a gap between entries: lo is the first entry after off */
    if (read_memory( mod->base + off - 1, &before, 1 ) != 1) return FALSE;
    if (before != 0xcc && before != 0xc3 && before != 0x90 && (off & 15)) return FALSE;
    *leaf_end = lo < mod->function_count ? mod->functions[lo].BeginAddress : off + LEAF_LIMIT;
    if (*leaf_end - off > LEAF_LIMIT) *leaf_end = off + LEAF_LIMIT;
    return TRUE;
}

/* The functions the code of functions_seen[index] calls with call rel32, in the same module. */
static void add_callees( int index, int depth )
{
    struct function_ref *caller = &functions_seen[index];
    struct module *mod = caller->mod;
    DWORD len = caller->end - caller->begin;
    BYTE *code;
    SIZE_T got;

    if (len > FUNCTION_LIMIT) len = FUNCTION_LIMIT;
    code = malloc( len );
    got = read_memory( mod->base + caller->begin, code, len );
    for (SIZE_T i = 0; i + 5 <= got; i++)
    {
        const RUNTIME_FUNCTION *entry;
        DWORD off, leaf_end = 0;
        LONG rel;
        LONGLONG target;
        int known = -1;

        if (code[i] != 0xe8) continue;
        memcpy( &rel, code + i + 1, 4 );
        target = (LONGLONG)caller->begin + (LONGLONG)i + 5 + rel;
        if (target <= 0 || (ULONGLONG)target >= mod->size) continue;
        off = (DWORD)target;
        if (off >= caller->begin && off < caller->end) continue;
        for (int k = 0; k < functions_seen_count && known < 0; k++)
            if (functions_seen[k].mod == mod && off >= functions_seen[k].begin && off < functions_seen[k].end) known = k;
        if (known >= 0)
        {
            if (functions_seen[known].begin == off) functions_seen[known].calls_seen++;
            continue;
        }
        if (!is_code_address( mod->base + off ) || !plausible_start( mod, off, &entry, &leaf_end )) continue;
        if (functions_seen_count == MAX_FUNCTIONS) break;
        functions_seen[functions_seen_count++] = (struct function_ref){ mod, off, entry ? entry->EndAddress : leaf_end,
            entry ? "from the unwind table" : "no unwind entry (a leaf function): up to the next entry",
            0, 0, 1, index, depth, FALSE };
    }
    free( code );
}

/* rip-relative operands found by a byte scan of the code (so a line can come from the middle of
 * another instruction; the target has to be inside a loaded module, which keeps most of those
 * out). Values are read when the report is written, after sampling. */
enum data_kind { DATA_QWORD, DATA_ADDRESS, DATA_FLOAT, DATA_VECTOR, DATA_BYTE, DATA_DWORD, DATA_DOUBLE };

struct data_ref
{
    DWORD at;                  /* offset of the instruction in the function */
    enum data_kind kind;
    ULONG_PTR target;
};

static int match_data_ref( const BYTE *p, SIZE_T avail, ULONG_PTR ip, BYTE prev, struct data_ref *ref )
{
    SIZE_T n = 0, modrm_at;
    LONG disp;
    BYTE rex = 0;

    if (avail < 7) return 0;
    if (p[0] == 0xff && (p[1] == 0x15 || p[1] == 0x25))            /* call/jmp [rip+disp] */
    {
        memcpy( &disp, p + 2, 4 );
        ref->kind = DATA_QWORD;
        ref->target = ip + 6 + disp;
        return 1;
    }
    if ((p[0] == 0x80 && p[1] == 0x3d) || (p[0] == 0xc6 && p[1] == 0x05))  /* cmp/mov byte [rip+disp], imm8 */
    {
        memcpy( &disp, p + 2, 4 );
        ref->kind = DATA_BYTE;
        ref->target = ip + 7 + disp;
        return 1;
    }
    if (p[0] == 0x83 && p[1] == 0x3d)                               /* cmp dword [rip+disp], imm8 */
    {
        memcpy( &disp, p + 2, 4 );
        ref->kind = DATA_DWORD;
        ref->target = ip + 7 + disp;
        return 1;
    }
    if (p[0] == 0xf3 || p[0] == 0xf2)                               /* movss/addss/... (f2: the double forms) */
    {
        BYTE prefix = p[0];
        n = 1;
        if ((p[n] & 0xf0) == 0x40) n++;
        if (avail < n + 7 || p[n] != 0x0f) return 0;
        switch (p[n + 1])
        {
        case 0x10: case 0x51: case 0x58: case 0x59: case 0x5c: case 0x5d: case 0x5e: case 0x5f: break;
        default: return 0;
        }
        modrm_at = n + 2;
        if ((p[modrm_at] & 0xc7) != 0x05) return 0;
        memcpy( &disp, p + modrm_at + 1, 4 );
        ref->kind = prefix == 0xf2 ? DATA_DOUBLE : DATA_FLOAT;
        ref->target = ip + modrm_at + 5 + disp;
        return 1;
    }
    if ((p[0] & 0xf0) == 0x40) { rex = p[0]; n = 1; }
    if (avail < n + 6) return 0;
    /* after f3/f2/66 the same bytes are another instruction (movss is f3 0f 10) */
    if (prev != 0xf3 && prev != 0xf2 && prev != 0x66 && !(n == 0 && (prev & 0xf0) == 0x40) && p[n] == 0x0f && (p[n + 1] == 0x2e || p[n + 1] == 0x2f || p[n + 1] == 0x28 || p[n + 1] == 0x10 ||
                         p[n + 1] == 0x54 || p[n + 1] == 0x57 || p[n + 1] == 0x59 || p[n + 1] == 0x58))
    {
        /* ucomiss/comiss (one float), movaps/movups/andps/xorps/mulps/addps (four) */
        if (avail < n + 7 || (p[n + 2] & 0xc7) != 0x05) return 0;
        memcpy( &disp, p + n + 3, 4 );
        ref->kind = (p[n + 1] == 0x2e || p[n + 1] == 0x2f) ? DATA_FLOAT : DATA_VECTOR;
        ref->target = ip + n + 7 + disp;
        return 1;
    }
    if (rex & 0x08 && (p[n] == 0x8b || p[n] == 0x8d) && (p[n + 1] & 0xc7) == 0x05)  /* mov/lea r64, [rip+disp] */
    {
        memcpy( &disp, p + n + 2, 4 );
        ref->kind = p[n] == 0x8b ? DATA_QWORD : DATA_ADDRESS;
        ref->target = ip + n + 6 + disp;
        return 1;
    }
    if (!(rex & 0x08) && !(n == 0 && (prev & 0xf0) == 0x40) && prev != 0x66 && p[n] == 0x8b &&
        (p[n + 1] & 0xc7) == 0x05)                                  /* mov r32, [rip+disp] */
    {
        memcpy( &disp, p + n + 2, 4 );
        ref->kind = DATA_DWORD;
        ref->target = ip + n + 6 + disp;
        return 1;
    }
    return 0;
}

static void print_data_refs( struct function_ref *r, const BYTE *code, SIZE_T got )
{
    struct data_ref refs[MAX_DATA_REFS];
    int count = 0, more = 0, pointed_shown = 0;
    char buf[512], buf2[512];

    for (SIZE_T i = 0; i < got; i++)
    {
        struct data_ref ref;
        int k;
        ref.at = (DWORD)i;
        if (!match_data_ref( code + i, got - i, r->mod->base + r->begin + i, i ? code[i - 1] : 0, &ref ) || !find_module( ref.target )) continue;
        for (k = 0; k < count; k++) if (refs[k].target == ref.target && refs[k].kind == ref.kind) break;
        if (k < count) continue;
        if (count == MAX_DATA_REFS) { more++; continue; }
        refs[count++] = ref;
    }
    if (!count) return;
    printf( "   data the code refers to (value read after sampling; %s+0xOFF is the instruction):\n", r->mod->name );
    for (int k = 0; k < count; k++)
    {
        const struct data_ref *ref = &refs[k];
        printf( "     +0x%lx %-7s %s", (unsigned long)(r->begin + ref->at),
                ref->kind == DATA_QWORD ? "qword" : ref->kind == DATA_ADDRESS ? "address" : ref->kind == DATA_FLOAT ? "float" :
                ref->kind == DATA_VECTOR ? "4 float" : ref->kind == DATA_DWORD ? "dword" : ref->kind == DATA_DOUBLE ? "double" : "byte",
                describe( ref->target, buf, sizeof(buf) ) );
        switch (ref->kind)
        {
        case DATA_QWORD:
        {
            ULONG_PTR value = 0;
            if (read_memory( ref->target, &value, 8 ) != 8) { printf( " = (unreadable)\n" ); break; }
            printf( " = %016llx", (unsigned long long)value );
            if (value >= 0x10000 && value < 0x800000000000ull)
            {
                BYTE data[DATA_POINTED];
                SIZE_T n;
                printf( " -> %s\n", describe( value, buf2, sizeof(buf2) ) );
                /* what a loaded pointer leads to (a class, a static block, an object) */
                if (!find_module( value ) && pointed_shown < 16 && (n = read_memory( value, data, sizeof(data) )))
                {
                    pointed_shown++;
                    print_hex_lines( data, n, 0, "          " );
                }
            }
            else printf( "\n" );
            break;
        }
        case DATA_FLOAT:
        {
            float f;
            DWORD bits;
            if (read_memory( ref->target, &bits, 4 ) != 4) { printf( " = (unreadable)\n" ); break; }
            memcpy( &f, &bits, 4 );
            printf( " = %08lx (%.9g)\n", (unsigned long)bits, f );
            break;
        }
        case DATA_VECTOR:
        {
            float f[4];
            if (read_memory( ref->target, f, 16 ) != 16) { printf( " = (unreadable)\n" ); break; }
            printf( " = %.9g %.9g %.9g %.9g\n", f[0], f[1], f[2], f[3] );
            break;
        }
        case DATA_DWORD:
        {
            DWORD v;
            if (read_memory( ref->target, &v, 4 ) != 4) { printf( " = (unreadable)\n" ); break; }
            printf( " = %08lx (%ld)\n", (unsigned long)v, (long)v );
            break;
        }
        case DATA_DOUBLE:
        {
            double d;
            if (read_memory( ref->target, &d, 8 ) != 8) { printf( " = (unreadable)\n" ); break; }
            printf( " = %.17g\n", d );
            break;
        }
        case DATA_BYTE:
        {
            BYTE b;
            if (read_memory( ref->target, &b, 1 ) != 1) { printf( " = (unreadable)\n" ); break; }
            printf( " = %02x\n", b );
            break;
        }
        default:
            printf( "\n" );
        }
    }
    if (more) printf( "     (%d more not listed)\n", more );
}

static void print_functions( void )
{
    char buf[512], buf2[512];
    printf( "==== code of the functions the busy threads were in, their callers, and what they call\n\n" );
    if (!functions_seen_count) { printf( "(none)\n\n" ); return; }
    for (int i = 0; i < functions_seen_count; i++)
    {
        struct function_ref *r = &functions_seen[i];
        DWORD len = r->end - r->begin, limit = r->depth ? CALLEE_LIMIT : FUNCTION_LIMIT;
        BYTE *code;
        SIZE_T got;
        if (len > limit) len = limit;
        code = malloc( len );
        got = read_memory( r->mod->base + r->begin, code, len );
        printf( "-- %s, 0x%lx bytes%s (%s), ", describe( r->mod->base + r->begin, buf, sizeof(buf) ),
                (unsigned long)(r->end - r->begin), r->end - r->begin > limit ? ", start shown" : "", r->how );
        if (r->depth)
        {
            const struct function_ref *c = &functions_seen[r->called_from];
            printf( "called by %s (%d call%s seen)%s\n", describe( c->mod->base + c->begin, buf2, sizeof(buf2) ),
                    r->calls_seen, r->calls_seen == 1 ? "" : "s", r->depth > 1 ? ", two calls down" : "" );
        }
        else printf( "%d samples in it, %d times a caller%s\n", r->rip_hits, r->ret_hits, r->asked ? ", asked for with --code" : "" );
        printf( "   code at 0x%llx (%s+0x%lx):\n", (unsigned long long)(r->mod->base + r->begin), r->mod->name, (unsigned long)r->begin );
        for (SIZE_T off = 0; off < got; off += 32)
        {
            printf( "   %s+0x%lx ", r->mod->name, (unsigned long)(r->begin + off) );
            for (SIZE_T j = off; j < off + 32 && j < got; j++) printf( "%02x", code[j] );
            printf( "\n" );
        }
        if (got < len) printf( "   (the rest could not be read)\n" );
        print_data_refs( r, code, got );
        printf( "\n" );
        free( code );
    }
}

/* ------------------------------------------------------------------ --code and --mem */

/* module+0xOFF, module!export, module, or 0xADDRESS; then ",OFF" steps that each read the
 * pointer at the address so far and add OFF. Returns FALSE with a reason. */
static BOOL resolve_spec( const char *spec, ULONG_PTR *out, char *why, size_t why_size )
{
    char base[512], *p, *step;
    ULONG_PTR addr = 0;
    size_t n = strcspn( spec, "," );

    if (n >= sizeof(base)) { snprintf( why, why_size, "too long" ); return FALSE; }
    memcpy( base, spec, n );
    base[n] = 0;
    if (!_strnicmp( base, "0x", 2 )) addr = strtoull( base, NULL, 16 );
    else
    {
        char *bang = strchr( base, '!' ), *plus = strrchr( base, '+' );
        struct module *mod = NULL;
        ULONG_PTR off = 0;
        if (bang) *bang = 0;
        else if (plus) { *plus = 0; off = strtoull( plus + 1, NULL, 0 ); }
        for (int i = 0; i < module_count && !mod; i++) if (!_stricmp( modules[i].name, base )) mod = &modules[i];
        if (!mod) { snprintf( why, why_size, "no module called %s", base ); return FALSE; }
        if (bang)
        {
            DWORD k;
            if (!mod->exports_read) read_exports( mod );
            for (k = 0; k < mod->export_count; k++) if (!strcmp( mod->export_names[k], bang + 1 )) break;
            if (k == mod->export_count) { snprintf( why, why_size, "%s exports no %s", mod->name, bang + 1 ); return FALSE; }
            off = mod->export_rvas[k];
        }
        addr = mod->base + off;
    }
    for (p = (char *)spec + n; *p == ','; p = step)
    {
        ULONG_PTR value;
        LONGLONG add = strtoll( p + 1, &step, 0 );
        if (read_memory( addr, &value, 8 ) != 8)
        {
            snprintf( why, why_size, "cannot read the pointer at 0x%llx", (unsigned long long)addr );
            return FALSE;
        }
        addr = value + add;
    }
    *out = addr;
    return TRUE;
}

struct mem_request
{
    char spec[512];
    SIZE_T len;
    ULONG_PTR addr[MAX_SAMPLES];
    SIZE_T got[MAX_SAMPLES];
    BYTE *data[MAX_SAMPLES];
    char why[MAX_SAMPLES][96];
};

static struct mem_request *mem_requests[MAX_REQUESTS];
static int mem_request_count;
static char code_requests[MAX_REQUESTS][512];
static int code_request_count;

static void read_mem_requests( int index )
{
    for (int i = 0; i < mem_request_count; i++)
    {
        struct mem_request *m = mem_requests[i];
        m->got[index] = 0;
        if (!resolve_spec( m->spec, &m->addr[index], m->why[index], sizeof(m->why[index]) )) continue;
        m->data[index] = malloc( m->len );
        m->got[index] = read_memory( m->addr[index], m->data[index], m->len );
        if (!m->got[index]) snprintf( m->why[index], sizeof(m->why[index]), "cannot read 0x%llx", (unsigned long long)m->addr[index] );
    }
}

static void print_mem_requests( int samples )
{
    char buf[512];
    if (!mem_request_count) return;
    printf( "==== memory asked for with --mem (read right after each sample)\n\n" );
    for (int i = 0; i < mem_request_count; i++)
    {
        struct mem_request *m = mem_requests[i];
        printf( "-- %s, %d bytes\n", m->spec, (int)m->len );
        for (int s = 0; s < samples; s++)
        {
            if (s && m->addr[s] == m->addr[s - 1] && m->got[s] == m->got[s - 1] &&
                (!m->got[s] || !memcmp( m->data[s], m->data[s - 1], m->got[s] )) && !strcmp( m->why[s], m->why[s - 1] ))
            {
                printf( "   sample %d  the same as sample %d\n", s + 1, s );
                continue;
            }
            if (!m->got[s]) { printf( "   sample %d  %s\n", s + 1, m->why[s] ); continue; }
            printf( "   sample %d  at %s\n", s + 1, describe( m->addr[s], buf, sizeof(buf) ) );
            print_hex_lines( m->data[s], m->got[s], 0, "      " );
            /* floats too: loops of this kind keep their state in float fields */
            for (SIZE_T o = 0; o + 4 <= m->got[s]; o += 16)
            {
                printf( "      +%03llx as floats:", (unsigned long long)o );
                for (SIZE_T q = o; q < o + 16 && q + 4 <= m->got[s]; q += 4)
                {
                    float f;
                    memcpy( &f, m->data[s] + q, 4 );
                    printf( " %.9g", f );
                }
                printf( "\n" );
            }
        }
        printf( "\n" );
    }
}

static void usage( void )
{
    printf( "usage: finewine-hang-snapshot.exe [--samples N] [--interval MS] [--stack BYTES] [--out FILE]\n"
            "                                  [--code SPEC]... [--mem SPEC[:LEN]]... <pid | name.exe | --busiest>\n"
            "SPEC: module+0xOFF, module!export or 0xADDRESS, then any number of ,OFF (read the pointer there, add OFF)\n" );
}

int wmain( int argc, WCHAR **argv )
{
    int samples = 20, interval = 100, busy = 0;
    const WCHAR *target = NULL;
    DWORD pid;
    SYSTEMTIME now;
    char name[MAX_PATH * 3] = "";

    setvbuf( stdout, NULL, _IOFBF, 1 << 16 );
    for (int i = 1; i < argc; i++)
    {
        if (!wcscmp( argv[i], L"--samples" ) && i + 1 < argc) samples = _wtoi( argv[++i] );
        else if (!wcscmp( argv[i], L"--interval" ) && i + 1 < argc) interval = _wtoi( argv[++i] );
        else if (!wcscmp( argv[i], L"--stack" ) && i + 1 < argc) stack_bytes = _wtoi( argv[++i] );
        else if (!wcscmp( argv[i], L"--out" ) && i + 1 < argc)
        {
            /* the report goes to this file (UTF-8) instead of the console */
            if (!_wfreopen( argv[++i], L"wb", stdout ))
            {
                fprintf( stderr, "hang-snapshot: cannot write %ls\n", argv[i] );
                return 1;
            }
            setvbuf( stdout, NULL, _IOFBF, 1 << 16 );
        }
        else if (!wcscmp( argv[i], L"--code" ) && i + 1 < argc)
        {
            if (code_request_count == MAX_REQUESTS) { fprintf( stderr, "hang-snapshot: at most %d --code\n", MAX_REQUESTS ); return 2; }
            to_utf8( argv[++i], code_requests[code_request_count++], sizeof(code_requests[0]) );
        }
        else if (!wcscmp( argv[i], L"--mem" ) && i + 1 < argc)
        {
            struct mem_request *m;
            char *colon;
            if (mem_request_count == MAX_REQUESTS) { fprintf( stderr, "hang-snapshot: at most %d --mem\n", MAX_REQUESTS ); return 2; }
            m = calloc( 1, sizeof(*m) );
            to_utf8( argv[++i], m->spec, sizeof(m->spec) );
            m->len = MEM_DEFAULT;
            if ((colon = strrchr( m->spec, ':' )))
            {
                *colon = 0;
                m->len = strtoul( colon + 1, NULL, 0 );
                if (m->len < 1) m->len = MEM_DEFAULT;
                if (m->len > MEM_LIMIT) m->len = MEM_LIMIT;
            }
            mem_requests[mem_request_count++] = m;
        }
        else if (!wcscmp( argv[i], L"--busiest" )) target = argv[i];
        else if (argv[i][0] == '-') { usage(); return 2; }
        else target = argv[i];
    }
    if (samples < 1) samples = 1;
    if (samples > MAX_SAMPLES) samples = MAX_SAMPLES;
    if (stack_bytes < 256) stack_bytes = 256;
    if (!target) { usage(); list_processes(); fflush( stdout ); return 2; }

    if (!(pid = find_process( target )))
    {
        printf( "hang-snapshot: no running process called %ls\n", target );
        list_processes();
        fflush( stdout );
        return 1;
    }
    process = OpenProcess( PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, FALSE, pid );
    if (!process)
    {
        printf( "hang-snapshot: cannot open process %lu (error %lu)\n", pid, GetLastError() );
        return 1;
    }
    read_modules( pid );
    read_threads( pid, samples );
    /* the first module of a module snapshot is the program itself */
    if (module_count) snprintf( name, sizeof(name), "%s", modules[0].path );

    GetLocalTime( &now );
    printf( "FineWine hang snapshot %s\n", VERSION );
    printf( "time:     %04u-%02u-%02u %02u:%02u:%02u\n", now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond );
    printf( "process:  %lu  %s\n", pid, name );
    printf( "threads:  %d   modules: %d   samples: %d every %d ms   stack scanned: %lu bytes\n\n",
            thread_count, module_count, samples, interval, (unsigned long)stack_bytes );
    fflush( stdout );

    for (int i = 0; i < samples; i++)
    {
        take_sample( i );
        read_mem_requests( i );
        if (i + 1 < samples) Sleep( interval );
    }

    printf( "==== threads that look busy (not waiting in a system call)\n\n" );
    for (int i = 0; i < thread_count; i++)
    {
        struct thread *t = &threads[i];
        const char *reason = running_reason( t, samples );
        if (!reason) continue;
        busy++;
        printf( "-- thread %04lx %s%s%s%s\n   %s; %d different instruction pointers in %d samples\n", t->tid,
                t->name[0] ? "\"" : "", t->name, t->name[0] ? "\"" : "", i == 0 ? " (first thread: usually the main thread)" : "",
                reason, count_distinct_rips( t, samples ), samples );
        print_busy_details( t, samples );
        print_samples( t, samples );
        collect_functions( t, samples );
        printf( "\n" );
    }
    if (!busy) printf( "(none)\n\n" );

    /* functions asked for, then what the functions found so far call (one more level for small
     * callees: a getter's own call is often where its value comes from) */
    for (int i = 0; i < code_request_count; i++)
    {
        ULONG_PTR addr;
        char why[128];
        if (resolve_spec( code_requests[i], &addr, why, sizeof(why) )) note_function( addr, SEEN_ASKED );
        else printf( "--code %s: %s\n\n", code_requests[i], why );
    }
    {
        int first = functions_seen_count;
        for (int i = 0; i < first; i++) add_callees( i, 1 );
        for (int i = first, end = functions_seen_count; i < end; i++)
            if (functions_seen[i].end - functions_seen[i].begin <= SMALL_FUNCTION) add_callees( i, 2 );
    }
    print_functions();
    print_mem_requests( samples );

    printf( "==== threads waiting with a timeout (always in system call code, registers changed)\n\n" );
    {
        int any = 0;
        char buf[512];
        for (int i = 0; i < thread_count; i++)
        {
            struct thread *t = &threads[i];
            const struct sample *s = NULL;
            if (running_reason( t, samples ) || !waits_with_timeouts( t, samples )) continue;
            for (int j = 0; j < samples && !s; j++) if (t->samples[j].ok) s = &t->samples[j];
            any = 1;
            printf( "  %04lx %-28s %s\n", t->tid, t->name, s ? describe( s->frame_count ? s->frames[0] : s->ctx.Rip, buf, sizeof(buf) ) : "" );
        }
        if (!any) printf( "(none)\n" );
        printf( "\n" );
    }

    printf( "==== threads that could not be stopped or read\n\n" );
    {
        int any = 0;
        for (int i = 0; i < thread_count; i++)
        {
            struct thread *t = &threads[i];
            int failed = 0;
            DWORD error = 0;
            for (int j = 0; j < samples; j++) if (!t->samples[j].ok && !t->gone) { failed++; error = t->samples[j].error; }
            if (!t->stuck && !failed) continue;
            any = 1;
            printf( "-- thread %04lx %s: %s\n", t->tid, t->name,
                    t->stuck ? "SuspendThread or GetThreadContext did not return within 3 s (it stays suspended)"
                             : "" );
            if (!t->stuck) printf( "   %d samples failed, last error %lu\n", failed, error );
        }
        if (!any) printf( "(none)\n" );
        printf( "\n" );
    }

    printf( "==== all threads (first good sample)\n\n" );
    for (int i = 0; i < thread_count; i++)
    {
        struct thread *t = &threads[i];
        const struct sample *s = NULL;
        for (int j = 0; j < samples && !s; j++) if (t->samples[j].ok) s = &t->samples[j];
        printf( "-- thread %04lx %s%s%s%s%s\n", t->tid, t->name[0] ? "\"" : "", t->name, t->name[0] ? "\"" : "",
                i == 0 ? " (first thread: usually the main thread)" : "", t->gone ? " (ended while sampling)" : "" );
        if (s) print_stack( s, "   " );
        else printf( "   (no sample)\n" );
        printf( "\n" );
    }

    printf( "==== modules\n\n" );
    for (int i = 0; i < module_count; i++)
        printf( "  %016llx %08llx  %s\n", (unsigned long long)modules[i].base, (unsigned long long)modules[i].size, modules[i].path );
    fflush( stdout );
    /* a thread that never came back keeps a worker waiting: do not wait for it */
    ExitProcess( 0 );
}
