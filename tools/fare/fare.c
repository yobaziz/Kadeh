// Tam ekran boş pencere: gördüğü ekran boyunu ve gelen fare olaylarını yazar, <saniye> sonra kapanır.
// "Büyütme" açıkken farenin doğru yere düştüğünü sınamak için. Kullanım: fare.exe <saniye>
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
static FILE *out;
static LRESULT CALLBACK proc(HWND w, UINT m, WPARAM a, LPARAM l) {
    if (m == WM_MOUSEMOVE || m == WM_LBUTTONDOWN) {
        POINT c;
        GetCursorPos(&c);
        fprintf(out, "%s %d,%d imlec %ld,%ld\n", m == WM_MOUSEMOVE ? "hareket" : "TIK", (short)LOWORD(l), (short)HIWORD(l), (long)c.x, (long)c.y);
        fflush(out);
    }
    if (m == WM_TIMER) PostQuitMessage(0);
    return DefWindowProcA(w, m, a, l);
}
int WINAPI WinMain(HINSTANCE me, HINSTANCE x, LPSTR args, int show) {
    out = stdout;
    WNDCLASSA c = {.lpfnWndProc = proc, .hInstance = me, .lpszClassName = "fare", .hbrBackground = (HBRUSH)(COLOR_WINDOW + 1), .hCursor = LoadCursorA(0, (LPCSTR)IDC_ARROW)};
    RegisterClassA(&c);
    int w = GetSystemMetrics(SM_CXSCREEN), h = GetSystemMetrics(SM_CYSCREEN);
    fprintf(out, "ekran %dx%d\n", w, h);
    fflush(out);
    HWND win = CreateWindowExA(WS_EX_TOPMOST, "fare", "fare", WS_POPUP | WS_VISIBLE, 0, 0, w, h, 0, 0, me, 0);
    SetForegroundWindow(win);
    SetTimer(win, 1, atoi(args) * 1000, 0);
    MSG m;
    while (GetMessageA(&m, 0, 0, 0) > 0) DispatchMessageA(&m);
    return 0;
}
