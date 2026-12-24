/*
 * schnitzel-x87-check.c: what x87 calculations give, and how long they take.
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 *
 * Run it with and without x87sidecar (Wine patch 0020): every "=" line has to be the same, the
 * time shorter. The precision is set to 53 bits first, as in every Windows program; "extended" uses
 * 64 bits, where x87sidecar is known to round to 53, so that line may differ.
 *
 *   i686-w64-mingw32-gcc -O2 -mno-sse -mfpmath=387 -static schnitzel-x87-check.c -o x87.exe -lm
 */

#include <float.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <windows.h>

static unsigned int hash;

static void add(double value)
{
    unsigned char bytes[8];
    int i;
    memcpy(bytes, &value, 8);
    for (i = 0; i < 8; i++) hash = (hash ^ bytes[i]) * 16777619u;
}

static void show(const char *name)
{
    printf("= %-10s %08x\n", name, hash);
    hash = 2166136261u;
}

int main(void)
{
    static float in[4096], out[4096];
    volatile double x;
    double sum;
    LARGE_INTEGER a, b, f;
    int i, j;

    hash = 2166136261u;
    _controlfp(_PC_53, _MCW_PC);
    for (i = 1; i < 20000; i++) { x = i * 0.37; add(x * 1.1 + 3.0 / x - x * x); }
    show("basic");
    for (i = 1; i < 20000; i++) { x = i * 0.013; add(sqrt(x)); add(fabs(-x)); add(floor(x)); }
    show("roots");
    for (i = 1; i < 20000; i++) { x = i * 0.0021; add((float)sin(x)); add((float)cos(x)); add((float)atan2(x, 3)); }
    show("angles");
    for (i = 1; i < 20000; i++) { x = i * 0.0007; add((float)exp(x)); add((float)log(x)); add((float)pow(x, 1.7)); }
    show("powers");
    for (i = -20000; i < 20000; i++) { x = i * 0.25; add((int)x); add((long long)(x * 1e6)); add(lrint(x)); }
    show("integers");
    for (i = 0; i < 4096; i++) in[i] = (float)((i * 7919 % 2001) - 1000) / 1000;
    QueryPerformanceFrequency(&f);
    QueryPerformanceCounter(&a);
    for (j = 0; j < 400; j++)
        for (i = 64; i < 4096; i++)
        {
            /* a filter, as sound mixers have it */
            float s = in[i] * 0.5f + in[i - 1] * 0.25f - in[i - 2] * 0.125f + in[i - 63] * 0.0625f;
            out[i] = s + out[i - 1] * 0.3f;
        }
    QueryPerformanceCounter(&b);
    for (i = 64, sum = 0; i < 4096; i++) { add(out[i]); sum += out[i]; }
    add(sum);
    show("filter");
    printf("filter took %.1f ms\n", (b.QuadPart - a.QuadPart) * 1000.0 / f.QuadPart);
    _controlfp(_PC_64, _MCW_PC);
    { long double l = 1.0L; for (i = 1; i < 2000; i++) l = l * 1.0000001L + 1.0L / i; add((double)l); }
    printf("extended     %08x\n", hash);
    fflush(stdout);
    return 42;
}
