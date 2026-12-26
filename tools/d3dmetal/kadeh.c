// kadeh.dll: Apple'ın D3DMetal'ini Wine 11'e bağlayan adaptör. Her 64 bit programa en başta yüklenir
// (kernel32.dll içindeki "ntdll.dll" adı "kadeh.dll" yapılır; istenen her şey aynen ntdll'e aktarılır, bkz. kadeh.def).
//
// 1. Oyun, D3DMetal'in Mac kodunu doğrudan çağırır. İki dünya gs yazmacını farklı kullanır. Bu Wine kopyasında gs hep
//    Mac'in değerinde kalır; oyunun kodu Rosetta'ya tanıtılınca onun gs erişimlerini Rosetta Windows'a göre çevirir.
// 2. D3DMetal'in Windows dosyaları Wine 7'nin __wine_unix_call fonksiyonunu ister; Wine 11'de yerine bir işaretçi var.
// 3. Kadeh'te "Büyütme" açıksa oyun başlamadan hemen önce ekranı ona küçük gösterir (tools/kopru küçük kareyi büyütür).
#include <windows.h>
#include <winternl.h>

typedef LONG (WINAPI *unix_call_t)(ULONG64 handle, unsigned code, void *args);
NTSYSAPI LONG NTAPI LdrLoadDll(const WCHAR *, ULONG, const UNICODE_STRING *, HMODULE *);
NTSYSAPI LONG NTAPI RtlOpenCurrentUser(ULONG, HANDLE *);
NTSYSAPI LONG NTAPI NtCreateKey(HANDLE *, ACCESS_MASK, const OBJECT_ATTRIBUTES *, ULONG, const UNICODE_STRING *, ULONG, ULONG *);
NTSYSAPI LONG NTAPI NtSetValueKey(HANDLE, const UNICODE_STRING *, ULONG, ULONG, const void *, ULONG);
NTSYSAPI LONG NTAPI NtFlushInstructionCache(HANDLE, const void *, SIZE_T);
NTSYSAPI LONG NTAPI LdrGetProcedureAddress(HMODULE, const ANSI_STRING *, ULONG, void **);
NTSYSAPI LONG NTAPI LdrRegisterDllNotification(ULONG, void *, void *, void **);
NTSYSAPI LONG NTAPI NtProtectVirtualMemory(HANDLE, void **, SIZE_T *, ULONG, ULONG *);
NTSYSAPI LONG NTAPI NtQueryVirtualMemory(HANDLE, const void *, int, void *, SIZE_T, SIZE_T *);

enum { kWineUnixFuncs = 1000 };                 // Wine: MemoryWineLoadUnixLib
enum { kAddRegion, kLoadBridge, kScreenPercent };               // kadeh.m içindeki sıra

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

// Wine ekran kipini yalnızca oyuna değişmiş gibi göstersin, Mac'in gerçek çözünürlüğüne dokunmasın.
// user32 yüklenmeden önce yazılmalı; Wine bunu süreç başında bir kez okur.
static BOOL emulate_modes(void) {
    HANDLE user, key;
    OBJECT_ATTRIBUTES at;
    UNICODE_STRING name;
    static const WCHAR path[] = L"Software\\Wine\\X11 Driver", value[] = L"EmulateModeset", yes[] = L"Y";
    if (RtlOpenCurrentUser(KEY_ALL_ACCESS, &user)) return FALSE;
    RtlInitUnicodeString(&name, path);
    InitializeObjectAttributes(&at, &name, 0, user, NULL);
    BOOL done = FALSE;
    if (!NtCreateKey(&key, KEY_ALL_ACCESS, &at, 0, NULL, 0, NULL)) {
        RtlInitUnicodeString(&name, value);
        done = !NtSetValueKey(key, &name, 0, REG_SZ, yes, sizeof(yes));
        NtClose(key);
    }
    NtClose(user);
    return done;
}

static int screen_percent;
static BYTE *entry, entry_bytes[14];

static void shrink_screen(void) {
    static const WCHAR dll[] = L"user32.dll";
    UNICODE_STRING name;
    HMODULE user32;
    BOOL (WINAPI *list)(const WCHAR *, DWORD, DEVMODEW *);
    LONG (WINAPI *change)(const WCHAR *, DEVMODEW *, HWND, DWORD, void *);
    ANSI_STRING a = {20, 21, "EnumDisplaySettingsW"}, b = {24, 25, "ChangeDisplaySettingsExW"};
    RtlInitUnicodeString(&name, dll);
    if (LdrLoadDll(NULL, 0, &name, &user32) || LdrGetProcedureAddress(user32, &a, 0, (void **)&list) ||
        LdrGetProcedureAddress(user32, &b, 0, (void **)&change)) return;
    DEVMODEW full = {0}, best = {0}, mode = {.dmSize = sizeof(mode)};
    // Kayıtlı kip: başka bir oyun ekranı şu an küçük gösteriyor olsa bile asıl boy
    full.dmSize = sizeof(full);
    if (!list(NULL, ENUM_REGISTRY_SETTINGS, &full) || !full.dmPelsHeight) return;
    int target = full.dmPelsHeight * screen_percent / 100, closest = 1 << 30;
    for (DWORD i = 0; list(NULL, i, &mode); i++) {
        // Aynı biçimde (16:9 gibi) ve gerçekten küçük olanlardan hedefe en yakını
        int skew = (int)(mode.dmPelsWidth * full.dmPelsHeight) - (int)(mode.dmPelsHeight * full.dmPelsWidth);
        int distance = (int)mode.dmPelsHeight - target;
        if (skew < 0) skew = -skew;
        if (distance < 0) distance = -distance;
        if (mode.dmPelsHeight >= full.dmPelsHeight || skew > (int)(full.dmPelsWidth * full.dmPelsHeight / 100)) continue;
        if (distance < closest || (distance == closest && mode.dmDisplayFrequency > best.dmDisplayFrequency)) closest = distance, best = mode;
    }
    // CDS_FULLSCREEN: program kapanınca Wine eski hâline kendisi döndürür.
    if (best.dmPelsWidth) change(NULL, &best, NULL, CDS_FULLSCREEN, NULL);
}

// Programın ilk komutunun yerine geçer: ekranı ayarlar, asıl komutu geri koyar ve programı başlatır.
static DWORD WINAPI first_step(void *peb) {
    void *page = entry;
    SIZE_T size = sizeof(entry_bytes);
    ULONG old;
    NtProtectVirtualMemory((HANDLE)-1, &page, &size, PAGE_EXECUTE_READWRITE, &old);
    for (unsigned i = 0; i < sizeof(entry_bytes); i++) entry[i] = entry_bytes[i];
    NtProtectVirtualMemory((HANDLE)-1, &page, &size, old, &old);
    NtFlushInstructionCache((HANDLE)-1, entry, sizeof(entry_bytes));
    shrink_screen();
    volatile DWORD result = ((DWORD (WINAPI *)(void *))entry)(peb);
    return result;
}

static void prepare_small_screen(char *exe) {
    if (!headers(exe)->OptionalHeader.AddressOfEntryPoint || !is_game(exe)) return;
    unix_call(self, kScreenPercent, &screen_percent);
    if (screen_percent <= 0 || screen_percent >= 100 || !emulate_modes()) return;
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
