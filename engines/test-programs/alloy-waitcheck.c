/* From Alloy by Flake (https://github.com/FlakeIdea/alloy), Tests/engine/waitcheck.c at commit fc6c8a2, unchanged below.
 * GNU General Public License v3.0. */
/* Correctness check for msync waits: semaphore tokens are neither lost nor duplicated, a mutex taken through
 * multi-object waits keeps a counter exact, and APCs reach alertable waits. Prints PASS or FAIL. */
#include <windows.h>
#include <stdio.h>

#define PRODUCERS 2
#define CONSUMERS 4
#define PER_PRODUCER 200000
#define MUTEX_THREADS 4
#define MUTEX_ROUNDS 100000

static HANDLE sem, done, mtx, other;
static volatile LONG consumed, apcs;
static LONG counter;

static DWORD WINAPI producer(void *arg)
{
    int i;
    for (i = 0; i < PER_PRODUCER; i++) ReleaseSemaphore(sem, 1, NULL);
    return 0;
}

static DWORD WINAPI consumer(void *arg)
{
    HANDLE objs[2] = { done, sem };
    for (;;)
    {
        DWORD r = (INT_PTR)arg & 1 ? WaitForMultipleObjects(2, objs, FALSE, INFINITE)
                                   : WaitForMultipleObjectsEx(2, objs, FALSE, INFINITE, TRUE);
        if (r == WAIT_OBJECT_0 + 1) InterlockedIncrement(&consumed);
        else if (r == WAIT_OBJECT_0) return 0;
    }
}

static DWORD WINAPI locker(void *arg)
{
    HANDLE objs[2] = { other, mtx };
    int i;
    for (i = 0; i < MUTEX_ROUNDS; i++)
    {
        if (WaitForMultipleObjects(2, objs, FALSE, INFINITE) != WAIT_OBJECT_0 + 1) return 1;
        counter++;
        ReleaseMutex(mtx);
    }
    return 0;
}

static void CALLBACK apc(ULONG_PTR p) { InterlockedIncrement(&apcs); }

static DWORD WINAPI sleeper(void *arg)
{
    while (apcs < 1000) WaitForSingleObjectEx(other, INFINITE, TRUE);
    return 0;
}

int main(void)
{
    HANDLE p[PRODUCERS], c[CONSUMERS], m[MUTEX_THREADS], s;
    int i, ok = 1;
    LONG expected = PRODUCERS * PER_PRODUCER, prev;

    sem = CreateSemaphoreW(NULL, 0, 0x7fffffff, NULL);
    done = CreateEventW(NULL, TRUE, FALSE, NULL);
    mtx = CreateMutexW(NULL, FALSE, NULL);
    other = CreateEventW(NULL, TRUE, FALSE, NULL);

    for (i = 0; i < CONSUMERS; i++) c[i] = CreateThread(NULL, 0, consumer, (void *)(INT_PTR)i, 0, NULL);
    for (i = 0; i < PRODUCERS; i++) p[i] = CreateThread(NULL, 0, producer, NULL, 0, NULL);
    WaitForMultipleObjects(PRODUCERS, p, TRUE, INFINITE);
    while (consumed < expected) Sleep(10);
    Sleep(200);
    SetEvent(done);
    WaitForMultipleObjects(CONSUMERS, c, TRUE, INFINITE);
    prev = 0; ReleaseSemaphore(sem, 1, &prev);
    printf("semaphore: consumed %ld of %ld, left over %ld\n", consumed, expected, prev);
    if (consumed != expected || prev != 0) ok = 0;

    for (i = 0; i < MUTEX_THREADS; i++) m[i] = CreateThread(NULL, 0, locker, NULL, 0, NULL);
    WaitForMultipleObjects(MUTEX_THREADS, m, TRUE, INFINITE);
    printf("mutex: counter %ld of %d\n", counter, MUTEX_THREADS * MUTEX_ROUNDS);
    if (counter != MUTEX_THREADS * MUTEX_ROUNDS) ok = 0;

    s = CreateThread(NULL, 0, sleeper, NULL, 0, NULL);
    for (i = 0; i < 1000; i++) { QueueUserAPC(apc, s, 0); if (!(i % 50)) Sleep(1); }
    if (WaitForSingleObject(s, 10000) != WAIT_OBJECT_0) ok = 0;
    printf("apc: delivered %ld of 1000\n", apcs);
    if (apcs != 1000) ok = 0;

    printf("%s\n", ok ? "PASS" : "FAIL");
    fflush(stdout);
    return !ok;
}
