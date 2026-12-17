/*
 * schnitzel-load-test.c: loads Wine's Direct3D DLLs and starts GStreamer, for the engine
 * release checks.
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 *
 * Built twice with MinGW-w64 GCC, as a 32-bit (i686) and a 64-bit (x86_64) program. Loading
 * a DLL also loads everything it imports, so this finds files that are in the engine but that
 * programs can't load (a vkd3d DLL without Wine's builtin marker isn't copied into the
 * prefix, and then no Direct3D DLL loads). Nothing is drawn, so it needs no GPU.
 *
 * Prints one line per check; the exit code is 42 only if all of them pass.
 */

#include <stdio.h>
#include <windows.h>

/* The exit code the check expects: not 0 or 1, so a crash or an early exit can't pass. */
#define SCHNITZEL_EXIT_CODE 42

/* libvkd3d-utils-1.dll imports the other two vkd3d DLLs; Wine's Direct3D DLLs import wined3d. */
static const char *const dlls[] =
{
    "libvkd3d-utils-1.dll", "wined3d.dll", "ddraw.dll", "d3d8.dll", "d3d9.dll", "dxgi.dll",
    "d3d10core.dll", "d3d11.dll", "d3d12.dll", "d3dcompiler_47.dll",
};

/* Wine's WAVE parser in winegstreamer.dll. DllGetClassObject starts GStreamer before it looks
 * at the class and fails with CLASS_E_CLASSNOTAVAILABLE if GStreamer doesn't start. */
static const GUID wave_parser = {0x3f839ec7, 0x5ea6, 0x49e1, {0x80, 0xc2, 0x1e, 0xa3, 0x00, 0xf8, 0xb0, 0xe0}};
static const GUID iid_class_factory = {0x00000001, 0x0000, 0x0000, {0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};

typedef HRESULT (WINAPI *get_class_object_fn)(const GUID *clsid, const GUID *iid, void **out);

static BOOL check_gstreamer(void)
{
    HMODULE module = LoadLibraryA("winegstreamer.dll");
    get_class_object_fn get_class_object;
    void *factory = NULL;
    HRESULT hr;

    if (!module)
    {
        printf("gstreamer: winegstreamer.dll doesn't load, error %lu\n", GetLastError());
        return FALSE;
    }
    get_class_object = (get_class_object_fn)(void *)GetProcAddress(module, "DllGetClassObject");
    if (!get_class_object)
    {
        printf("gstreamer: no DllGetClassObject\n");
        return FALSE;
    }
    hr = get_class_object(&wave_parser, &iid_class_factory, &factory);
    if (hr != S_OK || !factory)
    {
        printf("gstreamer: doesn't start, hr %#lx\n", (unsigned long)hr);
        return FALSE;
    }
    printf("gstreamer: ok\n");
    return TRUE;
}

int main(void)
{
    BOOL passed = TRUE;
    unsigned int i;

    for (i = 0; i < sizeof(dlls) / sizeof(dlls[0]); i++)
    {
        if (LoadLibraryA(dlls[i]))
        {
            printf("load %s: ok\n", dlls[i]);
        }
        else
        {
            printf("load %s: error %lu\n", dlls[i], GetLastError());
            passed = FALSE;
        }
        fflush(stdout);
    }
    if (!check_gstreamer()) passed = FALSE;
    fflush(stdout);
    return passed ? SCHNITZEL_EXIT_CODE : 1;
}
