/*
 * schnitzel-async-freed.c: frees the status block of a pending read just before the read ends.
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 *
 * Without Wine patch 0007 this crashes with "nested exception on signal stack", as Steam did when
 * it restarted after its first update (SCHNITZEL_PLAN.md). A thread starts a read on a named pipe
 * and then keeps computing, so Wine has to interrupt it to report the result. By then the main
 * thread has freed the memory the result goes to. Windows ignores that.
 *
 * It then does the same without freeing the memory: the result must still arrive there.
 *
 * Build it for i686 and x86_64 (Steam's own program is 32-bit). Exit code 42 if all is well.
 */

#include <stdio.h>
#include <windows.h>

/* Not 0 or 1, so a crash or an early exit can't pass. */
#define SCHNITZEL_EXIT_CODE 42
#define ROUNDS 20
/* What the reader returns at its own end. A thread that Wine ends after a fault has code 0. */
#define READER_DONE 7

struct round
{
    HANDLE pipe;
    OVERLAPPED *overlapped;
    char buffer[16];
    volatile LONG started, stop;
    DWORD error;
};

static DWORD WINAPI reader(void *arg)
{
    struct round *round = arg;

    if (!ReadFile(round->pipe, round->buffer, sizeof(round->buffer), NULL, round->overlapped))
        round->error = GetLastError();
    InterlockedExchange(&round->started, 1);
    /* No system calls here: only a thread that runs its own code is interrupted by a signal. */
    while (!round->stop) YieldProcessor();
    return READER_DONE;
}

static BOOL run(int number, BOOL free_it)
{
    struct round round = {0};
    HANDLE client, thread;
    DWORD written, code = 0, waited = 0;
    char name[64];
    BOOL ok = TRUE;

    snprintf(name, sizeof(name), "\\\\.\\pipe\\schnitzel-async-%lu-%d", GetCurrentProcessId(), number);
    round.pipe = CreateNamedPipeA(name, PIPE_ACCESS_INBOUND | FILE_FLAG_OVERLAPPED, PIPE_TYPE_BYTE, 1,
                                  4096, 4096, 0, NULL);
    client = CreateFileA(name, GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
    round.overlapped = VirtualAlloc(NULL, 4096, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
    if (round.pipe == INVALID_HANDLE_VALUE || client == INVALID_HANDLE_VALUE || !round.overlapped)
    {
        printf("round %d: setup failed, error %lu\n", number, GetLastError());
        return FALSE;
    }

    thread = CreateThread(NULL, 0, reader, &round, 0, NULL);
    while (!round.started) Sleep(1);
    if (round.error != ERROR_IO_PENDING)
    {
        printf("round %d: the read isn't pending, error %lu\n", number, round.error);
        ok = FALSE;
    }

    if (free_it) VirtualFree(round.overlapped, 0, MEM_RELEASE);
    WriteFile(client, "schnitzel", 9, &written, NULL);  /* ends the read */
    if (free_it) Sleep(50);
    else
    {
        while (*(volatile ULONG_PTR *)&round.overlapped->Internal == STATUS_PENDING && waited++ < 5000)
            Sleep(1);
        if (round.overlapped->Internal != 0 || round.overlapped->InternalHigh != 9)
        {
            printf("round %d: status %#lx, %lu bytes, expected 0 and 9\n", number,
                   (unsigned long)round.overlapped->Internal, (unsigned long)round.overlapped->InternalHigh);
            ok = FALSE;
        }
    }

    InterlockedExchange(&round.stop, 1);
    if (WaitForSingleObject(thread, 10000) != WAIT_OBJECT_0)
    {
        printf("round %d: the thread doesn't end\n", number);
        return FALSE;
    }
    if (!GetExitCodeThread(thread, &code) || code != READER_DONE)
    {
        printf("round %d: the thread was ended, code %#lx\n", number, code);
        ok = FALSE;
    }
    CloseHandle(thread);
    CloseHandle(client);
    CloseHandle(round.pipe);
    if (!free_it) VirtualFree(round.overlapped, 0, MEM_RELEASE);
    return ok;
}

int main(void)
{
    int i, failed = 0;

    setvbuf(stdout, NULL, _IONBF, 0);
    for (i = 0; i < ROUNDS; i++) if (!run(i, FALSE)) failed++;
    printf("status block kept: %d of %d failed\n", failed, ROUNDS);
    for (i = ROUNDS; i < 2 * ROUNDS; i++) if (!run(i, TRUE)) failed++;
    printf("status block freed too: %d of %d failed\n", failed, 2 * ROUNDS);
    return failed ? 1 : SCHNITZEL_EXIT_CODE;
}
