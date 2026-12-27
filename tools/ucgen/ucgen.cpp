// DX11 deneme programı: koyu mavi zeminde dönen renkli bir üçgen çizer.
// "ucgen.exe 120" 120 kare çizip kapanır ve ortadaki rengi kontrol eder.
// "ucgen.exe 120 yabanci" pencereyi açar, içine çizmesi için ikinci bir süreç başlatır.
// "ucgen.exe 120 kucult" yabanci gibi, ama pencere bir ara küçültülüp geri getirilir; çizim o sırada da sürer.
// "ucgen.exe 120 yenile" kucult gibi, ama çizen süreç pencere küçükken görüntüyü baştan kurar ve durur (Steam gibi).
// "ucgen.exe 120 dogrudan" aynısı, ama alt pencere açmadan doğrudan ötekinin penceresine çizer (Steam gibi).
#define UNICODE
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>

static const char *kShader = R"(
cbuffer C : register(b0) { float angle; float3 pad; };
struct V { float4 p : SV_Position; float3 c : COLOR; };
V vs(uint i : SV_VertexID) {
    float a = angle + i * 2.0943951;
    V v;
    v.p = float4(sin(a) * 0.7, cos(a) * 0.7, 0, 1);
    v.c = float3(i == 0, i == 1, i == 2);
    return v;
}
float4 ps(V v) : SV_Target { return float4(v.c, 1); }
)";

static void check(HRESULT hr, const char *step) {
    if (SUCCEEDED(hr)) return;
    fprintf(stderr, "HATA: %s (0x%08lx)\n", step, (unsigned long)hr);
    ExitProcess(1);
}

static LRESULT CALLBACK proc(HWND w, UINT m, WPARAM a, LPARAM b) {
    if (m == WM_DESTROY) { PostQuitMessage(0); return 0; }
    return DefWindowProc(w, m, a, b);
}

static ID3DBlob *compile(const char *entry, const char *target) {
    ID3DBlob *code = nullptr, *error = nullptr;
    HRESULT hr = D3DCompile(kShader, strlen(kShader), nullptr, nullptr, nullptr, entry, target, 0, 0, &code, &error);
    if (error) fprintf(stderr, "%s\n", (char *)error->GetBufferPointer());
    check(hr, "shader derleme");
    return code;
}

int main(int argc, char **argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    int limit = argc > 1 ? atoi(argv[1]) : 0;

    WNDCLASS wc = {};
    wc.lpfnWndProc = proc;
    wc.hInstance = GetModuleHandle(nullptr);
    wc.lpszClassName = L"ucgen";
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    RegisterClass(&wc);
    bool foreign = argc > 2 && (!strcmp(argv[2], "yabanci") || !strcmp(argv[2], "kucult") || !strcmp(argv[2], "yenile") || !strcmp(argv[2], "dogrudan"));
    HWND parent = argc > 3 ? (HWND)(ULONG_PTR)strtoull(argv[3], nullptr, 10) : nullptr;
    HWND window = parent && !strcmp(argv[2], "ic-dogrudan") ? parent : parent
        ? CreateWindow(L"ucgen", L"", WS_CHILD | WS_VISIBLE, 80, 60, 400, 300, parent, nullptr, wc.hInstance, nullptr)
        : CreateWindow(L"ucgen", L"DX11 ucgen", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                               100, 100, 640, 480, nullptr, nullptr, wc.hInstance, nullptr);
    if (foreign) {
        char self[MAX_PATH], line[MAX_PATH + 64];
        GetModuleFileNameA(nullptr, self, MAX_PATH);
        snprintf(line, sizeof(line), "\"%s\" %d %s %llu", self, limit,
                 !strcmp(argv[2], "dogrudan") ? "ic-dogrudan" : !strcmp(argv[2], "yenile") ? "ic-yenile" : "ic", (unsigned long long)(ULONG_PTR)window);
        STARTUPINFOA si = {sizeof(si)};
        PROCESS_INFORMATION pi;
        if (!CreateProcessA(nullptr, line, nullptr, nullptr, TRUE, 0, nullptr, nullptr, &si, &pi)) return 3;
        bool renew = !strcmp(argv[2], "yenile");
        if (renew || !strcmp(argv[2], "kucult")) {
            SetTimer(window, 1, 2000, nullptr);
            SetTimer(window, 2, renew ? 5000 : 3000, nullptr);
        }
        for (MSG msg;;) {
            if (MsgWaitForMultipleObjects(1, &pi.hProcess, FALSE, INFINITE, QS_ALLINPUT) == WAIT_OBJECT_0) break;
            while (PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) {
                if (msg.message == WM_QUIT) { TerminateProcess(pi.hProcess, 0); return 0; }
                if (msg.message == WM_TIMER && msg.hwnd == window) {
                    KillTimer(window, msg.wParam);
                    ShowWindow(window, msg.wParam == 1 ? SW_MINIMIZE : SW_RESTORE);
                }
                TranslateMessage(&msg);
                DispatchMessage(&msg);
            }
        }
        DWORD code = 3;
        GetExitCodeProcess(pi.hProcess, &code);
        return (int)code;
    }
    RECT r;
    GetClientRect(window, &r);

    DXGI_SWAP_CHAIN_DESC sd = {};
    sd.BufferCount = 2;
    sd.BufferDesc.Width = r.right;
    sd.BufferDesc.Height = r.bottom;
    // UCGEN_10BIT: Unreal oyunları gibi 10 bit renk
    sd.BufferDesc.Format = getenv("UCGEN_10BIT") ? DXGI_FORMAT_R10G10B10A2_UNORM : DXGI_FORMAT_R8G8B8A8_UNORM;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sd.OutputWindow = window;
    sd.SampleDesc.Count = 1;
    sd.Windowed = TRUE;
    sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    IDXGISwapChain *swap; ID3D11Device *dev; ID3D11DeviceContext *ctx;
    D3D_FEATURE_LEVEL level;
    check(D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0,
                                        D3D11_SDK_VERSION, &sd, &swap, &dev, &level, &ctx), "D3D11 acilisi");
    IDXGIDevice *dxgi; IDXGIAdapter *adapter; DXGI_ADAPTER_DESC desc;
    dev->QueryInterface(__uuidof(IDXGIDevice), (void **)&dxgi);
    dxgi->GetAdapter(&adapter);
    adapter->GetDesc(&desc);
    printf("Ekran karti: %ls\nDirectX seviyesi: %x\n", desc.Description, level);

    ID3D11Texture2D *back; ID3D11RenderTargetView *rtv;
    check(swap->GetBuffer(0, __uuidof(ID3D11Texture2D), (void **)&back), "GetBuffer");
    check(dev->CreateRenderTargetView(back, nullptr, &rtv), "RenderTargetView");
    ID3DBlob *vb = compile("vs", "vs_5_0"), *pb = compile("ps", "ps_5_0");
    ID3D11VertexShader *vs; ID3D11PixelShader *ps;
    check(dev->CreateVertexShader(vb->GetBufferPointer(), vb->GetBufferSize(), nullptr, &vs), "vertex shader");
    check(dev->CreatePixelShader(pb->GetBufferPointer(), pb->GetBufferSize(), nullptr, &ps), "pixel shader");
    D3D11_BUFFER_DESC bd = {16, D3D11_USAGE_DEFAULT, D3D11_BIND_CONSTANT_BUFFER, 0, 0, 0};
    ID3D11Buffer *cb;
    check(dev->CreateBuffer(&bd, nullptr, &cb), "buffer");

    D3D11_TEXTURE2D_DESC td;
    back->GetDesc(&td);
    td.Usage = D3D11_USAGE_STAGING; td.BindFlags = 0; td.CPUAccessFlags = D3D11_CPU_ACCESS_READ; td.MiscFlags = 0;
    ID3D11Texture2D *copy;
    check(dev->CreateTexture2D(&td, nullptr, &copy), "kontrol dokusu");

    DWORD start = GetTickCount();
    int frame = 0;
    bool renew = parent && !strcmp(argv[2], "ic-yenile");
    for (MSG msg;;) {
        while (PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) { printf("%d kare cizildi\n", frame); return 0; }
            TranslateMessage(&msg);
            DispatchMessage(&msg);
        }
        if (renew && IsIconic(parent)) {
            renew = false;
            ctx->ClearState();
            rtv->Release(); back->Release(); swap->Release();
            ctx->Flush();
            IDXGIFactory *factory;
            check(adapter->GetParent(__uuidof(IDXGIFactory), (void **)&factory), "factory");
            check(factory->CreateSwapChain(dev, &sd, &swap), "ikinci swapchain");
            check(swap->GetBuffer(0, __uuidof(ID3D11Texture2D), (void **)&back), "GetBuffer");
            check(dev->CreateRenderTargetView(back, nullptr, &rtv), "RenderTargetView");
            printf("Goruntu bastan kuruldu\n");
            while (IsIconic(parent)) Sleep(20);
        }
        float c[4] = {(GetTickCount() - start) / 1000.0f};
        ctx->UpdateSubresource(cb, 0, nullptr, c, 0, 0);
        const float bg[4] = {0.05f, 0.1f, 0.3f, 1};
        D3D11_VIEWPORT vp = {0, 0, (float)td.Width, (float)td.Height, 0, 1};
        ctx->OMSetRenderTargets(1, &rtv, nullptr);
        ctx->RSSetViewports(1, &vp);
        ctx->ClearRenderTargetView(rtv, bg);
        ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ctx->VSSetShader(vs, nullptr, 0);
        ctx->VSSetConstantBuffers(0, 1, &cb);
        ctx->PSSetShader(ps, nullptr, 0);
        ctx->Draw(3, 0);
        frame++;
        bool last = limit && frame >= limit;
        if (last) ctx->CopyResource(copy, back);
        check(swap->Present(1, 0), "Present");
        if (last) {
            D3D11_MAPPED_SUBRESOURCE m;
            check(ctx->Map(copy, 0, D3D11_MAP_READ, 0, &m), "Map");
            unsigned char *corner = (unsigned char *)m.pData;
            unsigned char *mid = corner + m.RowPitch * (td.Height / 2) + 4 * (td.Width / 2);
            printf("Kose rengi: %d,%d,%d  Orta renk: %d,%d,%d\n", corner[0], corner[1], corner[2], mid[0], mid[1], mid[2]);
            bool ok = corner[2] > 60 && corner[0] < 30 && mid[0] > 60 && mid[1] > 60 && mid[2] > 60;
            printf("%d kare, %lu ms: %s\n", frame, GetTickCount() - start, ok ? "TAMAM" : "RENK YANLIS");
            return ok ? 0 : 2;
        }
    }
}
