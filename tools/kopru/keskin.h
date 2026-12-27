// Büyük karede ara kare: Apple'ın parçası en çok 1920x1080 kabul eder ve büyüdükçe yetişmez. Hareket küçültülmüş karede
// hesaplatılır; ince ayrıntı oyunun kendi büyük karelerinden, hareket kadar kaydırılarak geri konur.
// 1. seek: küçük ara karedeki her nokta önceki ve sonraki karede nereye denk geliyor? Kabadan inceye dört adım.
// 2. sharpen: büyütülmüş ara kare + o iki yerdeki ayrıntı (büyük kare - onun küçültülmüşü). Eşleşme kötüyse ayrıntı
//    eklenmez; orası yalnızca biraz yumuşak kalır, hayalet oluşmaz.
struct phase { float x, y, t, spread, stride, trust, calm; int reach, first; };  // gölgelendiricideki Phase ile aynı
static NSString *const kSharpShaders =
    @"struct Phase { float2 texel; float t, spread, stride, trust, calm; int reach, first; };\n"
     "struct Look { float2 at[5]; float c[5]; float2 near; };\n"
     "static float apart(thread const Look &l, float2 v, constant Phase &p, texture2d<float> a, texture2d<float> b) {\n"
     "  float sum = 0;\n"
     "  for (int i = 0; i < 5; i++) {\n"
     "    float k = a.sample(s, l.at[i] - p.t * v * p.texel).r, n = b.sample(s, l.at[i] + (1 - p.t) * v * p.texel).r;\n"
     "    sum += abs(k - n) + p.trust * min(abs(k - l.c[i]), abs(n - l.c[i])); }\n"
     "  return sum + 0.0003 * length(v) + p.calm * min(length(v - l.near), 8.0); }\n"
     "fragment float4 seek(V in [[stage_in]], constant Phase &p [[buffer(0)]], texture2d<float> m [[texture(0)]], texture2d<float> a [[texture(1)]],\n"
     "                     texture2d<float> b [[texture(2)]], texture2d<float> coarse [[texture(3)]]) {\n"
     "  Look l; float2 around[5]; l.near = 0;\n"
     "  for (int i = 0; i < 5; i++) { l.at[i] = in.uv + (i ? float2(i & 1 ? 1 : -1, i < 3 ? 1 : -1) * p.spread * p.texel : 0); l.c[i] = m.sample(s, l.at[i]).r; }\n"
     "  if (!p.first) { float2 step = 1 / float2(coarse.get_width(), coarse.get_height()); float2 low = 1e4, high = -1e4, all = 0;\n"
     "    for (int i = 0; i < 5; i++) { float2 v = coarse.sample(s, in.uv + step * float2((i == 1) - (i == 2), (i == 3) - (i == 4))).rg;\n"
     "      around[i] = v; low = min(low, v); high = max(high, v); all += v; }\n"
     "    l.near = (all - low - high) / 3; }\n"
     "  float2 best = 0; float least = apart(l, best, p, a, b);\n"
     "  if (!p.first) for (int i = 0; i < 6; i++) { float2 v = i < 5 ? around[i] : l.near; float c = apart(l, v, p, a, b); if (c < least) least = c, best = v; }\n"
     "  float2 middle = best;\n"
     "  for (int y = -p.reach; y <= p.reach; y++) for (int x = -p.reach; x <= p.reach; x++) if (x || y) {\n"
     "    float2 v = middle + float2(x, y) * p.stride; float c = apart(l, v, p, a, b); if (c < least) least = c, best = v; }\n"
     "  return float4(best, least, 1); }\n"
     "static float3 color(float2 at, texture2d<float> l, texture2d<float> c) {\n"
     "  float y = (l.sample(s, at).r - 16.0 / 255) * 255 / 219; float2 k = (c.sample(s, at).rg - 128.0 / 255) * 255 / 224;\n"
     "  return float3(y + 1.5748 * k.g, y - 0.1873 * k.r - 0.4681 * k.g, y + 1.8556 * k.r); }\n"
     "fragment float4 sharpen(V in [[stage_in]], constant Phase &p [[buffer(0)]], texture2d<float> ml [[texture(0)]], texture2d<float> mc [[texture(1)]],\n"
     "                        texture2d<float> al [[texture(2)]], texture2d<float> ac [[texture(3)]], texture2d<float> bl [[texture(4)]],\n"
     "                        texture2d<float> bc [[texture(5)]], texture2d<float> a [[texture(6)]], texture2d<float> b [[texture(7)]], texture2d<float> move [[texture(8)]]) {\n"
     "  float2 v = move.sample(s, in.uv).rg * p.texel, qa = in.uv - p.t * v, qb = in.uv + (1 - p.t) * v;\n"
     "  float3 m = color(in.uv, ml, mc), la = color(qa, al, ac), lb = color(qb, bl, bc);\n"
     "  float3 da = abs(la - m), db = abs(lb - m);\n"
     "  float wa = (1 - p.t) * saturate(1.6 - 14 * max3(da.r, da.g, da.b)), wb = p.t * saturate(1.6 - 14 * max3(db.r, db.g, db.b));\n"
     "  float all = max(wa + wb, 1e-4), sure = saturate(all * 2.5);\n"
     "  float3 fine = ((a.sample(s, qa).rgb - la) * wa + (b.sample(s, qb).rgb - lb) * wb) / all;\n"
     "  float3 ha = a.sample(s, qa).rgb, hb = b.sample(s, qb).rgb, differ = abs(la - lb);\n"
     "  float agree = saturate(1.5 - 16 * max3(differ.r, differ.g, differ.b)) * saturate(1.8 - 7 * max(max3(da.r, da.g, da.b), max3(db.r, db.g, db.b)));\n"
     "  return float4(saturate(mix(m + fine * sure, mix(ha, hb, p.t), agree)), 1); }\n";
