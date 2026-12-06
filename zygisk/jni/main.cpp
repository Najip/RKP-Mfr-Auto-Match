#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <sched.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/system_properties.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <sys/xattr.h>
#include <time.h>
#include <unistd.h>

#include "zygisk.hpp"

namespace {

// --- Per-app manufacturer overlay (stock-global mode, detector apps) ---------
// On devices that must keep the real global ro.product.manufacturer (e.g. the
// Meizu 20 camera HAL), the companion bind-mounts a patched copy of the
// build_prop context area into the detector app's own mount namespace, and the
// in-app module re-maps the property area so every read path sees the keybox
// manufacturer. Holeless patch: only the value slot + serial length byte change.
namespace ovl {

constexpr uint32_t kPropAreaMagic = 0x504f5250u;  // "PROP"
constexpr uint32_t kDataOff = 128u;
constexpr size_t kPropValueMax = 92u;
constexpr size_t kNameOff = 4u + kPropValueMax;  // serial(4) + value(92)
constexpr size_t kMaxArea = 2u * 1024u * 1024u;

static const char* kOvlDir = "/dev/rkp_mfr_auto";
static const char* kOvlFile = "/dev/rkp_mfr_auto/build_prop";
static const char* kTargetProp = "ro.product.manufacturer";

// __system_properties_init() re-maps the property area (bionic ResetAccess) after
// the overlay file is bind-mounted, so libc stops returning the value inherited
// from zygote. It is not in the NDK's libc stub, so resolve it at runtime via
// dlsym instead of linking it directly; if the device's libc does not expose it,
// the overlay is skipped and the module falls back to the Java spoof.
using reinit_fn = int (*)();
static reinit_fn reinit_props_fn() {
    return reinterpret_cast<reinit_fn>(dlsym(RTLD_DEFAULT, "__system_properties_init"));
}

static uint32_t rd32(const uint8_t* b, size_t o) {
    return (uint32_t)b[o] | ((uint32_t)b[o + 1] << 8) | ((uint32_t)b[o + 2] << 16) |
           ((uint32_t)b[o + 3] << 24);
}

// Compare a NUL-terminated name stored at [s, end) with t; false if it runs past end.
static bool name_eq(const uint8_t* s, const uint8_t* end, const char* t) {
    for (;;) {
        if (s >= end) return false;
        char c = (char)*s;
        if (c != *t) return false;
        if (c == '\0') return true;
        ++s;
        ++t;
    }
}

// Walk the trie; return the absolute offset of the prop_info for `target`, or 0.
static size_t find_prop(const uint8_t* buf, size_t len, const char* target) {
    if (len < kDataOff + 20u) return 0;
    uint32_t stack[8192];
    int sp = 0;
    stack[sp++] = 0;
    long guard = 0;
    while (sp > 0) {
        if (++guard > 1000000) break;  // corruption guard
        uint32_t rel = stack[--sp];
        size_t base = kDataOff + (size_t)rel;
        if (base + 20u > len) continue;
        uint32_t prop = rd32(buf, base + 4);
        uint32_t left = rd32(buf, base + 8);
        uint32_t right = rd32(buf, base + 12);
        uint32_t children = rd32(buf, base + 16);
        if (prop) {
            size_t pb = kDataOff + (size_t)prop;
            if (pb + kNameOff <= len && name_eq(buf + pb + kNameOff, buf + len, target)) return pb;
        }
        if (left && sp < 8192) stack[sp++] = left;
        if (right && sp < 8192) stack[sp++] = right;
        if (children && sp < 8192) stack[sp++] = children;
    }
    return 0;
}

// Produce a patched copy of `src` (len bytes) into `out` (len bytes) with the
// manufacturer value set to `mfr`. Holeless: only the value slot + serial
// length byte change. Returns false if the prop is absent or mfr too long.
static bool patch_mfr(const uint8_t* src, size_t len, const char* mfr, uint8_t* out) {
    size_t mlen = strlen(mfr);
    if (mlen >= kPropValueMax) return false;
    size_t pb = find_prop(src, len, kTargetProp);
    if (!pb || pb + 4 + kPropValueMax > len) return false;
    memcpy(out, src, len);
    memset(out + pb + 4, 0, kPropValueMax);
    memcpy(out + pb + 4, mfr, mlen);
    uint32_t serial = rd32(src, pb);
    uint32_t ns = ((uint32_t)mlen << 24) | (serial & 0x00FFFFFFu);
    out[pb] = (uint8_t)(ns & 0xff);
    out[pb + 1] = (uint8_t)((ns >> 8) & 0xff);
    out[pb + 2] = (uint8_t)((ns >> 16) & 0xff);
    out[pb + 3] = (uint8_t)((ns >> 24) & 0xff);
    return true;
}

static size_t read_file(const char* path, uint8_t** out) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0 || (size_t)st.st_size > kMaxArea) {
        close(fd);
        return 0;
    }
    size_t n = (size_t)st.st_size;
    uint8_t* b = (uint8_t*)malloc(n);
    if (!b) {
        close(fd);
        return 0;
    }
    size_t got = 0;
    while (got < n) {
        ssize_t r = read(fd, b + got, n - got);
        if (r <= 0) break;
        got += (size_t)r;
    }
    close(fd);
    if (got != n) {
        free(b);
        return 0;
    }
    *out = b;
    return n;
}

static ssize_t read_small(const char* path, char* buf, size_t sz) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    ssize_t r = read(fd, buf, sz - 1);
    close(fd);
    if (r < 0) return -1;
    buf[r] = '\0';
    return r;
}

// Find which /dev/__properties__ context file holds ro.product.manufacturer.
static bool resolve_ctx(char* out, size_t outsz) {
    DIR* d = opendir("/dev/__properties__");
    if (!d) return false;
    struct dirent* e;
    bool found = false;
    while ((e = readdir(d)) != nullptr) {
        if (e->d_name[0] == '.') continue;
        char path[PATH_MAX];
        int w = snprintf(path, sizeof path, "/dev/__properties__/%s", e->d_name);
        if (w < 0 || (size_t)w >= sizeof path) continue;
        uint8_t* b = nullptr;
        size_t n = read_file(path, &b);
        if (!n) continue;
        bool hit = n >= kDataOff + 20u && rd32(b, 8) == kPropAreaMagic &&
                   find_prop(b, n, kTargetProp) != 0;
        free(b);
        if (hit) {
            size_t l = strlen(path);
            if (l < outsz) {
                memcpy(out, path, l + 1);
                found = true;
            }
            break;
        }
    }
    closedir(d);
    return found;
}

static bool copy_selinux_label(const char* from, const char* to) {
    char lbl[256];
    ssize_t n = getxattr(from, "security.selinux", lbl, sizeof lbl);
    if (n <= 0) return false;
    return setxattr(to, "security.selinux", lbl, (size_t)n, 0) == 0;
}

// Build the cached patched context file at kOvlFile.
static bool build_cached(const char* ctx, const char* mfr) {
    uint8_t* src = nullptr;
    size_t n = read_file(ctx, &src);
    if (!n) return false;
    uint8_t* o = (uint8_t*)malloc(n);
    if (!o) {
        free(src);
        return false;
    }
    bool ok = patch_mfr(src, n, mfr, o);
    free(src);
    if (!ok) {
        free(o);
        return false;
    }
    char tmp[PATH_MAX];
    int w = snprintf(tmp, sizeof tmp, "%s.tmp", kOvlFile);
    if (w < 0 || (size_t)w >= sizeof tmp) {
        free(o);
        return false;
    }
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) {
        free(o);
        return false;
    }
    size_t wr = 0;
    while (wr < n) {
        ssize_t r = write(fd, o + wr, n - wr);
        if (r <= 0) break;
        wr += (size_t)r;
    }
    close(fd);
    free(o);
    if (wr != n) {
        unlink(tmp);
        return false;
    }
    if (!copy_selinux_label(ctx, tmp) || rename(tmp, kOvlFile) != 0) {
        unlink(tmp);
        return false;
    }
    return true;
}

static ino_t ns_ino(pid_t pid) {
    char p[64];
    snprintf(p, sizeof p, "/proc/%d/ns/mnt", (int)pid);
    struct stat st;
    if (stat(p, &st) != 0) return 0;
    return st.st_ino;
}

static pid_t find_zygote() {
    DIR* d = opendir("/proc");
    if (!d) return -1;
    struct dirent* e;
    pid_t z32 = -1;
    while ((e = readdir(d)) != nullptr) {
        const char* s = e->d_name;
        if (!*s) continue;
        bool num = true;
        for (const char* p = s; *p; ++p) {
            if (*p < '0' || *p > '9') {
                num = false;
                break;
            }
        }
        if (!num) continue;
        char cp[64];
        snprintf(cp, sizeof cp, "/proc/%s/cmdline", s);
        char buf[64];
        if (read_small(cp, buf, sizeof buf) <= 0) continue;
        if (strcmp(buf, "zygote64") == 0) {
            closedir(d);
            return (pid_t)atoi(s);
        }
        if (strcmp(buf, "zygote") == 0 && z32 < 0) z32 = (pid_t)atoi(s);
    }
    closedir(d);
    return z32;
}

// Runs in a forked child: enter the app's mount ns and bind-mount the overlay.
// Returns 0 ok, 2 if the app still shares zygote's ns (refuse, would leak), 1 otherwise.
static int child_mount(pid_t app, const char* src, const char* target, ino_t zyg_ino) {
    ino_t ti = ns_ino(app);
    if (ti == 0) return 1;
    if (zyg_ino != 0 && ti == zyg_ino) return 2;
    char p[64];
    snprintf(p, sizeof p, "/proc/%d/ns/mnt", (int)app);
    int nf = open(p, O_RDONLY | O_CLOEXEC);
    if (nf < 0) return 1;
    if (setns(nf, CLONE_NEWNS) != 0) {
        close(nf);
        return 1;
    }
    close(nf);
    if (mount(src, target, nullptr, MS_BIND, nullptr) != 0) return 1;
    return 0;
}

static char g_ctx[PATH_MAX] = {0};
static bool g_ctx_ok = false;
static bool g_ctx_tried = false;
static char g_cached_mfr[kPropValueMax] = {0};

// Companion side: ensure the cached file exists for `mfr`, then bind-mount it
// into the app's own mount namespace. Returns true only if the mount landed.
static bool do_overlay(pid_t app, const char* mfr) {
    if (!reinit_props_fn()) return false;  // no in-process re-map -> fall back to Java spoof
    if (!g_ctx_tried) {
        g_ctx_tried = true;
        g_ctx_ok = resolve_ctx(g_ctx, sizeof g_ctx);
    }
    if (!g_ctx_ok) return false;
    if (strcmp(g_cached_mfr, mfr) != 0) {
        mkdir(kOvlDir, 0771);
        if (!build_cached(g_ctx, mfr)) return false;
        strncpy(g_cached_mfr, mfr, sizeof g_cached_mfr - 1);
        g_cached_mfr[sizeof g_cached_mfr - 1] = '\0';
    }
    pid_t zy = find_zygote();
    ino_t zyg = (zy > 0) ? ns_ino(zy) : 0;
    pid_t c = fork();
    if (c < 0) return false;
    if (c == 0) _exit(child_mount(app, kOvlFile, g_ctx, zyg));
    int st = 0;
    if (waitpid(c, &st, 0) < 0) return false;
    return WIFEXITED(st) && WEXITSTATUS(st) == 0;
}

static pid_t peer_pid(int fd) {
    struct ucred cr;
    socklen_t l = sizeof cr;
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cr, &l) == 0) return cr.pid;
    return -1;
}

}  // namespace ovl

constexpr const char *kMfrPath = "/data/adb/rkp_mfr_auto.mfr";
constexpr const char *kRealMfrPath = "/data/adb/rkp_mfr_auto.real_mfr";
constexpr const char *kConfPath = "/data/adb/rkp_mfr_auto.conf";
constexpr const char *kExcludePath = "/data/adb/rkp_mfr_auto.exclude";
constexpr const char *kModePath = "/data/adb/rkp_mfr_auto.mode";
constexpr const char *kCamAutoPath = "/data/adb/rkp_mfr_auto.cam_auto";
constexpr const char *kDebugLogPath = "/data/adb/rkp_mfr_auto.log";
constexpr off_t kMaxLogBytes = 256 * 1024;

// Detector apps compare the RKP keybox manufacturer with Build fields. They get
// the keybox manufacturer in-process so the comparison sees one consistent
// value; the global attestation-ID property can then stay aligned with OMK.
constexpr const char *kDetectorPackages[] = {
    "com.eltavine.duckdetector",
    "io.github.vvb2060.keyattestation",
    "icu.nullptr.nativetest",
    "com.reveny.nativecheck",
    "io.github.vvb2060.mahoshojo",
    "com.byxiaorun.detector",
    "io.github.huskydg.memorydetector",
    "com.zhenxi.hunter",
};

// Root managers and WebUI hosts always keep the real manufacturer (no toggle): they never need the spoofed value,
// and the manager's own "Device model" line should show the phone as it is. Forks with a changed package name are
// not covered; those can be turned on in the Apps tab like any other app.
constexpr const char *kManagerPackages[] = {
    "me.weishu.kernelsu",           // KernelSU
    "com.rifsxd.ksunext",           // KernelSU Next
    "com.sukisu.nova",              // SukiSU Ultra
    "com.sukisu.ultra",             // SukiSU Ultra (older builds)
    "com.resukisu.resukisu",        // ReSukiSU / BakaSU
    "me.bmax.apatch",               // APatch
    "com.topjohnwu.magisk",         // Magisk
    "io.github.huskydg.magisk",     // Kitsune Mask
    "com.dergoogler.mmrl",          // MMRL
    "com.dergoogler.mmrl.wx",       // WebUI X
    "io.github.a13e300.ksuwebui",   // KsuWebUI
};

// Action returned by companion:
// 0 = do nothing (dlclose immediately)
// 1 = stealth Java Build.MANUFACTURER set + dlclose (zero maps left behind)
// 2 = full native PLT hook + Java Build.MANUFACTURER set (Pixel Camera only)
// 3 = stealth Java spoof to the keybox manufacturer + dlclose (detector apps)
// 4 = companion bind-mounted a per-app build_prop overlay; in-app re-map + Java set
//     + dlclose (detector apps in stock-global mode; falls back to 3 if unavailable)
enum Action : uint8_t {
    ACTION_NONE = 0,
    ACTION_STEALTH_JAVA = 1,
    ACTION_FULL_CAMERA = 2,
    ACTION_STEALTH_SPOOF = 3,
    ACTION_OVERLAY = 4,
};

struct CompanionReply {
    uint8_t action;
    uint8_t hook_vendor;
    char target_mfr[PROP_VALUE_MAX];
};

static char g_target_mfr[PROP_VALUE_MAX] = {0};
static bool g_hook_vendor = false;

using prop_callback_t = void (*)(void *, const char *, const char *, uint32_t);
using prop_read_cb_t = void (*)(const prop_info *, prop_callback_t, void *);
using prop_get_t = int (*)(const char *, char *);

static prop_read_cb_t orig_read_callback = nullptr;
static prop_get_t orig_prop_get = nullptr;

static bool is_target_prop(const char *name) {
    if (!name) return false;
    if (strcmp(name, "ro.product.manufacturer") == 0) return true;
    if (strcmp(name, "ro.product.manufacturer_for_attestation") == 0) return true;
    if (g_hook_vendor && strcmp(name, "ro.product.vendor.manufacturer") == 0) return true;
    return false;
}

struct CallbackWrap {
    prop_callback_t orig_cb;
    void *orig_cookie;
};

static void wrapped_prop_callback(void *cookie, const char *name, const char *value, uint32_t serial) {
    auto *w = static_cast<CallbackWrap *>(cookie);
    if (g_target_mfr[0] != '\0' && is_target_prop(name)) {
        w->orig_cb(w->orig_cookie, name, g_target_mfr, serial);
    } else {
        w->orig_cb(w->orig_cookie, name, value, serial);
    }
}

static void hooked_read_callback(const prop_info *pi, prop_callback_t callback, void *cookie) {
    if (!orig_read_callback) return;
    if (g_target_mfr[0] != '\0' && callback) {
        CallbackWrap w{callback, cookie};
        orig_read_callback(pi, wrapped_prop_callback, &w);
        return;
    }
    orig_read_callback(pi, callback, cookie);
}

static int hooked_prop_get(const char *name, char *value) {
    if (g_target_mfr[0] != '\0' && value && is_target_prop(name)) {
        size_t len = strlen(g_target_mfr);
        if (len >= PROP_VALUE_MAX) len = PROP_VALUE_MAX - 1;
        memcpy(value, g_target_mfr, len);
        value[len] = '\0';
        return static_cast<int>(len);
    }
    return orig_prop_get ? orig_prop_get(name, value) : 0;
}

static bool read_exact(int fd, void *buf, size_t len) {
    auto *p = static_cast<uint8_t *>(buf);
    while (len > 0) {
        ssize_t n = read(fd, p, len);
        if (n <= 0) return false;
        p += n;
        len -= static_cast<size_t>(n);
    }
    return true;
}

static bool write_exact(int fd, const void *buf, size_t len) {
    const auto *p = static_cast<const uint8_t *>(buf);
    while (len > 0) {
        ssize_t n = write(fd, p, len);
        if (n <= 0) return false;
        p += n;
        len -= static_cast<size_t>(n);
    }
    return true;
}

static void trim_line(char *s) {
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == '\n' || s[len - 1] == '\r' || s[len - 1] == ' ' || s[len - 1] == '\t')) {
        s[--len] = '\0';
    }
}

static bool pkg_matches(const char *proc_name, const char *pattern) {
    size_t plen = strlen(pattern);
    if (plen == 0) return false;
    if (strncmp(proc_name, pattern, plen) != 0) return false;
    char next = proc_name[plen];
    return next == '\0' || next == ':';
}

static bool file_has_package(const char *path, const char *proc_name) {
    FILE *fp = fopen(path, "r");
    if (!fp) return false;
    char line[256];
    while (fgets(line, sizeof(line), fp)) {
        trim_line(line);
        if (line[0] == '\0' || line[0] == '#') continue;
        if (pkg_matches(proc_name, line)) {
            fclose(fp);
            return true;
        }
    }
    fclose(fp);
    return false;
}

static bool is_camera_package(const char *proc_name) {
    // Only filled by post-fs-data.sh when the real Pixel Camera is installed
    // on a real Pixel or a Pixel based ROM.
    if (!proc_name || proc_name[0] == '\0') return false;
    return file_has_package(kCamAutoPath, proc_name);
}

static bool read_single_line(const char *path, char *out, size_t out_sz);

static bool is_user_whitelisted(const char *proc_name) {
    if (!proc_name || proc_name[0] == '\0') return false;
    return file_has_package(kExcludePath, proc_name);
}

// App list mode (WebUI Apps tab): "black" (default, also when the file is missing or unreadable) = every app keeps its
// real manufacturer except the listed ones; "white" = only the listed apps keep it.
static bool is_blacklist_mode() {
    char mode[16] = {0};
    return !(read_single_line(kModePath, mode, sizeof(mode)) && strcmp(mode, "white") == 0);
}

static bool is_detector_package(const char *proc_name) {
    if (!proc_name || proc_name[0] == '\0') return false;
    for (const char *pkg : kDetectorPackages) {
        if (pkg_matches(proc_name, pkg)) return true;
    }
    return false;
}

static bool is_manager_package(const char *proc_name) {
    if (!proc_name || proc_name[0] == '\0') return false;
    for (const char *pkg : kManagerPackages) {
        if (pkg_matches(proc_name, pkg)) return true;
    }
    return false;
}

static bool read_single_line(const char *path, char *out, size_t out_sz) {
    FILE *fp = fopen(path, "r");
    if (!fp) return false;
    bool ok = false;
    if (fgets(out, static_cast<int>(out_sz), fp)) {
        trim_line(out);
        ok = (out[0] != '\0');
    }
    fclose(fp);
    return ok;
}

// Hardcoded in blacklist mode, so the list can never change what happens to them:
// - Google's core packages keep the spoofed value (the same as in the default mode); a restored value would break them.
// - Pixel Camera stays with its own fixer (is_camera_package, only filled on a real Pixel / Pixel based ROM). On any other
//   device it is left alone as before, instead of being swept up by "every app except the listed ones".
// Google's core apps must keep the keybox manufacturer: Play Integrity compares what they see with the keybox, and
// given the real manufacturer back ("every app except the listed ones"), integrity drops to BASIC. Play services names
// most of its processes with a dot (com.google.android.gms.unstable is Play Integrity / DroidGuard, also .persistent,
// .ui, ...), not only with a colon, so these are matched with both. pkg_matches (colon only) missed gms.unstable.
static bool pkg_or_subprocess(const char *proc_name, const char *pkg) {
    size_t n = strlen(pkg);
    return strncmp(proc_name, pkg, n) == 0 && (proc_name[n] == '\0' || proc_name[n] == ':' || proc_name[n] == '.');
}
static bool is_hardcoded_package(const char *proc_name) {
    return pkg_or_subprocess(proc_name, "com.google.android.gms") || pkg_or_subprocess(proc_name, "com.google.android.gsf") ||
           pkg_or_subprocess(proc_name, "com.android.vending") || pkg_matches(proc_name, "com.google.android.GoogleCamera");
}

static void append_debug_log(const char *proc_name, const CompanionReply &reply, bool stock_global, bool is_cam, bool is_wl) {
    struct stat st{};
    const char *mode = "a";
    if (stat(kDebugLogPath, &st) == 0 && st.st_size > kMaxLogBytes) {
        mode = "w";
    }
    FILE *lf = fopen(kDebugLogPath, mode);
    if (!lf) return;
    time_t now = time(nullptr);
    struct tm tm_buf{};
    localtime_r(&now, &tm_buf);
    char ts[32] = {0};
    strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tm_buf);
    const char *act_str = "DLCLOSE";
    if (reply.action == ACTION_FULL_CAMERA) act_str = "FULL_CAM_RESTORE";
    else if (reply.action == ACTION_OVERLAY) act_str = "OVERLAY_MOUNT+REMAP+DLCLOSE";
    else if (reply.action == ACTION_STEALTH_SPOOF) act_str = "DETECTOR_SPOOF+DLCLOSE";
    else if (reply.action == ACTION_STEALTH_JAVA) act_str = stock_global ? "STEALTH_SPOOF+DLCLOSE" : "STEALTH_RESTORE+DLCLOSE";
    fprintf(lf, "[%s] [zygisk] %s -> %s mfr=%s (stock_global=%d cam=%d wl=%d)\n",
            ts, proc_name, act_str,
            reply.target_mfr[0] ? reply.target_mfr : "-",
            stock_global ? 1 : 0, is_cam ? 1 : 0, is_wl ? 1 : 0);
    fclose(lf);
    chmod(kDebugLogPath, 0644);
}

static void companion_handler(int fd) {
    CompanionReply reply{};
    uint32_t name_len = 0;
    if (!read_exact(fd, &name_len, sizeof(name_len)) || name_len == 0 || name_len >= 256) {
        write_exact(fd, &reply, sizeof(reply));
        return;
    }

    char proc_name[256] = {0};
    if (!read_exact(fd, proc_name, name_len)) {
        return;
    }
    proc_name[name_len] = '\0';

    bool spoof_vendor = false;
    bool debug_log = false;
    bool stock_global = false;
    if (FILE *cf = fopen(kConfPath, "r")) {
        char line[128];
        while (fgets(line, sizeof(line), cf)) {
            trim_line(line);
            if (strcmp(line, "SPOOF_VENDOR_MFR=1") == 0) spoof_vendor = true;
            else if (strcmp(line, "DEBUG_LOG=1") == 0) debug_log = true;
            else if (strcmp(line, "STOCK_GLOBAL_MFR=1") == 0) stock_global = true;
        }
        fclose(cf);
    }

    bool is_cam = is_camera_package(proc_name);
    bool listed = is_user_whitelisted(proc_name);
    bool is_detector = is_detector_package(proc_name);
    // is_wl = "this app gets its real manufacturer back". Whitelist mode: the listed apps (excluding detector apps).
    // Blacklist mode: all apps except the listed ones, the detector apps, Pixel Camera and Google's core packages.
    bool is_wl = is_blacklist_mode() ? (!listed && !is_detector && !is_cam && !is_hardcoded_package(proc_name)) : (listed && !is_detector);
    // root managers: always the real manufacturer, whatever the list or its mode says
    if (is_manager_package(proc_name)) is_wl = true;

    if (stock_global) {
        // Stock global mode: ro.product.manufacturer stays stock globally so the DenyList,
        // banking apps and a manufacturer-sensitive camera HAL (e.g. the Meizu 20) stay
        // untouched. Non-whitelisted apps get the keybox manufacturer per-app instead:
        //  - detector apps: bind-mount a patched build_prop into the app's own mount
        //    namespace and re-map the property area in-process, so libc / getprop / mmap
        //    all read the keybox manufacturer with no hook and the global prop untouched.
        //    Falls back to the Java-only spoof if the mount or re-map is not possible.
        //  - other apps: the Java Build spoof as before.
        if (!is_cam && !is_wl) {
            char mfr[PROP_VALUE_MAX] = {0};
            if (read_single_line(kMfrPath, mfr, sizeof(mfr))) {
                strncpy(reply.target_mfr, mfr, sizeof(reply.target_mfr) - 1);
                if (is_detector) {
                    char real[PROP_VALUE_MAX] = {0};
                    __system_property_get("ro.product.manufacturer", real);
                    pid_t app = ovl::peer_pid(fd);
                    if (app > 0 && real[0] != '\0' && strcmp(mfr, real) != 0 &&
                        ovl::do_overlay(app, mfr)) {
                        reply.action = ACTION_OVERLAY;
                    } else {
                        reply.action = ACTION_STEALTH_SPOOF;  // fallback: Java only
                    }
                } else {
                    reply.action = ACTION_STEALTH_JAVA;
                }
            }
        }
    } else {
        // Default mode: ro.product.manufacturer is set globally to RKP mfr so detectors pass
        // with zero Zygisk maps.
        // - Pixel Camera (real Pixel / Pixel based ROM only) gets full native+Java restore to real_mfr.
        // - User-whitelisted apps get stealth Java restore + immediate dlclose (zero maps).
        // - Detector apps get the keybox manufacturer in-process so their RKP checks see a
        //   consistent Build value even though the global attestation ID follows OMK.
        if (is_cam) {
            if (read_single_line(kRealMfrPath, reply.target_mfr, sizeof(reply.target_mfr))) {
                reply.action = ACTION_FULL_CAMERA;
                reply.hook_vendor = spoof_vendor ? 1 : 0;
            }
        } else if (is_wl) {
            if (read_single_line(kRealMfrPath, reply.target_mfr, sizeof(reply.target_mfr))) {
                reply.action = ACTION_STEALTH_JAVA;
            }
        } else if (is_detector) {
            if (read_single_line(kMfrPath, reply.target_mfr, sizeof(reply.target_mfr))) {
                reply.action = ACTION_STEALTH_SPOOF;
            }
        }
    }

    if (debug_log) {
        append_debug_log(proc_name, reply, stock_global, is_cam, is_wl);
    }

    write_exact(fd, &reply, sizeof(reply));
}

static bool find_lib_dev_inode(const char *lib_suffix, dev_t *out_dev, ino_t *out_ino) {
    FILE *fp = fopen("/proc/self/maps", "r");
    if (!fp) return false;
    char line[512];
    bool found = false;
    while (fgets(line, sizeof(line), fp)) {
        unsigned int maj = 0, min = 0;
        unsigned long long ino = 0;
        char path[256] = {0};
        if (sscanf(line, "%*x-%*x %*4s %*x %x:%x %llu %255s", &maj, &min, &ino, path) == 4) {
            size_t plen = strlen(path);
            size_t slen = strlen(lib_suffix);
            if (plen >= slen && strcmp(path + plen - slen, lib_suffix) == 0) {
                *out_dev = makedev(maj, min);
                *out_ino = static_cast<ino_t>(ino);
                found = true;
                break;
            }
        }
    }
    fclose(fp);
    return found;
}

static void set_build_field(JNIEnv *env, jclass build_cls, const char *field_name, const char *val) {
    jfieldID fid = env->GetStaticFieldID(build_cls, field_name, "Ljava/lang/String;");
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return;
    }
    if (!fid) return;
    jstring jval = env->NewStringUTF(val);
    if (!jval) {
        if (env->ExceptionCheck()) env->ExceptionClear();
        return;
    }
    env->SetStaticObjectField(build_cls, fid, jval);
    if (env->ExceptionCheck()) env->ExceptionClear();
    env->DeleteLocalRef(jval);
}

class RkpMfrModule : public zygisk::ModuleBase {
public:
    void onLoad(zygisk::Api *api, JNIEnv *env) override {
        api_ = api;
        env_ = env;
    }

    void preServerSpecialize(zygisk::ServerSpecializeArgs *) override {
        api_->setOption(zygisk::Option::DLCLOSE_MODULE_LIBRARY);
    }

    void preAppSpecialize(zygisk::AppSpecializeArgs *args) override {
        if (!args || !args->nice_name) {
            api_->setOption(zygisk::Option::DLCLOSE_MODULE_LIBRARY);
            return;
        }

        const char *raw_name = env_->GetStringUTFChars(args->nice_name, nullptr);
        if (!raw_name) {
            api_->setOption(zygisk::Option::DLCLOSE_MODULE_LIBRARY);
            return;
        }

        char proc_name[256] = {0};
        strncpy(proc_name, raw_name, sizeof(proc_name) - 1);
        env_->ReleaseStringUTFChars(args->nice_name, raw_name);

        int fd = api_->connectCompanion();
        if (fd < 0) {
            api_->setOption(zygisk::Option::DLCLOSE_MODULE_LIBRARY);
            return;
        }

        uint32_t len = static_cast<uint32_t>(strlen(proc_name));
        CompanionReply reply{};
        bool ok = write_exact(fd, &len, sizeof(len)) &&
                  write_exact(fd, proc_name, len) &&
                  read_exact(fd, &reply, sizeof(reply));
        close(fd);

        if (!ok || reply.action == ACTION_NONE || reply.target_mfr[0] == '\0') {
            api_->setOption(zygisk::Option::DLCLOSE_MODULE_LIBRARY);
            return;
        }

        strncpy(g_target_mfr, reply.target_mfr, sizeof(g_target_mfr) - 1);
        g_target_mfr[sizeof(g_target_mfr) - 1] = '\0';
        g_hook_vendor = (reply.hook_vendor != 0);
        action_ = reply.action;

        if (action_ == ACTION_OVERLAY) {
            // The companion already bind-mounted the patched build_prop into this
            // app's own mount namespace; re-map the property area in-process so
            // libc, getprop and any fresh mmap all read the overlaid manufacturer.
            // (Resolved at runtime; the companion only returns ACTION_OVERLAY when it
            // is available.) postAppSpecialize still sets the Java Build fields.
            ovl::reinit_fn reinit = ovl::reinit_props_fn();
            if (reinit) reinit();
        }
        if (action_ == ACTION_STEALTH_JAVA || action_ == ACTION_STEALTH_SPOOF ||
            action_ == ACTION_OVERLAY) {
            // Unload immediately after postAppSpecialize sets Java Build fields
            // so neither this .so nor libzygisk.so stays in /proc/self/maps.
            api_->setOption(zygisk::Option::DLCLOSE_MODULE_LIBRARY);
            return;
        }

        // ACTION_FULL_CAMERA: restore stock manufacturer natively + in Java for camera apps
        dev_t dev = 0;
        ino_t ino = 0;
        if (find_lib_dev_inode("/libandroid_runtime.so", &dev, &ino)) {
            api_->pltHookRegister(
                dev, ino,
                "__system_property_read_callback",
                reinterpret_cast<void *>(hooked_read_callback),
                reinterpret_cast<void **>(&orig_read_callback));
            api_->pltHookRegister(
                dev, ino,
                "__system_property_get",
                reinterpret_cast<void *>(hooked_prop_get),
                reinterpret_cast<void **>(&orig_prop_get));
            api_->pltHookCommit();
        }
    }

    void postAppSpecialize(const zygisk::AppSpecializeArgs *) override {
        if (action_ == ACTION_NONE || g_target_mfr[0] == '\0') return;

        jclass build_cls = env_->FindClass("android/os/Build");
        if (env_->ExceptionCheck() || !build_cls) {
            env_->ExceptionClear();
            return;
        }

        set_build_field(env_, build_cls, "MANUFACTURER", g_target_mfr);
        set_build_field(env_, build_cls, "MANUFACTURER_FOR_ATTESTATION", g_target_mfr);
        env_->DeleteLocalRef(build_cls);
    }

private:
    zygisk::Api *api_ = nullptr;
    JNIEnv *env_ = nullptr;
    uint8_t action_ = ACTION_NONE;
};

} // namespace

REGISTER_ZYGISK_MODULE(RkpMfrModule)
REGISTER_ZYGISK_COMPANION(companion_handler)
