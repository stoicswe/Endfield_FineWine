/* FineWine runtime test: ending a job whose processes hold the last handle to an ended process
 * in the same job (runtime patch 0141).
 *
 * The parent puts a "holder" process in a job that is killed when its last handle closes. The
 * holder starts a short-lived "quick" process (which joins the same job, after the holder in
 * the job's list), waits for it to end and keeps the only handle to it. Then the parent closes
 * the job. Ending the holder closes that handle, which destroys the quick process and takes it
 * out of the job's list while wineserver is walking the list. Without the fix, wineserver read
 * freed memory there (run it with MallocScribble=1 to make that certain) and stopped on an
 * assertion, which ended every program in the prefix.
 *
 * Prints "job-terminate: ok" when the holder was ended and wineserver still answers.
 */
#include <windows.h>
#include <stdio.h>
#include <string.h>

#define READY_EVENT L"FineWineJobTerminateReady"

static int holder(void)
{
    WCHAR cmd[MAX_PATH + 32], path[MAX_PATH];
    STARTUPINFOW si = {sizeof(si)};
    PROCESS_INFORMATION pi;
    HANDLE ready;

    GetModuleFileNameW(NULL, path, MAX_PATH);
    swprintf(cmd, ARRAYSIZE(cmd), L"\"%s\" quick", path);
    if (!CreateProcessW(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi)) return 2;
    CloseHandle(pi.hThread);
    WaitForSingleObject(pi.hProcess, INFINITE);
    /* keep pi.hProcess open. After wineserver's kill timer for the ended quick process has
     * run out (it holds a reference for up to about a second), that handle is the only
     * reference left to it. */
    Sleep(2000);

    ready = OpenEventW(EVENT_MODIFY_STATE, FALSE, READY_EVENT);
    if (!ready) return 3;
    SetEvent(ready);
    Sleep(INFINITE);
    return 0;
}

int wmain(int argc, WCHAR **argv)
{
    WCHAR cmd[MAX_PATH + 32], path[MAX_PATH];
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
    STARTUPINFOW si = {sizeof(si)};
    PROCESS_INFORMATION pi;
    HANDLE job, ready;
    DWORD wait, code = 0;

    if (argc > 1 && !wcscmp(argv[1], L"quick")) return 0;
    if (argc > 1 && !wcscmp(argv[1], L"holder")) return holder();

    ready = CreateEventW(NULL, TRUE, FALSE, READY_EVENT);
    job = CreateJobObjectW(NULL, NULL);
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!ready || !job || !SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof(limits)))
    {
        printf("job-terminate: setup failed (%lu)\n", GetLastError());
        return 1;
    }

    GetModuleFileNameW(NULL, path, MAX_PATH);
    swprintf(cmd, ARRAYSIZE(cmd), L"\"%s\" holder", path);
    if (!CreateProcessW(NULL, cmd, NULL, NULL, FALSE, CREATE_SUSPENDED, NULL, NULL, &si, &pi) ||
        !AssignProcessToJobObject(job, pi.hProcess))
    {
        printf("job-terminate: could not start the holder (%lu)\n", GetLastError());
        return 1;
    }
    ResumeThread(pi.hThread);
    CloseHandle(pi.hThread);

    if (WaitForSingleObject(ready, 20000) != WAIT_OBJECT_0)
    {
        printf("job-terminate: holder not ready\n");
        TerminateProcess(pi.hProcess, 1);
        return 1;
    }

    CloseHandle(job);  /* last handle: kill on close ends the job */
    wait = WaitForSingleObject(pi.hProcess, 10000);
    GetExitCodeProcess(pi.hProcess, &code);

    /* a fresh request: fails if wineserver has gone */
    if (wait == WAIT_OBJECT_0 && CreateEventW(NULL, FALSE, FALSE, NULL))
        printf("job-terminate: ok\n");
    else
        printf("job-terminate: FAILED (wait %lu, holder exit code %lu, error %lu)\n", wait, code, GetLastError());
    fflush(stdout);
    return 0;
}
