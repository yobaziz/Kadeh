// Çok ekranlı deneme: seçilen ekranda çerçevesiz tam ekran DX11 sahnesi çizer, gördüğü ekranları ve tıklamaları yazar.
// Kullanım: ekran.exe <saniye> <ekran: 0 yerleşimde en soldaki> [yük] [tasi]
// yük: piksel başına döngü sayısı, ekran kartını yormak için. tasi: sürenin yarısında öbür ekrana geçer.
// ekran.exe kayit: ilk ekranın kayıtlı boyunu bilerek yanlış (en büyük kip) yazar ve çıkar.
#define UNICODE
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <algorithm>

static const char *kShader = R"(
cbuffer C : register(b0) { float time; float load; float2 size; };
float4 vs(uint i : SV_VertexID) : SV_Position { return float4(float2((i << 1) & 2, i & 2) * float2(2, -2) + float2(-1, 1), 0, 1); }
float4 ps(float4 p : SV_Position) : SV_Target {
    float2 q = p.xy / size.y; float n = 0;
    for (int i = 0; i < (int)load; i++) n += sin(q.x * 40 + n + i) * cos(q.y * 40 - n);
    // Soldan sağa kayan dikey çubuklar: takılan ya da kaybolan kare gözle görülür. Üstte tek piksellik çizgiler: netlik.
    float bar = step(0.5, frac(q.x * 3 - time * 0.5));
    if (p.y < size.y * 0.15) return float4(fmod(floor(p.x), 2).xxx, 1);
    return float4(bar * 0.7 + 0.1, 0.25 + n * 1e-4, 1 - bar * 0.7, 1);
})";

static void check(HRESULT hr, const char *step) {
    if (SUCCEEDED(hr)) return;
    printf("HATA: %s (0x%08lx)\n", step, (unsigned long)hr);
    ExitProcess(1);
}

static BOOL CALLBACK add(HMONITOR, HDC, RECT *r, LPARAM list) { ((std::vector<RECT> *)list)->push_back(*r); return TRUE; }

static LRESULT CALLBACK proc(HWND w, UINT m, WPARAM a, LPARAM l) {
    if (m == WM_LBUTTONDOWN) printf("TIK %d,%d\n", (short)LOWORD(l), (short)HIWORD(l));
    if (m == WM_DESTROY) PostQuitMessage(0);
    return DefWindowProc(w, m, a, l);
}

int WINAPI WinMain(HINSTANCE me, HINSTANCE, LPSTR, int) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    if (__argc > 1 && !strcmp(__argv[1], "kayit")) {
        DEVMODEW mode = {}, most = {};
        mode.dmSize = sizeof(mode);
        for (DWORD i = 0; EnumDisplaySettingsW(L"\\\\.\\DISPLAY1", i, &mode); i++) if (mode.dmPelsHeight > most.dmPelsHeight) most = mode;
        most.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT;
        printf("KAYIT %ld\n", ChangeDisplaySettingsExW(L"\\\\.\\DISPLAY1", &most, nullptr, CDS_UPDATEREGISTRY | CDS_NORESET, nullptr));
        return 0;
    }
    int seconds = __argc > 1 ? atoi(__argv[1]) : 5, which = __argc > 2 ? atoi(__argv[2]) : 0;
    float load = __argc > 3 ? (float)atof(__argv[3]) : 0;
    bool move = __argc > 4 && !strcmp(__argv[4], "tasi");
    std::vector<RECT> screens;
    EnumDisplayMonitors(nullptr, nullptr, add, (LPARAM)&screens);
    std::sort(screens.begin(), screens.end(), [](const RECT &a, const RECT &b) { return a.left < b.left; });
    for (size_t i = 0; i < screens.size(); i++)
        printf("ekran %d: %ld,%ld %ldx%ld\n", (int)i, screens[i].left, screens[i].top, screens[i].right - screens[i].left, screens[i].bottom - screens[i].top);
    which %= (int)screens.size();
    RECT r = screens[which];
    WNDCLASS c = {};
    c.lpfnWndProc = proc; c.hInstance = me; c.lpszClassName = L"ekran"; c.hCursor = LoadCursor(nullptr, IDC_ARROW);
    RegisterClass(&c);
    HWND window = CreateWindow(L"ekran", L"Kadeh ekran denemesi", WS_POPUP | WS_VISIBLE, r.left, r.top, r.right - r.left, r.bottom - r.top, nullptr, nullptr, me, nullptr);
    SetForegroundWindow(window);

    DXGI_SWAP_CHAIN_DESC sd = {};
    sd.BufferCount = 2;
    sd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sd.OutputWindow = window;
    sd.SampleDesc.Count = 1;
    sd.Windowed = TRUE;
    sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    IDXGISwapChain *swap; ID3D11Device *dev; ID3D11DeviceContext *ctx;
    check(D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION, &sd, &swap, &dev, nullptr, &ctx), "acilis");
    ID3DBlob *vb, *pb;
    check(D3DCompile(kShader, strlen(kShader), nullptr, nullptr, nullptr, "vs", "vs_5_0", 0, 0, &vb, nullptr), "vs");
    check(D3DCompile(kShader, strlen(kShader), nullptr, nullptr, nullptr, "ps", "ps_5_0", 0, 0, &pb, nullptr), "ps");
    ID3D11VertexShader *vs; ID3D11PixelShader *ps;
    check(dev->CreateVertexShader(vb->GetBufferPointer(), vb->GetBufferSize(), nullptr, &vs), "vs");
    check(dev->CreatePixelShader(pb->GetBufferPointer(), pb->GetBufferSize(), nullptr, &ps), "ps");
    D3D11_BUFFER_DESC bd = {16, D3D11_USAGE_DEFAULT, D3D11_BIND_CONSTANT_BUFFER, 0, 0, 0};
    ID3D11Buffer *cb;
    check(dev->CreateBuffer(&bd, nullptr, &cb), "buffer");

    ID3D11RenderTargetView *rtv = nullptr;
    D3D11_TEXTURE2D_DESC td = {};
    ULONGLONG start = GetTickCount64();
    int frames = 0;
    for (MSG msg;;) {
        while (PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) return 0;
            TranslateMessage(&msg);
            DispatchMessage(&msg);
        }
        float time = (GetTickCount64() - start) / 1000.0f;
        if (time > seconds) break;
        if (move && time > seconds / 2.0f) {
            move = false;
            r = screens[(which + 1) % screens.size()];
            SetWindowPos(window, nullptr, r.left, r.top, r.right - r.left, r.bottom - r.top, SWP_NOZORDER);
            printf("tasindi\n");
        }
        RECT now;
        GetClientRect(window, &now);
        if (!rtv || now.right != (LONG)td.Width || now.bottom != (LONG)td.Height) {
            if (rtv) { rtv->Release(); ctx->ClearState(); check(swap->ResizeBuffers(0, now.right, now.bottom, DXGI_FORMAT_UNKNOWN, 0), "ResizeBuffers"); }
            ID3D11Texture2D *back;
            check(swap->GetBuffer(0, __uuidof(ID3D11Texture2D), (void **)&back), "GetBuffer");
            back->GetDesc(&td);
            check(dev->CreateRenderTargetView(back, nullptr, &rtv), "rtv");
            back->Release();
            printf("cizim %ux%u\n", td.Width, td.Height);
        }
        float values[4] = {time, load, (float)td.Width, (float)td.Height};
        ctx->UpdateSubresource(cb, 0, nullptr, values, 0, 0);
        D3D11_VIEWPORT vp = {0, 0, (float)td.Width, (float)td.Height, 0, 1};
        ctx->OMSetRenderTargets(1, &rtv, nullptr);
        ctx->RSSetViewports(1, &vp);
        ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ctx->VSSetShader(vs, nullptr, 0);
        ctx->PSSetShader(ps, nullptr, 0);
        ctx->PSSetConstantBuffers(0, 1, &cb);
        ctx->Draw(3, 0);
        check(swap->Present(0, 0), "Present");
        frames++;
    }
    printf("%d kare: TAMAM\n", frames);
    return 0;
}
