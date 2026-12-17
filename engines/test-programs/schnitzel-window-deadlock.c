/*
 * schnitzel-window-deadlock.c: opens and closes Direct3D 11 windows while two other threads draw.
 *
 * With D3DMetal and without Wine patch 0005, Wine's Mac driver deadlocks within seconds (the
 * GTA V freeze of December 17, 2026). Exit status: 0 finished, 2 no Direct3D device, 3 hang.
 * Needs a graphics chip and D3DMetal, so it runs on a Mac with a Pfanne on Auto, not in CI:
 *   x86_64-w64-mingw32-gcc -O1 schnitzel-window-deadlock.c -o deadlock.exe -ld3d11 -ldxgi -luuid
 *   schnitzel-cli run PFANNE deadlock.exe 300
 *
 * This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
 */
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <stdio.h>
static volatile LONG frames, rounds, stop;
static HWND win(int x){return CreateWindowA("t","t",WS_OVERLAPPEDWINDOW|WS_VISIBLE,x,100,240,180,0,0,0,0);}
static void pump(void){MSG m;while(PeekMessageA(&m,0,0,0,PM_REMOVE))DispatchMessageA(&m);}
static int chain(HWND h,IDXGISwapChain**s,ID3D11Device**d,ID3D11DeviceContext**c){DXGI_SWAP_CHAIN_DESC q={0};q.BufferCount=2;q.BufferDesc.Format=DXGI_FORMAT_R8G8B8A8_UNORM;q.BufferUsage=DXGI_USAGE_RENDER_TARGET_OUTPUT;q.OutputWindow=h;q.SampleDesc.Count=1;q.Windowed=TRUE;q.SwapEffect=DXGI_SWAP_EFFECT_DISCARD;
 return SUCCEEDED(D3D11CreateDeviceAndSwapChain(0,D3D_DRIVER_TYPE_HARDWARE,0,0,0,0,D3D11_SDK_VERSION,&q,s,d,0,c));}
static DWORD WINAPI draw(void*p){HWND h=win(400);IDXGISwapChain*s;ID3D11Device*d;ID3D11DeviceContext*c;if(!chain(h,&s,&d,&c)){printf("no device\n");fflush(stdout);ExitProcess(2);}while(!stop){pump();IDXGISwapChain_Present(s,0,0);frames++;}return 0;}
static DWORD WINAPI watch(void*p){LONG f=-1,r=-1;for(;;){Sleep(6000);if(stop)return 0;if(frames==f&&rounds==r){printf("HANG after %ld windows, %ld frames\n",r,f);fflush(stdout);TerminateProcess(GetCurrentProcess(),3);}f=frames;r=rounds;}}
int main(int n,char**v){WNDCLASSA w={0};int i,max=n>1?atoi(v[1]):300;w.lpfnWndProc=DefWindowProcA;w.lpszClassName="t";RegisterClassA(&w);HANDLE t[2];for(i=0;i<2;i++)t[i]=CreateThread(0,0,draw,0,0,0);CreateThread(0,0,watch,0,0,0);while(frames<10)Sleep(50);
 for(i=0;i<max;i++){HWND h=win(100);IDXGISwapChain*s;ID3D11Device*d;ID3D11DeviceContext*c;if(chain(h,&s,&d,&c)){IDXGISwapChain_Present(s,0,0);pump();IDXGISwapChain_Present(s,0,0);IDXGISwapChain_Release(s);ID3D11DeviceContext_Release(c);ID3D11Device_Release(d);}DestroyWindow(h);pump();rounds++;}
 stop=1;printf("done: %d windows, %ld frames\n",max,frames);fflush(stdout);ExitProcess(0);}
