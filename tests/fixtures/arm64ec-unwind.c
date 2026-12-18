/* SPDX-License-Identifier: LGPL-2.1-or-later
 * Compile Wine's actual call_seh_handlers() on the host. Feed it the results of
 * single unwind steps; no real stack overflow, guest code or large trace needed. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef uint64_t ULONG64, ULONG_PTR, DWORD64;
typedef uint32_t DWORD, NTSTATUS;
typedef struct { DWORD ExceptionFlags; } EXCEPTION_RECORD;
typedef struct { DWORD ContextFlags; ULONG64 Pc, Sp; } CONTEXT;
typedef union {
    CONTEXT AMD64_Context;
    struct { DWORD ContextFlags; ULONG64 Pc, Sp; };
} ARM64EC_NT_CONTEXT;
typedef struct frame { struct frame *Prev; void *Handler; } EXCEPTION_REGISTRATION_RECORD;
typedef struct { char Buffer[16]; } DISPATCHER_CONTEXT_NONVOLREG_ARM64;
typedef int UNWIND_HISTORY_TABLE;
typedef struct {
    ULONG64 TargetPc, ControlPc, EstablisherFrame;
    int ControlPcIsUnwound;
    void *ContextRecord, *HistoryTable, *NonVolatileRegisters, *FunctionEntry, *LanguageHandler;
} DISPATCHER_CONTEXT_ARM64EC;
static struct { struct { EXCEPTION_REGISTRATION_RECORD *ExceptionList; ULONG64 StackBase; } Tib; } teb;
#define NtCurrentTeb() (&teb)
#define is_valid_frame(p) ((p) != 0)
#define is_valid_arm64ec_frame(p) (!((p) & 7))
#define TRACE(...) ((void)0)
#define ERR(...) ((void)0)
#define WARN(...) ((void)0)
#define RtlVirtualUnwind(...) ((void)frame, abort())
#define call_seh_handler(...) ExceptionContinueExecution
enum { ExceptionContinueExecution, ExceptionContinueSearch, ExceptionNestedException, ExceptionCollidedUnwind };
enum { STATUS_SUCCESS, STATUS_UNHANDLED_EXCEPTION, STATUS_INVALID_DISPOSITION,
       STATUS_NONCONTINUABLE_EXCEPTION, STEP_LIMIT };
enum { UNW_FLAG_EHANDLER = 1, EXCEPTION_NONCONTINUABLE = 1, EXCEPTION_STACK_INVALID = 8,
       EXCEPTION_NESTED_CALL = 16, CONTEXT_UNWOUND_TO_CALL = 0x20000000 };

enum scenario { STALLED, LEAF_RETURN, RECURSION, FIRST_LOOKUP, HANDLER, END, ERROR_STATUS };
static enum scenario scenario;
static int steps;

static NTSTATUS virtual_unwind(int type, DISPATCHER_CONTEXT_ARM64EC *dispatch, ARM64EC_NT_CONTEXT *ctx)
{
    if (type != UNW_FLAG_EHANDLER) abort();
    if (++steps > 4) return STEP_LIMIT; /* also bounds the test on an unpatched tree */
    dispatch->ControlPc = ctx->Pc;
    dispatch->ControlPcIsUnwound = !!(ctx->ContextFlags & CONTEXT_UNWOUND_TO_CALL);
    dispatch->EstablisherFrame = ctx->Sp;
    dispatch->LanguageHandler = dispatch->FunctionEntry = NULL;
    ctx->ContextFlags |= CONTEXT_UNWOUND_TO_CALL;
    if (scenario == ERROR_STATUS) return STATUS_INVALID_DISPOSITION;
    if (scenario == END) dispatch->EstablisherFrame = 0;
    else if (scenario == HANDLER || (scenario != STALLED && steps == 2))
        dispatch->LanguageHandler = dispatch->FunctionEntry = &teb;
    else if (scenario == LEAF_RETURN) ctx->Pc += 16; /* SP alone does not identify a frame */
    else if (scenario == RECURSION) ctx->Sp += 16;   /* same return PC in a different frame */
    /* STALLED: no entry, PC already equals LR, unchanged stack. FIRST_LOOKUP:
     * the next search will use a different lookup PC as the unwound flag just changed. */
    return STATUS_SUCCESS;
}

/* @implementation */

static int check(enum scenario test, const char *name, NTSTATUS expected, DWORD flags, int count)
{
    CONTEXT start = {test == FIRST_LOOKUP ? 0 : CONTEXT_UNWOUND_TO_CALL, 0x4100, 0x8000};
    EXCEPTION_RECORD record = {test == STALLED ? EXCEPTION_NONCONTINUABLE : 0};
    scenario = test;
    steps = 0;
    NTSTATUS status = call_seh_handlers(&record, &start);
    if (status == expected && record.ExceptionFlags == flags && steps == count) return 0;
    fprintf(stderr, "%s: status=%u flags=%u steps=%d%s\n", name, status, record.ExceptionFlags,
            steps, status == STEP_LIMIT ? " (step limit reached)" : "");
    return 1;
}

int main(void)
{
    int failed = 0;
    failed += check(STALLED, "stalled leaf", STATUS_UNHANDLED_EXCEPTION,
                    EXCEPTION_NONCONTINUABLE | EXCEPTION_STACK_INVALID, 1);
    failed += check(LEAF_RETURN, "leaf return", STATUS_SUCCESS, 0, 2);
    failed += check(RECURSION, "same PC, new SP", STATUS_SUCCESS, 0, 2);
    failed += check(FIRST_LOOKUP, "first lookup", STATUS_SUCCESS, 0, 2);
    failed += check(HANDLER, "frame with handler", STATUS_SUCCESS, 0, 1);
    failed += check(END, "end of stack", STATUS_UNHANDLED_EXCEPTION, 0, 1);
    failed += check(ERROR_STATUS, "unwind error", STATUS_INVALID_DISPOSITION, 0, 1);
    if (!failed) puts("arm64ec-unwind: ok (7 cases)");
    return failed != 0;
}
