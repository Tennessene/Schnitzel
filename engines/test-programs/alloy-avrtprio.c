/* From Alloy by Flake (https://github.com/FlakeIdea/alloy), Tests/engine/avrtprio.c at commit fc6c8a2, unchanged below.
 * GNU General Public License v3.0. */
/* avrtprio: engine test. A thread that registers with Windows' multimedia scheduler as "Pro Audio" must run above
 * normal priority while registered, and get its old priority back afterwards. In Wine these calls were stubs, so
 * audio engines' feeding threads stayed at normal priority and a busy processor starved the sound. */
#include <windows.h>
#include <stdio.h>

typedef HANDLE (WINAPI *SetChar)(const WCHAR *, DWORD *);
typedef BOOL (WINAPI *Revert)(HANDLE);
typedef BOOL (WINAPI *SetPrio)(HANDLE, int);

int main(void) {
    HMODULE avrt = LoadLibraryA("avrt.dll");
    SetChar set = avrt ? (SetChar)GetProcAddress(avrt, "AvSetMmThreadCharacteristicsW") : NULL;
    Revert revert = avrt ? (Revert)GetProcAddress(avrt, "AvRevertMmThreadCharacteristics") : NULL;
    SetPrio prio = avrt ? (SetPrio)GetProcAddress(avrt, "AvSetMmThreadPriority") : NULL;
    if (!set || !revert || !prio) { printf("RESULT: FAIL avrt.dll functions missing\n"); return 1; }
    int before = GetThreadPriority(GetCurrentThread());
    DWORD index = 0;
    HANDLE task = set(L"Pro Audio", &index);
    int during = GetThreadPriority(GetCurrentThread());
    prio(task, 0 /* AVRT_PRIORITY_NORMAL */);
    int normal = GetThreadPriority(GetCurrentThread());
    revert(task);
    int after = GetThreadPriority(GetCurrentThread());
    HANDLE games = set(L"Games", &index);
    int game = GetThreadPriority(GetCurrentThread());
    revert(games);
    printf("before %d, as Pro Audio %d, after AvSetMmThreadPriority(normal) %d, reverted %d, as Games %d\n", before, during, normal, after, game);
    int ok = task && during > before && during >= THREAD_PRIORITY_HIGHEST && normal == during && after == before && game > before
             && GetThreadPriority(GetCurrentThread()) == before;
    printf(ok ? "RESULT: PASS\n" : "RESULT: FAIL the registered thread's priority is %d (normal is %d)\n", during, before);
    fflush(stdout);
    return 0;
}
