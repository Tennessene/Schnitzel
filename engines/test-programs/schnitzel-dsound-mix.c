/*
 * schnitzel-dsound-mix.c: how much processor time Wine's DirectSound mixer needs.
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 *
 * A 32-bit DLL that computes in x87 is slow under Rosetta, which calculates that number format in
 * software: TrackMania Nations Forever's sound crackled and the game lagged (SCHNITZEL_PLAN.md,
 * December 21, 2026). Plays quiet tones in several looping buffers whose rate differs from the
 * output's, so the mixer has to resample each one, and measures the time the process uses.
 *
 *   i686-w64-mingw32-gcc -O2 -static schnitzel-dsound-mix.c -o mix.exe -ldsound -ldxguid -luuid -lm
 *
 * Usage: mix.exe [BUFFERS [SECONDS]] (16, 8). Prints the load in percent of one core.
 * Exit code 42 if the sound played all along, 1 if not.
 */

#define COBJMACROS
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <windows.h>
#include <dsound.h>

#define MAX_BUFFERS 64
#define RATE 22050

static double cpu_seconds(void)
{
    FILETIME c, e, k, u;
    ULARGE_INTEGER a, b;
    GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &u);
    a.LowPart = k.dwLowDateTime; a.HighPart = k.dwHighDateTime;
    b.LowPart = u.dwLowDateTime; b.HighPart = u.dwHighDateTime;
    return (a.QuadPart + b.QuadPart) / 1e7;
}

int main(int argc, char **argv)
{
    int count = argc > 1 ? atoi(argv[1]) : 16, seconds = argc > 2 ? atoi(argv[2]) : 8, i, moved = 0;
    WAVEFORMATEX format = {WAVE_FORMAT_PCM, 2, RATE, RATE * 4, 4, 16, 0};
    DSBUFFERDESC desc = {sizeof(desc), DSBCAPS_GLOBALFOCUS | DSBCAPS_CTRLVOLUME, RATE * 4, 0, &format};
    IDirectSoundBuffer *buffers[MAX_BUFFERS];
    IDirectSound8 *ds;
    double cpu, load;
    DWORD start, wall;
    HRESULT hr;

    if (count < 1 || count > MAX_BUFFERS || seconds < 1) return 1;
    if (FAILED(hr = DirectSoundCreate8(NULL, &ds, NULL)))
    {
        printf("DirectSoundCreate8 failed: %#lx\n", hr);
        return 1;
    }
    IDirectSound8_SetCooperativeLevel(ds, GetDesktopWindow(), DSSCL_PRIORITY);
    for (i = 0; i < count; i++)
    {
        short *data;
        DWORD size, n;
        if (FAILED(hr = IDirectSound8_CreateSoundBuffer(ds, &desc, &buffers[i], NULL))
            || FAILED(hr = IDirectSoundBuffer_Lock(buffers[i], 0, 0, (void **)&data, &size, NULL, NULL,
                                                   DSBLOCK_ENTIREBUFFER)))
        {
            printf("buffer %d failed: %#lx\n", i, hr);
            return 1;
        }
        for (n = 0; n < size / 4; n++)
            data[2 * n] = data[2 * n + 1] = (short)(200 * sin(n * 6.283185307 * (200 + 20 * i) / RATE));
        IDirectSoundBuffer_Unlock(buffers[i], data, size, NULL, 0);
        IDirectSoundBuffer_SetVolume(buffers[i], -3000);
        IDirectSoundBuffer_Play(buffers[i], 0, 0, DSBPLAY_LOOPING);
    }
    Sleep(1000);
    cpu = cpu_seconds();
    start = GetTickCount();
    for (i = 0; i < seconds * 4; i++)
    {
        DWORD before, after;
        IDirectSoundBuffer_GetCurrentPosition(buffers[0], &before, NULL);
        Sleep(250);
        IDirectSoundBuffer_GetCurrentPosition(buffers[0], &after, NULL);
        if (before != after) moved++;
    }
    wall = GetTickCount() - start;
    load = (cpu_seconds() - cpu) * 100000 / wall;
    printf("%d buffers: %.1f%% of one core, position moved %d of %d times\n", count, load, moved, seconds * 4);
    fflush(stdout);
    return moved >= seconds * 4 - 1 ? 42 : 1;
}
