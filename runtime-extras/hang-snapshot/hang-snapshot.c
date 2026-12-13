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
 * most of the noise out. For threads that look busy it adds every distinct stack seen, the
 * registers, and the code bytes around the instruction pointer, so the loop can be
 * disassembled afterwards (llvm-objdump --triple=x86_64 on the hex).
 *
 * Run it in the same prefix, with the same runtime and sync mode as the frozen program
 * (scripts/capture-hang.sh does that):
 *
 *   finewine-hang-snapshot.exe [--samples N] [--interval MS] [--stack BYTES] [--out FILE] <pid | name.exe | --busiest>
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

#define VERSION "1"
#define MAX_SAMPLES 200
#define MAX_FRAMES 48
#define CODE_BEFORE 96
#define CODE_AFTER 160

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
};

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

    /* the stack, then the thread may go on */
    stack = malloc( stack_bytes );
    got = read_memory( s->ctx.Rsp, stack, stack_bytes );
    ResumeThread( h );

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
    if (changed) return "in system call code, but registers changed between samples";
    return NULL;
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

    printf( "  registers (one sample):\n" );
    printf( "    rax %016llx rbx %016llx rcx %016llx rdx %016llx\n", last->ctx.Rax, last->ctx.Rbx, last->ctx.Rcx, last->ctx.Rdx );
    printf( "    rsi %016llx rdi %016llx rbp %016llx rsp %016llx\n", last->ctx.Rsi, last->ctx.Rdi, last->ctx.Rbp, last->ctx.Rsp );
    printf( "    r8  %016llx r9  %016llx r10 %016llx r11 %016llx\n", last->ctx.R8, last->ctx.R9, last->ctx.R10, last->ctx.R11 );
    printf( "    r12 %016llx r13 %016llx r14 %016llx r15 %016llx\n", last->ctx.R12, last->ctx.R13, last->ctx.R14, last->ctx.R15 );
    printf( "    rip %016llx eflags %08lx\n", last->ctx.Rip, last->ctx.EFlags );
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

static void usage( void )
{
    printf( "usage: finewine-hang-snapshot.exe [--samples N] [--interval MS] [--stack BYTES] [--out FILE] <pid | name.exe | --busiest>\n" );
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
        printf( "\n" );
    }
    if (!busy) printf( "(none)\n\n" );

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
