/*
 * schnitzel-frame-pacing.c: presents full screen with a given sync interval and a Sleep() per frame.
 *
 * schnitzel-frame-pacing.exe 0 14 10 full acts like GTA V's loading screens (no sync interval,
 * about 60 frames per second). With Metal HUD on, the run log has each frame's interval. Nothing
 * may cover the window, or macOS evens the frames out by itself. Needs D3DMetal, so not for CI:
 *   x86_64-w64-mingw32-gcc -O1 schnitzel-frame-pacing.c -o pacing.exe -ld3d11 -ldxgi -luuid
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 */
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#define COBJMACROS
#include <d3d11.h>
#include <stdlib.h>
int main(int n,char**v){SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);int sync=atoi(v[1]),sl=atoi(v[2]),secs=atoi(v[3]);WNDCLASSA w={0};w.lpfnWndProc=DefWindowProcA;w.lpszClassName="p";RegisterClassA(&w);int W=GetSystemMetrics(0),H=GetSystemMetrics(1);HWND h=CreateWindowA("p","p",WS_POPUP|WS_VISIBLE,0,0,W,H,0,0,0,0);
DXGI_SWAP_CHAIN_DESC q={0};IDXGISwapChain*s;ID3D11Device*d;ID3D11DeviceContext*c;ID3D11Texture2D*t;ID3D11RenderTargetView*r;q.BufferCount=2;q.BufferDesc.Format=DXGI_FORMAT_R8G8B8A8_UNORM;q.BufferUsage=DXGI_USAGE_RENDER_TARGET_OUTPUT;q.OutputWindow=h;q.SampleDesc.Count=1;q.Windowed=TRUE;
if(FAILED(D3D11CreateDeviceAndSwapChain(0,D3D_DRIVER_TYPE_HARDWARE,0,0,0,0,D3D11_SDK_VERSION,&q,&s,&d,0,&c)))return 2;IDXGISwapChain_GetBuffer(s,0,&IID_ID3D11Texture2D,(void**)&t);ID3D11Device_CreateRenderTargetView(d,(ID3D11Resource*)t,0,&r);
SetForegroundWindow(h);if(n>4)IDXGISwapChain_SetFullscreenState(s,TRUE,0);DWORD e=GetTickCount()+secs*1000;int i=0;while(GetTickCount()<e){MSG m;while(PeekMessageA(&m,0,0,0,PM_REMOVE))DispatchMessageA(&m);float k=(i++%120)/120.f,col[4]={k,.2f,.4f,1};ID3D11DeviceContext_OMSetRenderTargets(c,1,&r,0);ID3D11DeviceContext_ClearRenderTargetView(c,r,col);IDXGISwapChain_Present(s,sync,0);if(sl)Sleep(sl);}return 0;}
