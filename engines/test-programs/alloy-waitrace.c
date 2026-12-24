/* From Alloy by Flake (https://github.com/FlakeIdea/alloy), Tests/engine/waitrace.c at commit fc6c8a2, unchanged below.
 * GNU General Public License v3.0. */
/* Wait stress test for msync: waiter threads compete for an auto-reset event that a setter signals with short,
 * varying gaps, waiting on {quit, event} with WaitForMultipleObjects or alertably on the event alone (which also
 * waits on the thread's APC object). Before patches/wine/0015 the wineserver kept a wait-list entry for most of these
 * waits and printed "msync: warn: node memory pool exhausted" for each one past its pool.
 *
 *   waitrace.exe [seconds (20)] [waiter threads (4)]
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static HANDLE ev, quit;
static volatile LONG stop;
static volatile LONG64 waits;

static DWORD WINAPI setter(void *arg)
{
    unsigned x = 1;
    while (!stop)
    {
        volatile int spin;
        SetEvent(ev);
        x = x * 1103515245 + 12345;
        for (spin = 0; spin < (int)((x >> 16) & 4095); spin++);
    }
    return 0;
}

static DWORD WINAPI waiter(void *arg)
{
    HANDLE objs[2] = { quit, ev };
    while (!stop)
    {
        if ((INT_PTR)arg & 1) WaitForMultipleObjects(2, objs, FALSE, 50);
        else WaitForSingleObjectEx(ev, 50, TRUE);
        InterlockedIncrement64(&waits);
    }
    return 0;
}

int main(int argc, char **argv)
{
    int seconds = argc > 1 ? atoi(argv[1]) : 20, n = argc > 2 ? atoi(argv[2]) : 4, i;

    if (n < 1) n = 1;
    if (n > 64) n = 64;
    HANDLE t[65];

    ev = CreateEventW(NULL, FALSE, FALSE, NULL);
    quit = CreateEventW(NULL, TRUE, FALSE, NULL);
    t[0] = CreateThread(NULL, 0, setter, NULL, 0, NULL);
    for (i = 1; i <= n; i++) t[i] = CreateThread(NULL, 0, waiter, (void *)(INT_PTR)i, 0, NULL);
    Sleep(seconds * 1000);
    stop = 1;
    SetEvent(quit);
    { DWORD s0 = GetTickCount(); WaitForMultipleObjects(n + 1, t, TRUE, INFINITE);
    printf("waits %lld, threads joined in %lu ms\n", (long long)waits, (unsigned long)(GetTickCount() - s0)); }
    fflush(stdout);
    return 0;
}
