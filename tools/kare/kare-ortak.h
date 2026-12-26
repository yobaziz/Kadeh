// Köprü ile kadeh-kare'nin ortak dili.
#include <stdint.h>
enum { kSourceCount = 5, kMiddleCount = 2 };
struct kare_hello { uint32_t source[kSourceCount], middle[kMiddleCount]; };  // IOSurface numaraları
struct kare_job { uint8_t before, after, middle; };                          // cevap: 1 bayt, 0 olmadıysa
