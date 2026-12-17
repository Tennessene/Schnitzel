/*
 * schnitzel-d3d-test.c: a small Direct3D 9, 10 and 11 check for comparing graphics layers.
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 *
 * For each API it opens a window, draws one triangle that covers it in a known colour, reads
 * the centre pixel back and times 300 frames. Run it once with each set of DLLs (for example
 * Schnitzel's DXVK and CrossOver's, see SCHNITZEL_PLAN.md, "DXVK compiler") and compare.
 *
 * Output, one line per API:
 *   d3d11: ok adapter="..." pixel=336699 frames=300 ms=412
 *   d3d9: FAIL step=CreateDevice hr=0x8876086c
 * Exit code 0 when every API drew the right colour, 1 otherwise.
 *
 * Usage: schnitzel-d3d-test.exe [d3d9] [d3d10] [d3d11]   (default: all three)
 */

#define COBJMACROS
#define INITGUID
#include <stdio.h>
#include <string.h>
#include <windows.h>
#include <d3d9.h>
#include <d3d10.h>
#include <d3d11.h>
#include <d3dcompiler.h>

#define SIZE 256
#define FRAMES 300
/* The triangle's colour: 0x33, 0x66, 0x99. */
#define RED 0.2f
#define GREEN 0.4f
#define BLUE 0.6f

static const char shader_hlsl[] =
    "float4 vs(uint id : SV_VertexID) : SV_Position {\n"
    "    float2 p = float2((id << 1) & 2, id & 2);\n"
    "    return float4(p * float2(2, -2) + float2(-1, 1), 0, 1);\n"
    "}\n"
    "float4 ps() : SV_Target { return float4(0.2, 0.4, 0.6, 1); }\n";

typedef HRESULT (WINAPI *compile_fn)(const void *, SIZE_T, const char *, const D3D_SHADER_MACRO *,
                                     ID3DInclude *, const char *, const char *, UINT, UINT,
                                     ID3DBlob **, ID3DBlob **);

static HWND window;

static double now_ms(void)
{
    LARGE_INTEGER t, f;
    QueryPerformanceCounter(&t);
    QueryPerformanceFrequency(&f);
    return (double)t.QuadPart * 1000.0 / (double)f.QuadPart;
}

static void pump(void)
{
    MSG msg;
    while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) DispatchMessageA(&msg);
}

static int colour_ok(unsigned r, unsigned g, unsigned b)
{
    /* Allow rounding of 0.2, 0.4 and 0.6 to 8 bits. */
    return abs((int)r - 0x33) <= 1 && abs((int)g - 0x66) <= 1 && abs((int)b - 0x99) <= 1;
}

static int fail(const char *api, const char *step, HRESULT hr)
{
    printf("%s: FAIL step=%s hr=0x%08lx\n", api, step, (unsigned long)hr);
    fflush(stdout);
    return 0;
}

static ID3DBlob *compile(const char *entry, const char *target)
{
    static compile_fn d3d_compile;
    ID3DBlob *code = NULL, *errors = NULL;
    if (!d3d_compile) {
        HMODULE lib = LoadLibraryA("d3dcompiler_47.dll");
        if (!lib) return NULL;
        d3d_compile = (compile_fn)(void *)GetProcAddress(lib, "D3DCompile");
        if (!d3d_compile) return NULL;
    }
    if (FAILED(d3d_compile(shader_hlsl, sizeof(shader_hlsl) - 1, "schnitzel", NULL, NULL, entry,
                           target, 0, 0, &code, &errors))) {
        if (errors) {
            printf("shader error: %s\n", (const char *)ID3D10Blob_GetBufferPointer(errors));
            ID3D10Blob_Release(errors);
        }
        return NULL;
    }
    return code;
}

/* ---- Direct3D 11 ---- */

static int test_d3d11(void)
{
    DXGI_SWAP_CHAIN_DESC scd = {0};
    ID3D11Device *dev = NULL;
    ID3D11DeviceContext *ctx = NULL;
    IDXGISwapChain *swap = NULL;
    ID3D11Texture2D *back = NULL, *staging = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    ID3D11VertexShader *vs = NULL;
    ID3D11PixelShader *ps = NULL;
    ID3DBlob *vs_code, *ps_code;
    D3D11_TEXTURE2D_DESC td;
    D3D11_MAPPED_SUBRESOURCE map;
    D3D11_VIEWPORT vp = {0, 0, SIZE, SIZE, 0, 1};
    D3D_FEATURE_LEVEL level;
    const float clear[4] = {0, 0, 0, 1};
    IDXGIDevice *dxgi_dev;
    IDXGIAdapter *adapter;
    DXGI_ADAPTER_DESC ad = {0};
    unsigned char *px;
    double start, ms;
    HRESULT hr;
    int i, ok;

    scd.BufferCount = 2;
    scd.BufferDesc.Width = SIZE;
    scd.BufferDesc.Height = SIZE;
    scd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    scd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    scd.OutputWindow = window;
    scd.SampleDesc.Count = 1;
    scd.Windowed = TRUE;
    scd.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    hr = D3D11CreateDeviceAndSwapChain(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0,
                                       D3D11_SDK_VERSION, &scd, &swap, &dev, &level, &ctx);
    if (FAILED(hr)) return fail("d3d11", "CreateDeviceAndSwapChain", hr);
    if (SUCCEEDED(ID3D11Device_QueryInterface(dev, &IID_IDXGIDevice, (void **)&dxgi_dev))) {
        if (SUCCEEDED(IDXGIDevice_GetAdapter(dxgi_dev, &adapter))) {
            IDXGIAdapter_GetDesc(adapter, &ad);
            IDXGIAdapter_Release(adapter);
        }
        IDXGIDevice_Release(dxgi_dev);
    }
    if (FAILED(hr = IDXGISwapChain_GetBuffer(swap, 0, &IID_ID3D11Texture2D, (void **)&back)))
        return fail("d3d11", "GetBuffer", hr);
    if (FAILED(hr = ID3D11Device_CreateRenderTargetView(dev, (ID3D11Resource *)back, NULL, &rtv)))
        return fail("d3d11", "CreateRenderTargetView", hr);
    if (!(vs_code = compile("vs", "vs_4_0")) || !(ps_code = compile("ps", "ps_4_0")))
        return fail("d3d11", "D3DCompile", E_FAIL);
    ID3D11Device_CreateVertexShader(dev, ID3D10Blob_GetBufferPointer(vs_code), ID3D10Blob_GetBufferSize(vs_code), NULL, &vs);
    ID3D11Device_CreatePixelShader(dev, ID3D10Blob_GetBufferPointer(ps_code), ID3D10Blob_GetBufferSize(ps_code), NULL, &ps);
    if (!vs || !ps) return fail("d3d11", "CreateShader", E_FAIL);

    start = now_ms();
    for (i = 0; i < FRAMES; i++) {
        ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, &rtv, NULL);
        ID3D11DeviceContext_RSSetViewports(ctx, 1, &vp);
        ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, clear);
        ID3D11DeviceContext_IASetPrimitiveTopology(ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ID3D11DeviceContext_VSSetShader(ctx, vs, NULL, 0);
        ID3D11DeviceContext_PSSetShader(ctx, ps, NULL, 0);
        ID3D11DeviceContext_Draw(ctx, 3, 0);
        if (i < FRAMES - 1) IDXGISwapChain_Present(swap, 0, 0);
        pump();
    }
    ID3D11Texture2D_GetDesc(back, &td);
    td.Usage = D3D11_USAGE_STAGING;
    td.BindFlags = 0;
    td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    td.MiscFlags = 0;
    if (FAILED(hr = ID3D11Device_CreateTexture2D(dev, &td, NULL, &staging)))
        return fail("d3d11", "CreateTexture2D", hr);
    ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)staging, (ID3D11Resource *)back);
    if (FAILED(hr = ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &map)))
        return fail("d3d11", "Map", hr);
    ms = now_ms() - start;
    px = (unsigned char *)map.pData + (SIZE / 2) * map.RowPitch + (SIZE / 2) * 4;
    ok = colour_ok(px[0], px[1], px[2]);
    printf("d3d11: %s adapter=\"%ls\" level=0x%x pixel=%02x%02x%02x frames=%d ms=%.0f\n",
           ok ? "ok" : "FAIL", ad.Description, level, px[0], px[1], px[2], FRAMES, ms);
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)staging, 0);
    IDXGISwapChain_Present(swap, 0, 0);
    ID3D11Texture2D_Release(staging);
    ID3D11PixelShader_Release(ps);
    ID3D11VertexShader_Release(vs);
    ID3D11RenderTargetView_Release(rtv);
    ID3D11Texture2D_Release(back);
    ID3D11DeviceContext_Release(ctx);
    IDXGISwapChain_Release(swap);
    ID3D11Device_Release(dev);
    fflush(stdout);
    return ok;
}

/* ---- Direct3D 10 ---- */

static int test_d3d10(void)
{
    DXGI_SWAP_CHAIN_DESC scd = {0};
    ID3D10Device *dev = NULL;
    IDXGISwapChain *swap = NULL;
    ID3D10Texture2D *back = NULL, *staging = NULL;
    ID3D10RenderTargetView *rtv = NULL;
    ID3D10VertexShader *vs = NULL;
    ID3D10PixelShader *ps = NULL;
    ID3DBlob *vs_code, *ps_code;
    D3D10_TEXTURE2D_DESC td;
    D3D10_MAPPED_TEXTURE2D map;
    D3D10_VIEWPORT vp = {0, 0, SIZE, SIZE, 0, 1};
    const float clear[4] = {0, 0, 0, 1};
    unsigned char *px;
    double start, ms;
    HRESULT hr;
    int i, ok;

    scd.BufferCount = 2;
    scd.BufferDesc.Width = SIZE;
    scd.BufferDesc.Height = SIZE;
    scd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    scd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    scd.OutputWindow = window;
    scd.SampleDesc.Count = 1;
    scd.Windowed = TRUE;
    scd.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    hr = D3D10CreateDeviceAndSwapChain(NULL, D3D10_DRIVER_TYPE_HARDWARE, NULL, 0, D3D10_SDK_VERSION,
                                       &scd, &swap, &dev);
    if (FAILED(hr)) return fail("d3d10", "CreateDeviceAndSwapChain", hr);
    if (FAILED(hr = IDXGISwapChain_GetBuffer(swap, 0, &IID_ID3D10Texture2D, (void **)&back)))
        return fail("d3d10", "GetBuffer", hr);
    if (FAILED(hr = ID3D10Device_CreateRenderTargetView(dev, (ID3D10Resource *)back, NULL, &rtv)))
        return fail("d3d10", "CreateRenderTargetView", hr);
    if (!(vs_code = compile("vs", "vs_4_0")) || !(ps_code = compile("ps", "ps_4_0")))
        return fail("d3d10", "D3DCompile", E_FAIL);
    ID3D10Device_CreateVertexShader(dev, ID3D10Blob_GetBufferPointer(vs_code), ID3D10Blob_GetBufferSize(vs_code), &vs);
    ID3D10Device_CreatePixelShader(dev, ID3D10Blob_GetBufferPointer(ps_code), ID3D10Blob_GetBufferSize(ps_code), &ps);
    if (!vs || !ps) return fail("d3d10", "CreateShader", E_FAIL);

    start = now_ms();
    for (i = 0; i < FRAMES; i++) {
        ID3D10Device_OMSetRenderTargets(dev, 1, &rtv, NULL);
        ID3D10Device_RSSetViewports(dev, 1, &vp);
        ID3D10Device_ClearRenderTargetView(dev, rtv, clear);
        ID3D10Device_IASetPrimitiveTopology(dev, D3D10_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ID3D10Device_VSSetShader(dev, vs);
        ID3D10Device_PSSetShader(dev, ps);
        ID3D10Device_Draw(dev, 3, 0);
        if (i < FRAMES - 1) IDXGISwapChain_Present(swap, 0, 0);
        pump();
    }
    ID3D10Texture2D_GetDesc(back, &td);
    td.Usage = D3D10_USAGE_STAGING;
    td.BindFlags = 0;
    td.CPUAccessFlags = D3D10_CPU_ACCESS_READ;
    td.MiscFlags = 0;
    if (FAILED(hr = ID3D10Device_CreateTexture2D(dev, &td, NULL, &staging)))
        return fail("d3d10", "CreateTexture2D", hr);
    ID3D10Device_CopyResource(dev, (ID3D10Resource *)staging, (ID3D10Resource *)back);
    if (FAILED(hr = ID3D10Texture2D_Map(staging, 0, D3D10_MAP_READ, 0, &map)))
        return fail("d3d10", "Map", hr);
    ms = now_ms() - start;
    px = (unsigned char *)map.pData + (SIZE / 2) * map.RowPitch + (SIZE / 2) * 4;
    ok = colour_ok(px[0], px[1], px[2]);
    printf("d3d10: %s pixel=%02x%02x%02x frames=%d ms=%.0f\n", ok ? "ok" : "FAIL",
           px[0], px[1], px[2], FRAMES, ms);
    ID3D10Texture2D_Unmap(staging, 0);
    ID3D10Texture2D_Release(staging);
    ID3D10PixelShader_Release(ps);
    ID3D10VertexShader_Release(vs);
    ID3D10RenderTargetView_Release(rtv);
    ID3D10Texture2D_Release(back);
    IDXGISwapChain_Release(swap);
    ID3D10Device_Release(dev);
    fflush(stdout);
    return ok;
}

/* ---- Direct3D 9 ---- */

struct vertex9 { float x, y, z, rhw; DWORD colour; };

static int test_d3d9(void)
{
    IDirect3D9 *d3d;
    IDirect3DDevice9 *dev = NULL;
    IDirect3DSurface9 *rt = NULL, *copy = NULL;
    D3DPRESENT_PARAMETERS pp = {0};
    D3DADAPTER_IDENTIFIER9 id = {0};
    D3DLOCKED_RECT lr;
    const DWORD colour = D3DCOLOR_XRGB(0x33, 0x66, 0x99);
    struct vertex9 tri[3] = {
        {-1.0f, -1.0f, 0, 1, colour},
        {2.0f * SIZE, -1.0f, 0, 1, colour},
        {-1.0f, 2.0f * SIZE, 0, 1, colour},
    };
    unsigned char *px;
    double start, ms;
    HRESULT hr;
    int i, ok;

    if (!(d3d = Direct3DCreate9(D3D_SDK_VERSION))) return fail("d3d9", "Direct3DCreate9", E_FAIL);
    IDirect3D9_GetAdapterIdentifier(d3d, D3DADAPTER_DEFAULT, 0, &id);
    pp.Windowed = TRUE;
    pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
    pp.BackBufferFormat = D3DFMT_X8R8G8B8;
    pp.BackBufferWidth = SIZE;
    pp.BackBufferHeight = SIZE;
    pp.hDeviceWindow = window;
    pp.PresentationInterval = D3DPRESENT_INTERVAL_IMMEDIATE;
    hr = IDirect3D9_CreateDevice(d3d, D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, window,
                                 D3DCREATE_HARDWARE_VERTEXPROCESSING, &pp, &dev);
    if (FAILED(hr)) return fail("d3d9", "CreateDevice", hr);

    start = now_ms();
    for (i = 0; i < FRAMES; i++) {
        IDirect3DDevice9_Clear(dev, 0, NULL, D3DCLEAR_TARGET, D3DCOLOR_XRGB(0, 0, 0), 1.0f, 0);
        IDirect3DDevice9_BeginScene(dev);
        IDirect3DDevice9_SetFVF(dev, D3DFVF_XYZRHW | D3DFVF_DIFFUSE);
        IDirect3DDevice9_DrawPrimitiveUP(dev, D3DPT_TRIANGLELIST, 1, tri, sizeof(tri[0]));
        IDirect3DDevice9_EndScene(dev);
        if (i < FRAMES - 1) IDirect3DDevice9_Present(dev, NULL, NULL, NULL, NULL);
        pump();
    }
    if (FAILED(hr = IDirect3DDevice9_GetRenderTarget(dev, 0, &rt))) return fail("d3d9", "GetRenderTarget", hr);
    if (FAILED(hr = IDirect3DDevice9_CreateOffscreenPlainSurface(dev, SIZE, SIZE, D3DFMT_X8R8G8B8,
                                                                 D3DPOOL_SYSTEMMEM, &copy, NULL)))
        return fail("d3d9", "CreateOffscreenPlainSurface", hr);
    if (FAILED(hr = IDirect3DDevice9_GetRenderTargetData(dev, rt, copy)))
        return fail("d3d9", "GetRenderTargetData", hr);
    if (FAILED(hr = IDirect3DSurface9_LockRect(copy, &lr, NULL, D3DLOCK_READONLY)))
        return fail("d3d9", "LockRect", hr);
    ms = now_ms() - start;
    /* X8R8G8B8 is stored as B, G, R, X. */
    px = (unsigned char *)lr.pBits + (SIZE / 2) * lr.Pitch + (SIZE / 2) * 4;
    ok = colour_ok(px[2], px[1], px[0]);
    printf("d3d9: %s adapter=\"%s\" pixel=%02x%02x%02x frames=%d ms=%.0f\n", ok ? "ok" : "FAIL",
           id.Description, px[2], px[1], px[0], FRAMES, ms);
    IDirect3DSurface9_UnlockRect(copy);
    IDirect3DSurface9_Release(copy);
    IDirect3DSurface9_Release(rt);
    IDirect3DDevice9_Release(dev);
    IDirect3D9_Release(d3d);
    fflush(stdout);
    return ok;
}

int main(int argc, char **argv)
{
    WNDCLASSA wc = {0};
    RECT r = {0, 0, SIZE, SIZE};
    int all = argc < 2, ok = 1, i;

    wc.lpfnWndProc = DefWindowProcA;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.lpszClassName = "SchnitzelD3DTest";
    RegisterClassA(&wc);
    AdjustWindowRect(&r, WS_OVERLAPPEDWINDOW, FALSE);
    window = CreateWindowA(wc.lpszClassName, "Schnitzel D3D test", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                           CW_USEDEFAULT, CW_USEDEFAULT, r.right - r.left, r.bottom - r.top,
                           NULL, NULL, wc.hInstance, NULL);
    if (!window) {
        printf("FAIL step=CreateWindow\n");
        return 1;
    }
    pump();
    for (i = 1; i <= argc; i++) {
        const char *api = i < argc ? argv[i] : NULL;
        if (all && i == argc) {
            ok &= test_d3d9();
            ok &= test_d3d10();
            ok &= test_d3d11();
        } else if (api && !strcmp(api, "d3d9")) ok &= test_d3d9();
        else if (api && !strcmp(api, "d3d10")) ok &= test_d3d10();
        else if (api && !strcmp(api, "d3d11")) ok &= test_d3d11();
        else if (api) {
            printf("unknown API %s\n", api);
            ok = 0;
        }
    }
    DestroyWindow(window);
    return ok ? 0 : 1;
}
