/* From Alloy by Flake (https://github.com/FlakeIdea/alloy), Tests/engine/xaprio.cpp at commit fc6c8a2, unchanged below.
 * GNU General Public License v3.0. */
// xaprio: engine test. XAudio2's mixing thread must run at time-critical priority, as Wine's DirectSound and audio
// client threads do. FAudio (Wine's XAudio2) started it at normal priority and its priority call was empty, so a
// busy game (loading, compiling shaders) starved the sound: stutter and looping in XAudio2/XACT games.
// Prints the highest priority among this process's threads once a mastering voice exists.
#include <windows.h>
#include <xaudio2.h>
#include <tlhelp32.h>
#include <stdio.h>

int main() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    IXAudio2 *xa = nullptr;
    HRESULT hr = XAudio2Create(&xa, 0, XAUDIO2_DEFAULT_PROCESSOR);
    if (FAILED(hr)) { printf("RESULT: SKIP XAudio2Create %08lx\n", (unsigned long)hr); return 0; }
    IXAudio2MasteringVoice *mv = nullptr;
    hr = xa->CreateMasteringVoice(&mv);
    if (FAILED(hr)) { printf("RESULT: SKIP no audio device (%08lx)\n", (unsigned long)hr); return 0; }
    Sleep(700);
    typedef HRESULT (WINAPI *GetDesc)(HANDLE, PWSTR *);
    GetDesc get_desc = (GetDesc)GetProcAddress(GetModuleHandleA("kernel32.dll"), "GetThreadDescription");
    int mixer = -100, count = 0;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    THREADENTRY32 te; te.dwSize = sizeof te;
    for (BOOL ok = Thread32First(snap, &te); ok; ok = Thread32Next(snap, &te)) {
        if (te.th32OwnerProcessID != GetCurrentProcessId()) continue;
        HANDLE h = OpenThread(THREAD_QUERY_LIMITED_INFORMATION | THREAD_QUERY_INFORMATION, FALSE, te.th32ThreadID);
        if (!h) continue;
        PWSTR name = nullptr;
        int p = GetThreadPriority(h);
        if (get_desc && SUCCEEDED(get_desc(h, &name)) && name) {
            printf("thread %04lx priority %d name %ls\n", te.th32ThreadID, p, name);
            if (wcsstr(name, L"FAudio_AudioClientThread")) mixer = p;
            LocalFree(name);
        }
        CloseHandle(h);
        count++;
    }
    if (mixer == -100) printf("RESULT: SKIP no thread named FAudio_AudioClientThread among %d (not Wine's XAudio2?)\n", count);
    else printf(mixer >= THREAD_PRIORITY_TIME_CRITICAL ? "RESULT: PASS mixing thread priority %d\n" : "RESULT: FAIL the mixing thread runs at priority %d, not time critical\n", mixer);
    fflush(stdout);
    return 0;
}
