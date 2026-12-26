// kadeh.dll: Apple'ın D3DMetal'ini Wine 11'e bağlayan adaptör. Her 64 bit programa en başta yüklenir
// (kernel32.dll içindeki "ntdll.dll" adı "kadeh.dll" yapılır; istenen her şey aynen ntdll'e aktarılır, bkz. kadeh.def).
//
// 1. Oyun, D3DMetal'in Mac kodunu doğrudan çağırır. İki dünya gs yazmacını farklı kullanır. Bu Wine kopyasında gs hep
//    Mac'in değerinde kalır; oyunun kodu Rosetta'ya tanıtılınca onun gs erişimlerini Rosetta Windows'a göre çevirir.
// 2. D3DMetal'in Windows dosyaları Wine 7'nin __wine_unix_call fonksiyonunu ister; Wine 11'de yerine bir işaretçi var.
#include <windows.h>
#include <winternl.h>

typedef LONG (WINAPI *unix_call_t)(ULONG64 handle, unsigned code, void *args);
NTSYSAPI LONG NTAPI LdrGetProcedureAddress(HMODULE, const ANSI_STRING *, ULONG, void **);
NTSYSAPI LONG NTAPI LdrRegisterDllNotification(ULONG, void *, void *, void **);
NTSYSAPI LONG NTAPI NtProtectVirtualMemory(HANDLE, void **, SIZE_T *, ULONG, ULONG *);
NTSYSAPI LONG NTAPI NtQueryVirtualMemory(HANDLE, const void *, int, void *, SIZE_T, SIZE_T *);

enum { kWineUnixFuncs = 1000 };                 // Wine: MemoryWineLoadUnixLib
enum { kAddRegion, kLoadBridge };               // kadeh.m içindeki sıra

static unix_call_t *dispatcher;
static ULONG64 self;
static char *own;
typedef HANDLE (WINAPI *create_thread_t)(SECURITY_ATTRIBUTES *, SIZE_T, LPTHREAD_START_ROUTINE, void *, DWORD, DWORD *);
static create_thread_t real_create_thread;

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
    void *cookie;
    return !LdrRegisterDllNotification(0, notify, NULL, &cookie);
}
