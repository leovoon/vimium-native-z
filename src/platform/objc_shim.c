// Typed wrapper shim over objc_msgSend. The C compiler generates correct
// arm64 calls for each exact prototype (variadic calls from Zig misplace
// BOOL/float/struct arguments when passed through `...`).
#include <objc/message.h>
#include <objc/runtime.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ApplicationServices/ApplicationServices.h>

typedef id (*msg0_t)(id, SEL);
typedef id (*msg1_id_t)(id, SEL, id);
typedef id (*msg1_i64_t)(id, SEL, long long);
typedef id (*msg1_usize_t)(id, SEL, unsigned long);
typedef id (*msg1_u32_t)(id, SEL, unsigned int);
typedef id (*msg1_f64_t)(id, SEL, double);
typedef id (*msg1_bool_t)(id, SEL, bool);
typedef id (*msg1_zstr_t)(id, SEL, const char *);
typedef id (*msg2_id_id_t)(id, SEL, id, id);
typedef id (*msg2_sel_id_t)(id, SEL, SEL, id);
typedef id (*msg3_rect_u32_u32_bool_t)(id, SEL, CGRect, unsigned long, unsigned long, bool);
typedef id (*msg3_id_sel_id_t)(id, SEL, id, SEL, id);
typedef id (*msg3_ptr_usize_u64_t)(id, SEL, const void *, unsigned long, unsigned long long);

typedef void (*vmsg0_t)(id, SEL);
typedef void (*vmsg1_id_t)(id, SEL, id);
typedef void (*vmsg1_bool_t)(id, SEL, bool);
typedef void (*vmsg1_i64_t)(id, SEL, long long);
typedef void (*vmsg1_usize_t)(id, SEL, unsigned long);
typedef void (*vmsg1_f64_t)(id, SEL, double);
typedef void (*vmsg1_f32_t)(id, SEL, float);
typedef void (*vmsg1_rect_t)(id, SEL, CGRect);
typedef void (*vmsg1_point_t)(id, SEL, CGPoint);
typedef void (*vmsg2_rect_bool_t)(id, SEL, CGRect, bool);
typedef void (*vmsg2_id_id_t)(id, SEL, id, id);

typedef bool (*bmsg0_t)(id, SEL);
typedef bool (*bmsg1_id_t)(id, SEL, id);
typedef double (*fmsg0_t)(id, SEL);
typedef CGRect (*rmsg0_t)(id, SEL);
typedef long long (*lmsg0_t)(id, SEL);
typedef long long (*lmsg1_i64_t)(id, SEL, long long);
typedef unsigned long long (*umsg0_t)(id, SEL);

id msg0(id self, SEL sel) { return ((msg0_t)objc_msgSend)(self, sel); }
id msg1_id(id self, SEL sel, id a) { return ((msg1_id_t)objc_msgSend)(self, sel, a); }
id msg1_i64(id self, SEL sel, long long a) { return ((msg1_i64_t)objc_msgSend)(self, sel, a); }
id msg1_usize(id self, SEL sel, unsigned long a) { return ((msg1_usize_t)objc_msgSend)(self, sel, a); }
id msg1_u32(id self, SEL sel, unsigned int a) { return ((msg1_u32_t)objc_msgSend)(self, sel, a); }
id msg1_f64(id self, SEL sel, double a) { return ((msg1_f64_t)objc_msgSend)(self, sel, a); }
id msg1_bool(id self, SEL sel, bool a) { return ((msg1_bool_t)objc_msgSend)(self, sel, a); }
id msg1_zstr(id self, SEL sel, const char *a) { return ((msg1_zstr_t)objc_msgSend)(self, sel, a); }
id msg2_id_id(id self, SEL sel, id a, id b) { return ((msg2_id_id_t)objc_msgSend)(self, sel, a, b); }
id msg2_sel_id(id self, SEL sel, SEL a, id b) { return ((msg2_sel_id_t)objc_msgSend)(self, sel, a, b); }
id msg3_rect_u32_u32_bool(id self, SEL sel, CGRect r, unsigned long a, unsigned long b, bool d) {
    return ((msg3_rect_u32_u32_bool_t)objc_msgSend)(self, sel, r, a, b, d);
}
id msg3_id_sel_id(id self, SEL sel, id a, SEL b, id d) { return ((msg3_id_sel_id_t)objc_msgSend)(self, sel, a, b, d); }
id msg3_ptr_usize_u64(id self, SEL sel, const void *a, unsigned long b, unsigned long long d) { return ((msg3_ptr_usize_u64_t)objc_msgSend)(self, sel, a, b, d); }

void vmsg0(id self, SEL sel) { ((vmsg0_t)objc_msgSend)(self, sel); }
void vmsg1_id(id self, SEL sel, id a) { ((vmsg1_id_t)objc_msgSend)(self, sel, a); }
void vmsg1_bool(id self, SEL sel, bool a) { ((vmsg1_bool_t)objc_msgSend)(self, sel, a); }
void vmsg1_i64(id self, SEL sel, long long a) { ((vmsg1_i64_t)objc_msgSend)(self, sel, a); }
void vmsg1_usize(id self, SEL sel, unsigned long a) { ((vmsg1_usize_t)objc_msgSend)(self, sel, a); }
void vmsg1_f64(id self, SEL sel, double a) { ((vmsg1_f64_t)objc_msgSend)(self, sel, a); }
void vmsg1_f32(id self, SEL sel, float a) { ((vmsg1_f32_t)objc_msgSend)(self, sel, a); }
void vmsg1_rect(id self, SEL sel, CGRect r) { ((vmsg1_rect_t)objc_msgSend)(self, sel, r); }
void vmsg1_point(id self, SEL sel, CGPoint p) { ((vmsg1_point_t)objc_msgSend)(self, sel, p); }
void vmsg2_rect_bool(id self, SEL sel, CGRect r, bool a) { ((vmsg2_rect_bool_t)objc_msgSend)(self, sel, r, a); }
void vmsg2_id_id(id self, SEL sel, id a, id b) { ((vmsg2_id_id_t)objc_msgSend)(self, sel, a, b); }

bool bmsg0(id self, SEL sel) { return ((bmsg0_t)objc_msgSend)(self, sel); }
bool bmsg1_id(id self, SEL sel, id a) { return ((bmsg1_id_t)objc_msgSend)(self, sel, a); }
double fmsg0(id self, SEL sel) { return ((fmsg0_t)objc_msgSend)(self, sel); }
CGRect rmsg0(id self, SEL sel) { return ((rmsg0_t)objc_msgSend)(self, sel); }
long long lmsg0(id self, SEL sel) { return ((lmsg0_t)objc_msgSend)(self, sel); }
long long lmsg1_i64(id self, SEL sel, long long a) { return ((lmsg1_i64_t)objc_msgSend)(self, sel, a); }
unsigned long long umsg0(id self, SEL sel) { return ((umsg0_t)objc_msgSend)(self, sel); }

// Accessibility trust check with an optional system prompt. Building the
// options dictionary in Zig and calling AXIsProcessTrustedWithOptions through
// the Zig C ABI crashes inside HIServices on macOS 27, while the same call from
// C works; keep this call in C so the prompt path has the exact C ABI.
bool vn_ax_is_process_trusted(bool prompt) {
    if (!prompt) {
        return AXIsProcessTrustedWithOptions(NULL);
    }
    CFStringRef key = CFStringCreateWithBytes(NULL, (const UInt8 *)"AXTrustedCheckOptionPrompt", 26, kCFStringEncodingUTF8, false);
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(NULL, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(dict, key, kCFBooleanTrue);
    Boolean trusted = AXIsProcessTrustedWithOptions(dict);
    CFRelease(dict);
    CFRelease(key);
    return trusted;
}
