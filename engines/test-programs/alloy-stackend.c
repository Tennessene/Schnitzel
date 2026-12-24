/* From Alloy by Flake (https://github.com/FlakeIdea/alloy), Tests/engine/stackend.c at commit fc6c8a2, unchanged below.
 * GNU General Public License v3.0. */
/* stackend: engine test. A thread runs out of stack completely (so deep that the overflow can't even be reported).
 * Windows ends the process. Wine ended only the thread, so a program whose thread held a lock at that moment froze
 * for ever (GTA San Andreas reports: "loader_section wait timed out"). Passes when the process is gone before the
 * main thread's wait ends; prints RESULT: FAIL when the process is still alive. */
#include <windows.h>
#include <stdio.h>

static volatile int sink;
static int recurse(int n) {
    volatile char pad[512];
    pad[0] = (char)n;
    sink += pad[0];
    return recurse(n + 1) + pad[0];
}
static LONG WINAPI swallow(EXCEPTION_POINTERS *e) {
    /* keep handling the overflow with more recursion, so the last page is used up too */
    return recurse(0) ? EXCEPTION_CONTINUE_SEARCH : EXCEPTION_CONTINUE_SEARCH;
}
static DWORD WINAPI worker(void *arg) { SetUnhandledExceptionFilter(swallow); return recurse(0); }

int main(void) {
    printf("started\n"); fflush(stdout);
    HANDLE t = CreateThread(NULL, 64 * 1024, worker, NULL, 0, NULL);
    WaitForSingleObject(t, 6000);
    Sleep(1500);
    printf("RESULT: FAIL the process is still alive after its thread ran out of stack\n"); fflush(stdout);
    return 0;
}
