// --- Bozuk sayılar (NaN) ---
// Köşe programı 0'a bölerse sonuç "sayı olmayan" (NaN) olur. DirectX'te NaN ile yapılan her "küçük mü / büyük eşit mi"
// sorusunun cevabı hayırdır. Apple ekran kartları ise NaN'ı piksellere dağıtırken en büyük sayıya (0x7f7fffff) çevirir,
// cevap evet olabilir ve oyun o pikseli siler: Risk of Rain 2'nin can barları böyle kayboluyordu.
// Çözüm: piksel programında doğrudan köşeden gelen değerle yapılan karşılaştırmalara "ve değer en büyük sayı değilse" eklenir.
// D3DMetal bütün DirectX 10-12 (DXBC) programlarını tek bir işlevle çevirir (libdxccontainer), DXMT de öyle (SM50Initialize);
// araya bu iki yerde girilir.
#include <CommonCrypto/CommonDigest.h>

struct shader_code { const uint32_t *data; uint32_t size; uint8_t kind, owned; };
static bool (*real_convert)(struct shader_code *, struct shader_code *);

enum { kOpAnd = 1, kOpGe = 29, kOpIlt = 34, kOpLt = 49, kOpCustom = 53, kOpTemps = 104 };
enum { kImmediate4 = 0x4002, kIdentity = 0x100e46 };

// DXBC'nin sağlama toplamı: sonu kendine özgü bağlanan bir MD5.
static void sign_shader(uint8_t *file, uint32_t size) {
    const uint8_t *data = file + 20;
    uint32_t length = size - 20, rest = length % 64, bits = length * 8, last = bits >> 2 | 1;
    CC_MD5_CTX md5;
    CC_MD5_Init(&md5);
    CC_MD5_Update(&md5, data, length - rest);
    uint8_t block[128] = {0};
    const uint8_t *tail = data + length - rest;
    uint32_t used = 64;
    if (rest >= 56) {
        memcpy(block, tail, rest);
        block[rest] = 0x80;
        memcpy(block + 64, &bits, 4);
        memcpy(block + 124, &last, 4);
        used = 128;
    } else {
        memcpy(block, &bits, 4);
        memcpy(block + 4, tail, rest);
        block[4 + rest] = 0x80;
        memcpy(block + 60, &last, 4);
    }
    CC_MD5_Update(&md5, block, used);
    uint32_t state[4] = {md5.A, md5.B, md5.C, md5.D};
    memcpy(file + 4, state, 16);
}

// Bir işlenenin kaç kelime tuttuğu; tanımadığımız biçimde 0.
static uint32_t operand_words(const uint32_t *at, const uint32_t *end) {
    if (at >= end) return 0;
    uint32_t token = *at, words = 1, type = token >> 12 & 0xff, dims = token >> 20 & 3;
    if (token >> 31) words++;
    if (type == 4) return words + ((token & 3) == 2 ? 4 : 1);
    if (token >> 22 & 0x1ff) return 0;  // değişken numaralı erişim
    return words + dims;
}

static uint32_t *emit(uint32_t *out, uint32_t op, const uint32_t *a, uint32_t na, const uint32_t *b, uint32_t nb, const uint32_t *c, uint32_t nc) {
    *out++ = op | (1 + na + nb + nc) << 24;
    memcpy(out, a, na * 4); out += na;
    memcpy(out, b, nb * 4); out += nb;
    memcpy(out, c, nc * 4); out += nc;
    return out;
}

// Düzeltilmiş kopya ya da gerek yoksa NULL. Dönen bellek free ile bırakılır.
static uint32_t *fix_shader(const uint32_t *file, uint32_t size, uint32_t *new_size) {
    if (size < 32 || size % 4 || file[0] != 'CBXD' || file[6] != size) return NULL;
    uint32_t total = size / 4, parts = file[7], code = 0, which = 0;
    if (parts > 32 || 8 + parts > total) return NULL;
    for (uint32_t i = 0; i < parts; i++) {
        uint32_t at = file[8 + i] / 4;
        if (file[8 + i] % 4 || at + 2 > total || file[at + 1] / 4 > total - at - 2) return NULL;
        if (file[at] == 'RDHS' || file[at] == 'XEHS') code = at, which = i;
    }
    if (!code) return NULL;
    const uint32_t *start = file + code + 2, *end = start + file[code + 1] / 4;
    if (end - start < 2 || start[0] >> 16 != 0 || start[1] != end - start) return NULL;  // 0: piksel programı

    // Önce say: çoğu programda iş yok.
    uint32_t found = 0, temps = 0;
    for (int pass = 0; pass < 2; pass++) {
        uint32_t *copy = NULL, *out = NULL;
        if (pass) {
            if (!found || !temps) return NULL;
            copy = malloc(size + found * 32 * 4);
            if (!copy) return NULL;
            memcpy(copy, file, (code + 4) * 4);
            out = copy + code + 4;
        }
        for (const uint32_t *in = start + 2; in < end;) {
            uint32_t op = *in & 0x7ff, words = op == kOpCustom ? (in + 1 < end ? in[1] : 0) : *in >> 24 & 0x7f;
            if (!words || words > end - in) { free(copy); return NULL; }
            if (pass) {
                memcpy(out, in, words * 4);
                if (op == kOpTemps) out[1]++;
                out += words;
            } else if (op == kOpTemps) temps = in[1];
            // hedef r#.maske, iki işlenen; uzatılmış komutları geç
            if ((op == kOpLt || op == kOpGe) && !(*in >> 31) && words >= 7 && (in[1] & 0xfffff00f) == 0x100002) {
                const uint32_t *operand = in + 3, *stop = in + words;
                for (int i = 0; i < 2; i++) {
                    uint32_t length = operand_words(operand, stop);
                    if (!length || length > stop - operand) break;
                    // yalnızca v#: köşeden gelen değer
                    if ((*operand >> 12 & 0xff) == 1 && (*operand >> 20 & 3) == 1) {
                        found += !pass;
                        if (pass) {
                            uint32_t spare[2] = {in[1], temps}, value[2] = {*operand & 0x7fffffff, operand[length - 1]};
                            uint32_t again[2] = {kIdentity, temps}, result[2] = {kIdentity, in[2]};
                            uint32_t positive[5] = {kImmediate4, 0x7fffffff, 0x7fffffff, 0x7fffffff, 0x7fffffff};
                            uint32_t largest[5] = {kImmediate4, 0x7f7fffff, 0x7f7fffff, 0x7f7fffff, 0x7f7fffff};
                            out = emit(out, kOpAnd, spare, 2, value, 2, positive, 5);
                            out = emit(out, kOpIlt, spare, 2, again, 2, largest, 5);
                            out = emit(out, kOpAnd, in + 1, 2, result, 2, again, 2);
                        }
                    }
                    operand += length;
                }
            }
            in += words;
        }
        if (!pass) continue;
        uint32_t words = (uint32_t)(out - (copy + code + 2)), grown = words * 4 - file[code + 1];
        memcpy(out, end, (total - (uint32_t)(end - file)) * 4);
        copy[code + 1] = words * 4;
        copy[code + 3] = words;
        for (uint32_t i = 0; i < parts; i++) if (i != which && file[8 + i] > file[8 + which]) copy[8 + i] += grown;
        copy[6] = *new_size = size + grown;
        sign_shader((uint8_t *)copy, *new_size);
        return copy;
    }
    return NULL;
}

static bool my_convert(struct shader_code *in, struct shader_code *out) {
    uint32_t size, *fixed = in->data ? fix_shader(in->data, in->size, &size) : NULL;
    if (!fixed) return real_convert(in, out);
    struct shader_code changed = *in;
    changed.data = fixed;
    changed.size = size;
    changed.owned = 0;
    bool done = real_convert(&changed, out);
    if (out->data == fixed) out->owned = 1;  // aynen geçtiyse bellek artık onun
    else free(fixed);
    return done;
}

// D3DMetal yüklenince çeviri işlevinin adresini kendimizinkiyle değiştir.
static void library_loaded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (real_convert || !dladdr(header, &info) || !strstr(info.dli_fname, "/D3DMetal.framework/") || strcmp(strrchr(info.dli_fname, '/'), "/D3DMetal")) return;
    void *wanted = dlsym(RTLD_DEFAULT, "_ZN10DXCompiler10DXBCToDXILE14ShaderBytecodeRS0_");
    if (!wanted) {
        char path[PATH_MAX];
        snprintf(path, sizeof path, "%.*s/Resources/libdxccontainer.dylib", (int)(strrchr(info.dli_fname, '/') - info.dli_fname), info.dli_fname);
        void *library = dlopen(path, RTLD_LAZY | RTLD_NOLOAD);
        if (library) wanted = dlsym(library, "_ZN10DXCompiler10DXBCToDXILE14ShaderBytecodeRS0_");
    }
    real_convert = wanted;
    if (wanted && redirect_import(header, wanted, my_convert)) return;
    real_convert = NULL;
    fprintf(stderr, "info:  kopru: D3DMetal ceviri adimi bulunamadi\n");
}

// DXMT'nin çevirme isteği. Windows tarafı bunu bir işlev tablosu üzerinden çağırır; 32 bit oyunların tablosu ayrı.
struct read_call { uint64_t data, size, shader, reflection, error; int32_t result; };
struct read_call32 { uint32_t data, size, shader, reflection, error; int32_t result; };
static int (*real_read)(void *);

static int fixed_read(struct read_call *call) {
    uint32_t size, *fixed = call->data && call->size <= UINT32_MAX ? fix_shader((const uint32_t *)call->data, (uint32_t)call->size, &size) : NULL;
    if (!fixed) return real_read(call);
    struct read_call changed = *call;
    changed.data = (uint64_t)fixed;
    changed.size = size;
    int status = real_read(&changed);
    call->result = changed.result;
    return status;  // `fixed` bırakılmaz: DXMT içini gösteren adres tutuyor olabilir (oyun başına en çok birkaç yüz KB)
}

static int fixed_read32(struct read_call32 *call) {
    struct read_call wide = {call->data, call->size, call->shader, call->reflection, call->error, 0};
    int status = fixed_read(&wide);
    call->result = wide.result;
    return status;
}

// Tablodaki kısa işlevlerden SM50Initialize'ı çağıranı bulur ve yerine bizimkini koyar.
static bool replace_reader(void **table, const uint8_t *reader, void *replacement, int (**original)(void *)) {
    Dl_info home, info;
    if (!table || !reader || !dladdr(reader, &home)) return false;
    for (int i = 0; i < 512 && table[i] && dladdr(table[i], &info) && info.dli_fbase == home.dli_fbase; i++) {
        const uint8_t *code = table[i];
        for (int at = 0; at < 40; at++) {
            int32_t jump;
            memcpy(&jump, code + at + 1, 4);
            if (code[at] != 0xe8 || code + at + 5 + jump != reader) continue;
            if (original) *original = table[i];
            return replace_pointer(&table[i], replacement, false);
        }
    }
    return false;
}

static void fix_dxmt(void) {
    // Tablonun adı her Wine parçasında aynıdır; DXMT'ninkini kendi dosyasından iste.
    const uint8_t *reader = dlsym(RTLD_DEFAULT, "SM50Initialize");
    Dl_info home;
    void *library = reader && dladdr(reader, &home) ? dlopen(home.dli_fname, RTLD_LAZY | RTLD_NOLOAD) : NULL;
    if (!library || !replace_reader(dlsym(library, "__wine_unix_call_funcs"), reader, fixed_read, &real_read))
        fprintf(stderr, "info:  kopru: DXMT ceviri adimi bulunamadi\n");
    else replace_reader(dlsym(library, "__wine_unix_call_wow64_funcs"), reader, fixed_read32, NULL);
}

// İki çevirmen de çevirdiklerini saklar; düzeltmeden önce saklananlar geri gelmesin diye her oyunda bir kez silinir (yeniden yapılırlar).
static void drop_old_shaders(NSString *program, bool d3dmetal) {
    char caches[PATH_MAX];
    if (!confstr(_CS_DARWIN_USER_CACHE_DIR, caches, sizeof caches) || !program.length) return;
    NSString *folder = [NSString stringWithFormat:@"%s%s/%@", caches, d3dmetal ? "d3dm" : "dxmt", program], *mark = [folder stringByAppendingPathComponent:@".kadeh-2"];
    NSFileManager *files = NSFileManager.defaultManager;
    if ([files fileExistsAtPath:mark]) return;
    for (NSString *name in [files contentsOfDirectoryAtPath:folder error:NULL])
        if ([name hasPrefix:@"shaders"]) [files removeItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL];
    [files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    [files createFileAtPath:mark contents:nil attributes:nil];
}
