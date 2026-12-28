// kadeh.dll: Apple'ın D3DMetal'ini Wine 11'e bağlayan adaptör. Her 64 bit programa en başta yüklenir
// (kernel32.dll içindeki "ntdll.dll" adı "kadeh.dll" yapılır; istenen her şey aynen ntdll'e aktarılır, bkz. kadeh.def).
//
// 1. Oyun, D3DMetal'in Mac kodunu doğrudan çağırır. İki dünya gs yazmacını farklı kullanır. Bu Wine kopyasında gs hep
//    Mac'in değerinde kalır; oyunun kodu Rosetta'ya tanıtılınca onun gs erişimlerini Rosetta Windows'a göre çevirir.
// 2. D3DMetal'in Windows dosyaları Wine 7'nin __wine_unix_call fonksiyonunu ister; Wine 11'de yerine bir işaretçi var.
// 3. Oyun başlamadan hemen önce ekranı ona gerçek pikselinde ya da "Büyütme" kadar küçük gösterir (kareyi tools/kopru büyütür).
// 4. Bir monitör takılıp çıkınca Wine'ın eskimiş ekran kaydını yeniletir (yalnızca masaüstü süreci explorer.exe'de).
#include <windows.h>
#include <winternl.h>

typedef LONG (WINAPI *unix_call_t)(ULONG64 handle, unsigned code, void *args);
NTSYSAPI LONG NTAPI LdrLoadDll(const WCHAR *, ULONG, const UNICODE_STRING *, HMODULE *);
NTSYSAPI LONG NTAPI RtlOpenCurrentUser(ULONG, HANDLE *);
NTSYSAPI LONG NTAPI NtCreateKey(HANDLE *, ACCESS_MASK, const OBJECT_ATTRIBUTES *, ULONG, const UNICODE_STRING *, ULONG, ULONG *);
NTSYSAPI LONG NTAPI NtSetValueKey(HANDLE, const UNICODE_STRING *, ULONG, ULONG, const void *, ULONG);
NTSYSAPI LONG NTAPI NtOpenKeyEx(HANDLE *, ACCESS_MASK, const OBJECT_ATTRIBUTES *, ULONG);
NTSYSAPI LONG NTAPI NtEnumerateKey(HANDLE, ULONG, int, void *, DWORD, DWORD *);
NTSYSAPI LONG NTAPI NtDeleteKey(HANDLE);
NTSYSAPI LONG NTAPI RtlCreateUserThread(HANDLE, void *, BOOLEAN, ULONG, SIZE_T, SIZE_T, void *, void *, HANDLE *, CLIENT_ID *);
NTSYSAPI LONG NTAPI NtFlushInstructionCache(HANDLE, const void *, SIZE_T);
NTSYSAPI LONG NTAPI LdrGetProcedureAddress(HMODULE, const ANSI_STRING *, ULONG, void **);
NTSYSAPI LONG NTAPI LdrRegisterDllNotification(ULONG, void *, void *, void **);
NTSYSAPI LONG NTAPI NtProtectVirtualMemory(HANDLE, void **, SIZE_T *, ULONG, ULONG *);
NTSYSAPI LONG NTAPI NtQueryVirtualMemory(HANDLE, const void *, int, void *, SIZE_T, SIZE_T *);

enum { kWineUnixFuncs = 1000 };                 // Wine: MemoryWineLoadUnixLib
enum { kAddRegion, kLoadBridge, kScreenPercent, kWaitScreens, kScreenSizes };               // kadeh.m içindeki sıra

static unix_call_t *dispatcher;
static ULONG64 self;
static char *own;
typedef HANDLE (WINAPI *create_thread_t)(SECURITY_ATTRIBUTES *, SIZE_T, LPTHREAD_START_ROUTINE, void *, DWORD, DWORD *);
static create_thread_t real_create_thread;

// Derleyici yapıları kopyalarken bunları ister; burada C kitaplığı yok.
void *memcpy(void *to, const void *from, SIZE_T size) { __movsb(to, from, size); return to; }
void *memset(void *to, int value, SIZE_T size) { __stosb(to, value, size); return to; }

LONG WINAPI unix_call(ULONG64 handle, unsigned code, void *args) { return (*dispatcher)(handle, code, args); }

static IMAGE_NT_HEADERS *headers(char *base) { return (void *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew); }
static HANDLE heap(void) { return ((HANDLE *)NtCurrentTeb()->ProcessEnvironmentBlock)[6]; }

static BOOL same(const char *a, const char *b) {
    while (*a && *a == *b) a++, b++;
    return *a == *b;
}
static BOOL named(const UNICODE_STRING *s, const char *name) {
    unsigned i, n = s->Length / 2;
    for (i = 0; i < n && name[i]; i++) if ((s->Buffer[i] | 0x20) != (name[i] | 0x20)) return FALSE;
    return i == n && !name[i];
}

// D3DMetal bir iş parçacığını Mac kodunda başlatır. Arada tanıtılmış kod (biz) olmazsa gs çevrilmez ve çöker.
struct start { LPTHREAD_START_ROUTINE entry; void *arg; };
static DWORD WINAPI trampoline(void *p) {
    struct start s = *(struct start *)p;
    RtlFreeHeap(heap(), 0, p);
    volatile DWORD result = s.entry(s.arg);
    return result;
}
static HANDLE WINAPI create_thread(SECURITY_ATTRIBUTES *sa, SIZE_T stack, LPTHREAD_START_ROUTINE entry, void *arg,
                                   DWORD flags, DWORD *id) {
    struct start *s = RtlAllocateHeap(heap(), 0, sizeof(*s));
    if (!s) return NULL;
    s->entry = entry;
    s->arg = arg;
    HANDLE thread = real_create_thread(sa, stack, trampoline, s, flags, id);
    if (!thread) RtlFreeHeap(heap(), 0, s);
    return thread;
}
static void hook_threads(char *base) {
    IMAGE_IMPORT_DESCRIPTOR *d = (void *)(base + headers(base)->OptionalHeader.DataDirectory[1].VirtualAddress);
    if ((char *)d == base) return;
    for (; d->Name; d++) {
        if (!d->OriginalFirstThunk) continue;
        ULONG64 *name = (void *)(base + d->OriginalFirstThunk);
        void **slot = (void *)(base + d->FirstThunk);
        for (; *name; name++, slot++) {
            if ((LONG64)*name < 0 || !same(base + *name + 2, "CreateThread") || *slot == create_thread) continue;
            void *page = slot;
            SIZE_T size = sizeof(*slot);
            ULONG old;
            real_create_thread = (create_thread_t)*slot;
            NtProtectVirtualMemory((HANDLE)-1, &page, &size, PAGE_READWRITE, &old);
            *slot = create_thread;
            NtProtectVirtualMemory((HANDLE)-1, &page, &size, old, &old);
        }
    }
}

static void loaded_module(char *base, const UNICODE_STRING *name) {
    static const char mark[] = "Wine builtin DLL";
    BOOL builtin = TRUE;
    for (int i = 0; i < 16; i++) if (base[0x40 + i] != mark[i]) builtin = FALSE;
    // Wine'ın kendi dosyaları gs'yi zaten Mac'e uygun okur; icu.dll istisna, o da Windows gibi okur.
    if (!builtin || base == own || named(name, "icu.dll")) {
        char *range[2] = {base, base + headers(base)->OptionalHeader.SizeOfImage};
        unix_call(self, kAddRegion, range);
    }
    if (builtin && named(name, "dxgi.dll")) {
        unix_call(self, kLoadBridge, NULL);
        hook_threads(base);
    }
}
struct note { ULONG flags; const UNICODE_STRING *full, *name; char *base; ULONG size; };
static void CALLBACK notify(ULONG reason, const struct note *n, void *context) {
    if (reason == 1) loaded_module(n->base, n->name);
}

// --- Büyütme: oyuna küçük ekran göster ---

static WCHAR lower(WCHAR c) { return c >= 'A' && c <= 'Z' ? c | 0x20 : c; }
static BOOL contains(const UNICODE_STRING *s, const char *part) {
    for (unsigned i = 0, n = s->Length / 2; i < n; i++) {
        unsigned k = 0;
        while (part[k] && i + k < n && lower(s->Buffer[i + k]) == part[k]) k++;
        if (!part[k]) return TRUE;
    }
    return FALSE;
}

// Pencereli bir program ve Windows'un, Steam'in ya da bir yardımcının parçası değil.
static BOOL is_game(char *exe) {
    const UNICODE_STRING *path = &NtCurrentTeb()->ProcessEnvironmentBlock->ProcessParameters->ImagePathName;
    if (headers(exe)->OptionalHeader.Subsystem != IMAGE_SUBSYSTEM_WINDOWS_GUI) return FALSE;
    if (contains(path, "\\windows\\") || contains(path, "crash") || contains(path, "steamworks shared")) return FALSE;
    return !contains(path, "\\steam\\") || contains(path, "\\steamapps\\common\\");
}

// HKCU altında path anahtarına EmulateModeset yazar. Yol kısa parçalarla verilir: eksik anahtarlar sırayla açılır.
// user32 yüklenmeden önce yazılmalı; Wine bunu süreç başında bir kez okur.
static BOOL write_emulate(const WCHAR *const *path, const WCHAR *yes_no) {
    static const WCHAR value[] = L"EmulateModeset";
    HANDLE key, next;
    if (RtlOpenCurrentUser(KEY_ALL_ACCESS, &key)) return FALSE;
    for (; *path; path++) {
        OBJECT_ATTRIBUTES at;
        UNICODE_STRING name;
        RtlInitUnicodeString(&name, *path);
        InitializeObjectAttributes(&at, &name, 0, key, NULL);
        LONG failed = NtCreateKey(&next, KEY_ALL_ACCESS, &at, 0, NULL, 0, NULL);
        NtClose(key);
        if (failed) return FALSE;
        key = next;
    }
    UNICODE_STRING name;
    RtlInitUnicodeString(&name, value);
    BOOL done = !NtSetValueKey(key, &name, 0, REG_SZ, yes_no, 2 * sizeof(WCHAR));
    NtClose(key);
    return done;
}

// Wine ekran kipini yalnızca oyuna değişmiş gibi göstersin, Mac'in gerçek çözünürlüğüne dokunmasın.
static BOOL emulate_modes(void) {
    static const WCHAR *const path[] = {L"Software\\Wine\\X11 Driver", NULL};
    return write_emulate(path, L"Y");
}

// Ekran kiplerinin listesini masaüstü süreci (explorer.exe) çıkarır. Aynı ayarla açılırsa Mac'te görünenden büyük kipleri
// listeye almaz ve tam çözünürlük çalışmaz; ayar ona özel kapatılır.
static void keep_real_modes(void) {
    static const WCHAR *const path[] = {L"Software\\Wine\\AppDefaults", L"explorer.exe", L"X11 Driver", NULL};
    write_emulate(path, L"N");
}

static int screen_percent;
static BYTE *entry, entry_bytes[14];

typedef BOOL (WINAPI *list_modes_t)(const WCHAR *, DWORD, DEVMODEW *);
typedef BOOL (WINAPI *list_screens_t)(const WCHAR *, DWORD, DISPLAY_DEVICEW *, DWORD);
typedef LONG (WINAPI *change_mode_t)(const WCHAR *, DEVMODEW *, HWND, DWORD, void *);

// Ekranın kiplerinden, gerçek pikselinin screen_percent kadarına en uygun olanı seçer. Wine Retina ekranı yarı boyda sayar
// (1470x956); gerçeği, listedeki aynı biçimli en büyük kiptir (2560x1664, en çok iki katı). Öbür ekranlarda ikisi aynıdır.
static DEVMODEW choose_mode(const WCHAR *screen, list_modes_t list, BOOL *larger) {
    DEVMODEW full = {0}, now = {.dmSize = sizeof(now)}, best = {0}, mode = {.dmSize = sizeof(mode)};
    // Kayıtlı kip: başka bir oyun ekranı şu an farklı gösteriyor olsa bile asıl boy
    full.dmSize = sizeof(full);
    if (!list(screen, ENUM_REGISTRY_SETTINGS, &full) || !full.dmPelsHeight) return best;
    int panel = full.dmPelsHeight;
    for (int pass = 0, closest = 1 << 30; pass < 2; pass++) {
        for (DWORD i = 0; list(screen, i, &mode); i++) {
            int height = mode.dmPelsHeight, skew = (int)(mode.dmPelsWidth * full.dmPelsHeight) - (int)(height * full.dmPelsWidth);
            if (skew < 0) skew = -skew;
            if (skew > (int)(full.dmPelsWidth * full.dmPelsHeight / 100) || height > (int)full.dmPelsHeight * 2) continue;
            if (!pass) { if (height > panel) panel = height; continue; }
            int distance = height - panel * screen_percent / 100;
            if (distance < 0) distance = -distance;
            if (screen_percent < 100 && height >= panel) continue;
            if (distance < closest || (distance == closest && mode.dmDisplayFrequency > best.dmDisplayFrequency)) closest = distance, best = mode;
        }
    }
    // Kayıt yanlış kalmış olabilir (2560x1664 yazıp 1470x956 göstermek gibi); şu anki boyla karşılaştırılır.
    if (!list(screen, ENUM_CURRENT_SETTINGS, &now)) now = full;
    if (best.dmPelsHeight == full.dmPelsHeight && best.dmPelsHeight == now.dmPelsHeight) best.dmPelsWidth = 0;  // değişiklik gerekmiyor
    *larger = best.dmPelsHeight > now.dmPelsHeight;
    return best;
}

// Oyun hangi ekranda açılacak ya da nereye taşınacak bilinmez: hepsi ayarlanır.
static void resize_screens(void) {
    static const WCHAR dll[] = L"user32.dll";
    UNICODE_STRING name;
    HMODULE user32;
    list_modes_t list;
    list_screens_t screens;
    change_mode_t change;
    ANSI_STRING a = {20, 21, "EnumDisplaySettingsW"}, b = {24, 25, "ChangeDisplaySettingsExW"}, c = {19, 20, "EnumDisplayDevicesW"};
    RtlInitUnicodeString(&name, dll);
    if (LdrLoadDll(NULL, 0, &name, &user32) || LdrGetProcedureAddress(user32, &a, 0, (void **)&list) ||
        LdrGetProcedureAddress(user32, &b, 0, (void **)&change) || LdrGetProcedureAddress(user32, &c, 0, (void **)&screens)) return;
    // Bir ekran değişince Wine öbürünün büyük kiplerini listeden düşürür: önce hepsi seçilir, sonra ilk büyüyenler uygulanır.
    enum { kMost = 8 };
    static DISPLAY_DEVICEW screen[kMost];
    static DEVMODEW best[kMost];
    static BOOL larger[kMost];
    for (DWORD i = 0; i < kMost; i++) {
        screen[i].cb = sizeof(screen[i]);
        if (!screens(NULL, i, &screen[i], 0)) break;
        if (screen[i].StateFlags & DISPLAY_DEVICE_ATTACHED_TO_DESKTOP) best[i] = choose_mode(screen[i].DeviceName, list, &larger[i]);
    }
    // CDS_FULLSCREEN: program kapanınca Wine eski hâline kendisi döndürür.
    for (int first = 1; first >= 0; first--)
        for (DWORD i = 0; i < kMost; i++)
            if (best[i].dmPelsWidth && larger[i] == first) change(screen[i].DeviceName, &best[i], NULL, CDS_FULLSCREEN, NULL);
}

static void ask_desktop(void);

// Programın ilk komutunun yerine geçer: ekranı ayarlar, asıl komutu geri koyar ve programı başlatır.
static DWORD WINAPI first_step(void *peb) {
    void *page = entry;
    SIZE_T size = sizeof(entry_bytes);
    ULONG old;
    NtProtectVirtualMemory((HANDLE)-1, &page, &size, PAGE_EXECUTE_READWRITE, &old);
    for (unsigned i = 0; i < sizeof(entry_bytes); i++) entry[i] = entry_bytes[i];
    NtProtectVirtualMemory((HANDLE)-1, &page, &size, old, &old);
    NtFlushInstructionCache((HANDLE)-1, entry, sizeof(entry_bytes));
    ask_desktop();
    resize_screens();
    volatile DWORD result = ((DWORD (WINAPI *)(void *))entry)(peb);
    return result;
}

// --- Monitör takılıp çıkınca ---
// Wine 11.16 çıkan monitörün kaydını silmez, yeni takılanla da karıştırır: oyunlar olmayan ya da yanlış ekranın kiplerini
// görür, büyütme de yanlış boy seçer veya hiç çalışmaz; açık oyun "WinDisc" adlı, kipi olmayan bir ekran görüp çöker.
// Masaüstü süreci macOS'u dinler ve değişiklikten hemen önce kaydı siler: Wine tertemiz bir kayıt yazar.

static HANDLE open_key(HANDLE parent, const WCHAR *path, ULONG options) {
    OBJECT_ATTRIBUTES at;
    UNICODE_STRING name;
    HANDLE key;
    RtlInitUnicodeString(&name, path);
    InitializeObjectAttributes(&at, &name, options & REG_OPTION_OPEN_LINK ? OBJ_OPENLINK : 0, parent, NULL);
    return NtOpenKeyEx(&key, KEY_ALL_ACCESS, &at, options) ? NULL : key;
}

// key altındaki her şeyi siler. Kısayolların (0000, 0001) hedefini değil kendisini siler.
static void delete_below(HANDLE key) {
    struct { LARGE_INTEGER time; ULONG index, length; WCHAR name[128]; } info;  // KEY_BASIC_INFORMATION
    DWORD size;
    for (ULONG skip = 0; !NtEnumerateKey(key, skip, 0, &info, sizeof(info) - sizeof(WCHAR), &size);) {
        info.name[info.length / 2] = 0;
        HANDLE child = open_key(key, info.name, REG_OPTION_OPEN_LINK);
        if (child) delete_below(child);
        if (!child || NtDeleteKey(child)) skip++;
        if (child) NtClose(child);
    }
}

static void forget_screens(void) {
    HANDLE video = open_key(NULL, L"\\Registry\\Machine\\System\\CurrentControlSet\\Hardware Profiles\\Current\\"
                                  L"System\\CurrentControlSet\\Control\\Video", 0);
    if (!video) return;
    delete_below(video);
    NtClose(video);
}

// Wine'ın ekran kaydı macOS'takiyle aynı mı? Kaydı EmulateModeset=Y olan bir program (Steam, açık oyun) yenilerse Mac ekranının
// büyük kipleri düşer: en büyük 1470x956 kalır, "tam çözünürlük" de o olur.
static BOOL record_is_right(list_screens_t screens, list_modes_t list) {
    struct { int count, heights, sharp; } real = {0}, listed = {0};
    unix_call(self, kScreenSizes, &real);
    if (!real.count) return TRUE;
    DISPLAY_DEVICEW screen = {.cb = sizeof(screen)};
    for (DWORD i = 0; i < 16 && screens(NULL, i, &screen, 0); i++) {
        DEVMODEW full = {.dmSize = sizeof(full)}, mode = {.dmSize = sizeof(mode)};
        if (!(screen.StateFlags & DISPLAY_DEVICE_ATTACHED_TO_DESKTOP)) continue;
        listed.count++;
        if (!list(screen.DeviceName, ENUM_REGISTRY_SETTINGS, &full)) continue;
        listed.heights += full.dmPelsHeight;
        for (DWORD k = 0; list(screen.DeviceName, k, &mode); k++)
            if (mode.dmPelsHeight > full.dmPelsHeight) { listed.sharp++; break; }
    }
    return real.count == listed.count && real.heights == listed.heights && real.sharp <= listed.sharp;
}

NTSTATUS NTAPI NtDelayExecution(BOOLEAN alertable, const LARGE_INTEGER *time);
NTSTATUS NTAPI NtCreateEvent(HANDLE *event, ACCESS_MASK access, const OBJECT_ATTRIBUTES *at, int type, BOOLEAN set);
NTSTATUS NTAPI NtSetEvent(HANDLE event, LONG *before);
static list_screens_t desk_screens;
static list_modes_t desk_list;
static ULONG_PTR (WINAPI *desk_call)(ULONG);
static volatile LONG repairing;

// Kayıt yanlışsa siler ve yeniletir. Yenilerken başka bir program araya girebilir: birkaç kez dener.
static void repair_record(void) {
    enum { kDisplayModeChanged = 6 };  // Wine 11.16, ntuser.h: NtUserCallNoParam_DisplayModeChanged
    LARGE_INTEGER moment = {.QuadPart = -500000};  // 50 ms
    while (InterlockedExchange(&repairing, 1)) NtDelayExecution(FALSE, &moment);
    for (int i = 0; i < 4 && !record_is_right(desk_screens, desk_list); i++) {
        forget_screens();
        desk_call(kDisplayModeChanged);
        NtDelayExecution(FALSE, &moment);
    }
    InterlockedExchange(&repairing, 0);
}

static HANDLE open_event(const WCHAR *path) {
    OBJECT_ATTRIBUTES at;
    UNICODE_STRING name;
    HANDLE event;
    RtlInitUnicodeString(&name, path);
    InitializeObjectAttributes(&at, &name, OBJ_OPENIF, NULL, NULL);
    return NtCreateEvent(&event, EVENT_ALL_ACCESS, &at, 1 /* kendiliğinden sıfırlanan */, FALSE) < 0 ? NULL : event;
}
static const WCHAR kAsk[] = L"\\BaseNamedObjects\\kadeh-ekran-sor", kDone[] = L"\\BaseNamedObjects\\kadeh-ekran-tamam";

// Masaüstü süreci: açılan her oyunun sorusuna kaydı denetleyip yanıt verir.
static DWORD WINAPI answer_games(void *context) {
    HANDLE ask = open_event(kAsk), done = open_event(kDone);
    if (!ask || !done) return 0;
    while (!NtWaitForSingleObject(ask, FALSE, NULL)) {
        repair_record();
        NtSetEvent(done, NULL);
    }
    return 0;
}

// Oyun: ekran listesine bakmadan önce kaydın doğru olduğundan emin olur. Yanıt gelmezse en çok iki saniye bekler.
static void ask_desktop(void) {
    HANDLE ask = open_event(kAsk), done = open_event(kDone);
    LARGE_INTEGER none = {0}, most = {.QuadPart = -20000000};
    if (ask && done) {
        NtWaitForSingleObject(done, FALSE, &none);  // önceki sorudan kalan yanıtı at
        NtSetEvent(ask, NULL);
        NtWaitForSingleObject(done, FALSE, &most);
    }
    if (ask) NtClose(ask);
    if (done) NtClose(done);
}

static DWORD WINAPI watch_screens(void *context) {
    static const WCHAR dll[] = L"user32.dll", dll2[] = L"win32u.dll";
    UNICODE_STRING name;
    HMODULE user32, win32u;
    HANDLE thread;
    ANSI_STRING a = {19, 20, "EnumDisplayDevicesW"}, b = {17, 18, "NtUserCallNoParam"}, c = {20, 21, "EnumDisplaySettingsW"};
    RtlInitUnicodeString(&name, dll);
    if (LdrLoadDll(NULL, 0, &name, &user32) || LdrGetProcedureAddress(user32, &a, 0, (void **)&desk_screens) ||
        LdrGetProcedureAddress(user32, &c, 0, (void **)&desk_list)) return 0;
    RtlInitUnicodeString(&name, dll2);
    if (LdrLoadDll(NULL, 0, &name, &win32u) || LdrGetProcedureAddress(win32u, &b, 0, (void **)&desk_call)) return 0;
    if (!RtlCreateUserThread((HANDLE)-1, NULL, FALSE, 0, 0, 0, answer_games, NULL, &thread, NULL)) NtClose(thread);

    BOOL check = TRUE;
    for (;;) {
        int event = check ? 1000 : -1;  // olay yokken uyur; açılışta ve değişiklikten bir saniye sonra denetler
        unix_call(self, kWaitScreens, &event);
        if (event == -2) return 0;
        if (event == 1) forget_screens();
        if (event >= 0) { check = TRUE; continue; }
        check = FALSE;
        repair_record();
    }
}

static BOOL is_desktop(void) {
    const UNICODE_STRING *path = &NtCurrentTeb()->ProcessEnvironmentBlock->ProcessParameters->ImagePathName;
    return contains(path, "\\windows\\explorer.exe") || contains(path, "\\system32\\explorer.exe");
}

static void prepare_small_screen(char *exe) {
    if (is_desktop()) {
        HANDLE thread;
        keep_real_modes();
        if (contains(&NtCurrentTeb()->ProcessEnvironmentBlock->ProcessParameters->CommandLine, "/desktop") &&
            !RtlCreateUserThread((HANDLE)-1, NULL, FALSE, 0, 0, 0, watch_screens, NULL, &thread, NULL)) NtClose(thread);
    }
    if (!headers(exe)->OptionalHeader.AddressOfEntryPoint || !is_game(exe)) return;
    unix_call(self, kScreenPercent, &screen_percent);
    if (screen_percent <= 0 || !emulate_modes()) return;
    entry = (BYTE *)exe + headers(exe)->OptionalHeader.AddressOfEntryPoint;
    static const BYTE jump[6] = {0xff, 0x25, 0, 0, 0, 0};  // jmp [hemen sonraki adres]
    void *page = entry, *target = first_step;
    SIZE_T size = sizeof(entry_bytes);
    ULONG old;
    if (NtProtectVirtualMemory((HANDLE)-1, &page, &size, PAGE_EXECUTE_READWRITE, &old)) return;
    for (unsigned i = 0; i < sizeof(entry_bytes); i++) {
        entry_bytes[i] = entry[i];
        entry[i] = i < 6 ? jump[i] : ((BYTE *)&target)[i - 6];
    }
    NtProtectVirtualMemory((HANDLE)-1, &page, &size, old, &old);
}

BOOL WINAPI DllMain(HINSTANCE me, DWORD reason, void *reserved) {
    if (reason != DLL_PROCESS_ATTACH) return TRUE;
    own = (char *)me;
    LIST_ENTRY *head = &NtCurrentTeb()->ProcessEnvironmentBlock->Ldr->InMemoryOrderModuleList;
    LDR_DATA_TABLE_ENTRY *ntdll = CONTAINING_RECORD(head->Flink->Flink, LDR_DATA_TABLE_ENTRY, InMemoryOrderLinks);
    ANSI_STRING name = {27, 28, "__wine_unix_call_dispatcher"};
    if (LdrGetProcedureAddress(ntdll->DllBase, &name, 0, (void **)&dispatcher)) return FALSE;
    if (NtQueryVirtualMemory((HANDLE)-1, me, kWineUnixFuncs, &self, sizeof(self), NULL)) return FALSE;
    for (LIST_ENTRY *e = head->Flink; e != head; e = e->Flink) {
        LDR_DATA_TABLE_ENTRY *m = CONTAINING_RECORD(e, LDR_DATA_TABLE_ENTRY, InMemoryOrderLinks);
        // BaseDllName, FullDllName'in hemen ardındadır (winternl.h adını vermez).
        loaded_module(m->DllBase, &m->FullDllName + 1);
    }
    prepare_small_screen(NtCurrentTeb()->ProcessEnvironmentBlock->Reserved3[1]);  // ImageBaseAddress
    void *cookie;
    return !LdrRegisterDllNotification(0, notify, NULL, &cookie);
}
