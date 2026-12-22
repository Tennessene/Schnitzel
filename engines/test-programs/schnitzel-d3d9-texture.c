/*
 * schnitzel-d3d9-texture.c: draws a texture with Direct3D 9, once per kind of pixel shader.
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 *
 * DXVK 1.10 declares every texture of a Direct3D 9 pixel shader twice (normal and depth compare,
 * with one binding). MoltenVK's shader translator lost the second one's sampler when it used Metal
 * argument buffers, so such shaders didn't compile and TrackMania Nations Forever had no text
 * (SCHNITZEL_PLAN.md, December 21, 2026). schnitzel-d3d-test.c has no textures and passed.
 *
 *   i686-w64-mingw32-gcc -O2 -static schnitzel-d3d9-texture.c -o tex.exe -ld3d9 -luuid
 *
 * The texture is 0x336699. Prints one line per shader; exit code 42 if every pixel is right.
 */

#define COBJMACROS
#include <stdio.h>
#include <windows.h>
#include <d3d9.h>

/* def-free shaders, assembled by hand: "texld r0, t0, s0; mov oC0, r0" and ps_1_4's "texld r0, t0". */
static const DWORD ps_2_0[] = {
    0xffff0200,
    0x0200001f, 0x80000000, 0xb0030000, /* dcl t0.xy */
    0x0200001f, 0x90000000, 0xa00f0800, /* dcl_2d s0 */
    0x03000042, 0x800f0000, 0xb0e40000, 0xa0e40800, /* texld r0, t0, s0 */
    0x02000001, 0x800f0800, 0x80e40000, /* mov oC0, r0 */
    0x0000ffff};
static const DWORD ps_1_4[] = {
    0xffff0104,
    0x00000042, 0x80070000, 0xb0e40000, /* texld r0, t0 */
    0x0000ffff};

static LRESULT CALLBACK proc(HWND w, UINT m, WPARAM a, LPARAM b) { return DefWindowProcA(w, m, a, b); }

int main(void)
{
    static const struct { const char *name; const DWORD *code; } shaders[] =
        {{"fixed", NULL}, {"ps_1_4", ps_1_4}, {"ps_2_0", ps_2_0}};
    static const struct { float x, y, z, w, u, v; } quad[] =
        {{0, 0, 0, 1, 0, 0}, {64, 0, 0, 1, 1, 0}, {0, 64, 0, 1, 0, 1}, {64, 64, 0, 1, 1, 1}};
    WNDCLASSA class = {0};
    D3DPRESENT_PARAMETERS pp = {0};
    IDirect3D9 *d3d = Direct3DCreate9(D3D_SDK_VERSION);
    IDirect3DDevice9 *device;
    IDirect3DTexture9 *texture;
    IDirect3DSurface9 *target, *copy;
    D3DLOCKED_RECT rect;
    unsigned int i, x, y, failed = 0;
    HRESULT hr;

    setvbuf(stdout, NULL, _IONBF, 0);
    class.lpfnWndProc = proc;
    class.lpszClassName = "tex";
    RegisterClassA(&class);
    pp.Windowed = TRUE;
    pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
    pp.BackBufferFormat = D3DFMT_X8R8G8B8;
    pp.BackBufferWidth = pp.BackBufferHeight = 64;
    pp.hDeviceWindow = CreateWindowA("tex", "tex", WS_POPUP | WS_VISIBLE, 0, 0, 64, 64, NULL, NULL, NULL, NULL);
    if (!d3d || FAILED(hr = IDirect3D9_CreateDevice(d3d, 0, D3DDEVTYPE_HAL, pp.hDeviceWindow,
                                                    D3DCREATE_HARDWARE_VERTEXPROCESSING, &pp, &device)))
        return printf("no device\n"), 1;
    IDirect3DDevice9_CreateTexture(device, 8, 8, 1, 0, D3DFMT_A8R8G8B8, D3DPOOL_MANAGED, &texture, NULL);
    IDirect3DTexture9_LockRect(texture, 0, &rect, NULL, 0);
    for (y = 0; y < 8; y++) for (x = 0; x < 8; x++) ((DWORD *)((char *)rect.pBits + y * rect.Pitch))[x] = 0xff336699;
    IDirect3DTexture9_UnlockRect(texture, 0);

    for (i = 0; i < sizeof(shaders) / sizeof(shaders[0]); i++)
    {
        IDirect3DPixelShader9 *shader = NULL;
        DWORD pixel = 0;
        int frame;

        if (shaders[i].code && FAILED(hr = IDirect3DDevice9_CreatePixelShader(device, shaders[i].code, &shader)))
        {
            printf("%s: CreatePixelShader %#lx\n", shaders[i].name, (unsigned long)hr);
            failed++;
            continue;
        }
        IDirect3DDevice9_GetRenderTarget(device, 0, &target);
        IDirect3DDevice9_CreateOffscreenPlainSurface(device, 64, 64, D3DFMT_X8R8G8B8, D3DPOOL_SYSTEMMEM, &copy, NULL);
        /* DXVK may skip a draw while its pipeline is still compiling. */
        for (frame = 0; frame < 100 && (pixel & 0xffffff) != 0x336699; frame++)
        {
            IDirect3DDevice9_Clear(device, 0, NULL, D3DCLEAR_TARGET, 0xffff00ff, 1, 0);
            IDirect3DDevice9_BeginScene(device);
            IDirect3DDevice9_SetFVF(device, D3DFVF_XYZRHW | D3DFVF_TEX1);
            IDirect3DDevice9_SetTexture(device, 0, (IDirect3DBaseTexture9 *)texture);
            IDirect3DDevice9_SetPixelShader(device, shader);
            IDirect3DDevice9_DrawPrimitiveUP(device, D3DPT_TRIANGLESTRIP, 2, quad, sizeof(quad[0]));
            IDirect3DDevice9_EndScene(device);
            IDirect3DDevice9_GetRenderTargetData(device, target, copy);
            if (SUCCEEDED(IDirect3DSurface9_LockRect(copy, &rect, NULL, D3DLOCK_READONLY)))
            {
                pixel = ((DWORD *)((char *)rect.pBits + 32 * rect.Pitch))[32];
                IDirect3DSurface9_UnlockRect(copy);
            }
            Sleep(10);
        }
        IDirect3DSurface9_Release(copy);
        IDirect3DSurface9_Release(target);
        if ((pixel & 0xffffff) != 0x336699) failed++;
        printf("%s: %s pixel=%06lx\n", shaders[i].name, (pixel & 0xffffff) == 0x336699 ? "ok" : "FAIL",
               (unsigned long)(pixel & 0xffffff));
    }
    return failed ? 1 : 42;
}
