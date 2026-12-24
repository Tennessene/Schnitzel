/*
 * schnitzel-registry-save.c: how long programs stop while wineserver saves the registry.
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 *
 * wineserver writes every changed registry branch to disk each 30 seconds and answers nobody
 * meanwhile. Since Wine patch 0010 (from Alloy) a child process writes it. This program keeps the
 * registry changing, asks the server something all the time, and prints the longest waits.
 *
 *   x86_64-w64-mingw32-gcc -O2 -static schnitzel-registry-save.c -o regsave.exe -ladvapi32
 *
 * Usage: regsave.exe [SECONDS [KEYS]] (70, 20000). Keys are made first, so the registry is as big as
 * one with Steam in it. The last number written is printed: after Wine has quit, and also after
 * the next save, system.reg must have it (HKLM\Software\SchnitzelTest, "Last").
 */

#include <stdio.h>
#include <stdlib.h>
#include <windows.h>

int main(int argc, char **argv)
{
    int seconds = argc > 1 ? atoi(argv[1]) : 70, keys = argc > 2 ? atoi(argv[2]) : 20000, i, over = 0;
    LARGE_INTEGER freq, begin, a, b, last_write = {0};
    double longest[5] = {0}, ms;
    DWORD count = 0;
    HKEY root, key;
    char name[64], text[128];

    if (RegCreateKeyA(HKEY_LOCAL_MACHINE, "Software\\SchnitzelTest", &root)) return 1;
    memset(text, 'x', sizeof(text) - 1);
    text[sizeof(text) - 1] = 0;
    for (i = 0; i < keys; i++)
    {
        sprintf(name, "Filler\\%d", i);
        if (RegCreateKeyA(root, name, &key)) return 1;
        RegSetValueExA(key, "Value", 0, REG_SZ, (BYTE *)text, sizeof(text));
        RegCloseKey(key);
    }
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&begin);
    do
    {
        HANDLE event;
        QueryPerformanceCounter(&a);
        if ((event = CreateEventA(NULL, FALSE, FALSE, NULL))) CloseHandle(event);
        QueryPerformanceCounter(&b);
        ms = (b.QuadPart - a.QuadPart) * 1000.0 / freq.QuadPart;
        if (ms > 5) over++;
        for (i = 0; i < 5; i++)
            if (ms > longest[i])
            {
                memmove(longest + i + 1, longest + i, (4 - i) * sizeof(*longest));
                longest[i] = ms;
                break;
            }
        if ((b.QuadPart - last_write.QuadPart) * 10 > freq.QuadPart)
        {
            count++;
            RegSetValueExA(root, "Last", 0, REG_DWORD, (BYTE *)&count, sizeof(count));
            last_write = b;
        }
        Sleep(1);
    } while (b.QuadPart - begin.QuadPart < seconds * freq.QuadPart);
    printf("longest waits %.1f %.1f %.1f %.1f %.1f ms, %d over 5 ms, last value 0x%08lx\n",
           longest[0], longest[1], longest[2], longest[3], longest[4], over, count);
    fflush(stdout);
    RegCloseKey(root);
    return 42;
}
