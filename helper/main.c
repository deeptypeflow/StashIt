/*
 * stashit-helper — setuid-root helper for StashIt
 * Moves selected whitelisted directories from the system partition to /var/stash
 * (same layout Cydia uses: /var/stash/_.XXXXXX/<name> + _.XXXXXX.lnk + symlink).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdarg.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <grp.h>
#include <time.h>
#include <limits.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/mount.h>
#include <sys/time.h>
#include <sys/utsname.h>
#include <copyfile.h>

#ifndef PATH_MAX
#define PATH_MAX 1024
#endif

#define STASH_ROOT "/var/stash"
#define MIN_FREE_MARGIN (16ULL * 1024 * 1024)
#define JOURNAL_PATH "/var/mobile/Library/Preferences/com.stashit.journal.log"
#define CACHE_PATH "/var/mobile/Library/Preferences/com.stashit.sizes2"
/* size cache written by StashIt 0.1.0/0.1.1: still consulted when auto-restoring
 * legacy stashes (e.g. fonts moved by an older build on iOS 7+) */
#define LEGACY_CACHE_PATH "/var/mobile/Library/Preferences/com.stashit.sizes"

typedef struct {
    const char *id;
    const char *path;
    const char *group;
} Entry;

static const Entry kEntries[] = {
    /* media & appearance */
    { "wallpaper",           "/Library/Wallpaper",                  "media"  },
    { "livepapers",          "/Library/LivePapers",                 "media"  },
    { "ringtones",           "/Library/Ringtones",                  "media"  },
    { "fonts",               "/System/Library/Fonts/Cache",         "media"  },
    { "fonts_sys",           "/System/Library/Fonts",               "media"  },
    { "uisounds",            "/System/Library/Audio/UISounds",      "media"  },
    /* languages & dictionaries */
    { "textinput",           "/System/Library/TextInput",           "lang"   },
    { "linguistic",          "/System/Library/LinguisticData",      "lang"   },
    { "dictionaries",        "/Library/Dictionaries",               "lang"   },
    { "assistant",           "/System/Library/Assistant",           "lang"   },
    { "preinstalled",        "/System/Library/PreinstalledAssets",  "lang"   },
    /* system */
    { "applications",        "/Applications",                       "system" },
    { "usrshare",            "/usr/share",                          "system" },
    { NULL, NULL, NULL }
};

/*
 * Paths that older StashIt builds allowed to stash, but which turned out to be
 * unsafe: system apps (Preferences, SpringBoard) are sandboxed and/or validate
 * their bundles, so relocating them to /var/stash breaks Wi-Fi/Bluetooth
 * settings and other UI. These are no longer offered; any stash of them made by
 * StashIt (recorded in our size cache) is restored automatically on the next
 * helper run.
 */
typedef struct {
    const char *id;
    const char *path;
} LegacyEntry;

static const LegacyEntry kLegacy[] = {
    { "libraryaudio",       "/Library/Audio" },
    { "keyboardlayouts",    "/System/Library/KeyboardLayouts" },
    { "springboardplugins", "/System/Library/SpringBoardPlugins" },
    { "prefpanes",          "/System/Library/PreferenceBundles" },
    { "weeapps",            "/System/Library/WeeAppPlugins" },
    { "accessibility",      "/System/Library/AccessibilityBundles" },
    { "screenreader",       "/System/Library/ScreenReader" },
    { "syncbundles",        "/System/Library/SyncBundles" },
    { "bulletin",           "/System/Library/BulletinBoardPlugins" },
    { "setupassistant",     "/System/Library/SetupAssistantBundles" },
    { "regionfeatures",     "/System/Library/RegionFeatures" },
    { "socialservices",     "/System/Library/SocialServices" },
    { "voiceservices",      "/System/Library/VoiceServices" },
    { "appsupport",         "/Library/Application Support" },
    /* fonts: older builds offered them on iOS 7+; on iOS 9.3.5 moving /System/Library/Fonts
     * breaks SpringBoard after respring, so new builds only offer the iOS 5-6 Fonts/Cache
     * and auto-restore a stashed Fonts on iOS 7+ if the helper still runs */
    { "fonts",              "/System/Library/Fonts/Cache" },
    { "fonts_sys",          "/System/Library/Fonts" },
    { NULL, NULL }
};

static unsigned char g_buf[262144];
static uint64_t g_copied = 0;

/* operation progress for the app UI: tiny text file in /tmp, polled by the app */
#define PROGRESS_PATH "/tmp/stashit.progress"
static uint64_t g_prog_total = 0;
static uint64_t g_prog_last = 0;
static int g_prog_copy = 0;

static void prog_emit(const char *kind, uint64_t done, uint64_t total) {
    FILE *f = fopen(PROGRESS_PATH, "w");
    if (!f)
        return;
    fprintf(f, "%s %llu %llu\n", kind, (unsigned long long)done, (unsigned long long)total);
    fclose(f);
}

static void prog_copy_tick(int force) {
    if (!g_prog_copy)
        return;
    if (!force && g_copied != g_prog_total && g_copied - g_prog_last < 131072)
        return;
    g_prog_last = g_copied;
    prog_emit("COPY", g_copied, g_prog_total);
}

/* ---------- small utils ---------- */

static void journal(const char *fmt, ...) {
    FILE *f = fopen(JOURNAL_PATH, "a");
    if (!f)
        return;
    time_t t = time(NULL);
    struct tm tmv;
    localtime_r(&t, &tmv);
    char ts[32];
    strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tmv);
    fprintf(f, "%s ", ts);
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fputc('\n', f);
    fclose(f);
}

static gid_t admin_gid(void) {
    struct group *g = getgrnam("admin");
    if (g)
        return g->gr_gid;
    return 80;
}

static int is_stash_dir(const char *p) {
    return strncmp(p, STASH_ROOT "/_.", strlen(STASH_ROOT "/_.")) == 0;
}

static const Entry *find_entry(const char *id) {
    for (int i = 0; kEntries[i].id; i++) {
        if (strcmp(kEntries[i].id, id) == 0)
            return &kEntries[i];
    }
    return NULL;
}

static int darwin_major(void) {
    static int cached = -1;
    if (cached < 0) {
        struct utsname u;
        cached = (uname(&u) == 0) ? atoi(u.release) : 0;
    }
    return cached;
}

/* iOS 7+ keeps fonts in /System/Library/Fonts/Core + AppFonts + Extra; iOS 5/6 uses
 * /System/Library/Fonts/Cache (older 8.x builds may still have a Cache folder, so
 * pick the right one instead of showing two "Fonts" rows).
 * Font stashing is only offered on iOS 5-6 (Darwin <= 13): on iOS 9.3.5 moving
 * /System/Library/Fonts broke SpringBoard after respring (wallpaper-only screen,
 * lost Wi-Fi/Bluetooth) and needed a reflash. */
static int has_new_fonts_layout(void) {
    struct stat st;
    return stat("/System/Library/Fonts/Core", &st) == 0 && S_ISDIR(st.st_mode);
}

static int entry_applicable(const Entry *e) {
    int newfonts = has_new_fonts_layout();
    if (!strcmp(e->id, "fonts"))
        return !newfonts && darwin_major() <= 13;
    if (!strcmp(e->id, "fonts_sys"))
        return 0;
    return 1;
}

static const char *base_name(const char *p) {
    const char *s = strrchr(p, '/');
    return s ? s + 1 : p;
}

static void parent_dir(const char *p, char *out, size_t n) {
    snprintf(out, n, "%s", p);
    char *s = strrchr(out, '/');
    if (s && s != out)
        *s = '\0';
    else if (s)
        s[1] = '\0';
}

static int mkdir_p(const char *path, mode_t mode) {
    struct stat st;
    /* stat(), not lstat(): "/var" is a symlink to "/private/var" on iOS */
    if (stat(path, &st) == 0)
        return S_ISDIR(st.st_mode) ? 0 : -1;
    char tmp[PATH_MAX];
    snprintf(tmp, sizeof(tmp), "%s", path);
    char *s = strrchr(tmp, '/');
    if (s && s != tmp) {
        *s = '\0';
        if (mkdir_p(tmp, mode) != 0)
            return -1;
    }
    if (mkdir(path, mode) != 0 && errno != EEXIST)
        return -1;
    return 0;
}

static int rm_rf(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0)
        return 0;
    if (S_ISDIR(st.st_mode)) {
        DIR *d = opendir(path);
        if (d) {
            struct dirent *de;
            while ((de = readdir(d))) {
                if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, ".."))
                    continue;
                char child[PATH_MAX];
                if (snprintf(child, sizeof(child), "%s/%s", path, de->d_name) < (int)sizeof(child))
                    rm_rf(child);
            }
            closedir(d);
        }
        return rmdir(path);
    }
    return unlink(path);
}

/* logical bytes (sum of st_size of regular files; never follows symlinks):
 * used for copy verification and progress */
static uint64_t dir_logical(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0)
        return 0;
    if (S_ISREG(st.st_mode))
        return (uint64_t)st.st_size;
    if (!S_ISDIR(st.st_mode))
        return 0;
    uint64_t total = 0;
    DIR *d = opendir(path);
    if (!d)
        return 0;
    struct dirent *de;
    while ((de = readdir(d))) {
        if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, ".."))
            continue;
        char child[PATH_MAX];
        if (snprintf(child, sizeof(child), "%s/%s", path, de->d_name) >= (int)sizeof(child))
            continue;
        total += dir_logical(child);
    }
    closedir(d);
    return total;
}

/* on-disk bytes (st_blocks * 512, dirs included): what is really freed or used.
 * HFS+ compression on the system partition makes logical sizes much larger than
 * the space actually reclaimed, so the UI and free-space checks use this. */
static uint64_t dir_alloc(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0)
        return 0;
    if (S_ISLNK(st.st_mode))
        return 0;
    uint64_t own = (uint64_t)st.st_blocks * 512ULL;
    if (!S_ISDIR(st.st_mode))
        return own;
    uint64_t total = own;
    DIR *d = opendir(path);
    if (!d)
        return total;
    struct dirent *de;
    while ((de = readdir(d))) {
        if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, ".."))
            continue;
        char child[PATH_MAX];
        if (snprintf(child, sizeof(child), "%s/%s", path, de->d_name) >= (int)sizeof(child))
            continue;
        total += dir_alloc(child);
    }
    closedir(d);
    return total;
}

static void free_space(const char *path, uint64_t *freeb, uint64_t *totalb) {
    struct statfs sf;
    if (statfs(path, &sf) == 0) {
        if (freeb)
            *freeb = (uint64_t)sf.f_bavail * (uint64_t)sf.f_bsize;
        if (totalb)
            *totalb = (uint64_t)sf.f_blocks * (uint64_t)sf.f_bsize;
    } else {
        if (freeb)
            *freeb = 0;
        if (totalb)
            *totalb = 0;
    }
}

/* copy src to dst (dst must not exist). returns 0 ok, -1 error. */
static int copy_entry(const char *src, const char *dst) {
    struct stat st;
    if (lstat(src, &st) != 0)
        return -1;
    struct timeval tv[2];
    tv[0].tv_sec = st.st_atime; tv[0].tv_usec = 0;
    tv[1].tv_sec = st.st_mtime; tv[1].tv_usec = 0;

    if (S_ISLNK(st.st_mode)) {
        char buf[PATH_MAX];
        ssize_t n = readlink(src, buf, sizeof(buf) - 1);
        if (n < 0)
            return -1;
        buf[n] = '\0';
        if (symlink(buf, dst) != 0)
            return -1;
        lchown(dst, st.st_uid, st.st_gid);
        return 0;
    }
    if (S_ISDIR(st.st_mode)) {
        if (mkdir(dst, 0700) != 0)
            return -1;
        DIR *d = opendir(src);
        if (!d)
            return -1;
        int rc = 0;
        struct dirent *de;
        while ((de = readdir(d))) {
            if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, ".."))
                continue;
            char sp[PATH_MAX], dp[PATH_MAX];
            if (snprintf(sp, sizeof(sp), "%s/%s", src, de->d_name) >= (int)sizeof(sp) ||
                snprintf(dp, sizeof(dp), "%s/%s", dst, de->d_name) >= (int)sizeof(dp)) {
                rc = -1;
                break;
            }
            if (copy_entry(sp, dp) != 0) {
                rc = -1;
                break;
            }
        }
        closedir(d);
        if (rc == 0) {
            chown(dst, st.st_uid, st.st_gid);
            chmod(dst, st.st_mode & 07777);
            utimes(dst, tv);
        }
        return rc;
    }
    if (S_ISREG(st.st_mode)) {
        /* copyfile preserves xattrs/flags/metadata, including HFS+ compression (com.apple.decmpfs)
         * used by iOS 8 system files: without it a stash->unstash roundtrip inflates disk usage. */
        if (copyfile(src, dst, NULL, COPYFILE_ALL) == 0) {
            g_copied += (uint64_t)st.st_size;
            prog_copy_tick(0);
            return 0;
        }
        /* fallback: plain byte copy (e.g. if copyfile() is unavailable) */
        int in = open(src, O_RDONLY);
        if (in < 0)
            return -1;
        int out = open(dst, O_WRONLY | O_CREAT | O_EXCL, 0600);
        if (out < 0) {
            close(in);
            return -1;
        }
        int rc = 0;
        for (;;) {
            ssize_t r = read(in, g_buf, sizeof(g_buf));
            if (r < 0) {
                if (errno == EINTR)
                    continue;
                rc = -1;
                break;
            }
            if (r == 0)
                break;
            ssize_t off = 0;
            while (off < r) {
                ssize_t w = write(out, g_buf + off, (size_t)(r - off));
                if (w < 0) {
                    if (errno == EINTR)
                        continue;
                    rc = -1;
                    break;
                }
                off += w;
            }
            if (rc != 0)
                break;
            g_copied += (uint64_t)r;
            prog_copy_tick(0);
        }
        if (rc == 0) {
            if (fchown(out, st.st_uid, st.st_gid) != 0)
                rc = -1;
            if (fchmod(out, st.st_mode & 07777) != 0)
                rc = -1;
        }
        close(out);
        close(in);
        if (rc != 0) {
            unlink(dst);
            return -1;
        }
        utimes(dst, tv);
        return 0;
    }
    /* sockets, fifos: skip */
    return 0;
}

/* ---------- state / recovery ---------- */

/* 0 missing, 1 real dir, 2 stashed (symlink into /var/stash), 3 other */
static int path_state(const char *path, char *target, size_t tn) {
    if (target && tn)
        target[0] = '\0';
    struct stat st;
    if (lstat(path, &st) != 0)
        return 0;
    if (S_ISLNK(st.st_mode)) {
        char buf[PATH_MAX];
        ssize_t n = readlink(path, buf, sizeof(buf) - 1);
        if (n > 0) {
            buf[n] = '\0';
            if (target && tn)
                snprintf(target, tn, "%s", buf);
            if (is_stash_dir(buf)) {
                struct stat ts;
                if (lstat(buf, &ts) == 0 && S_ISDIR(ts.st_mode))
                    return 2;
            }
        }
        return 3;
    }
    if (S_ISDIR(st.st_mode))
        return 1;
    return 3;
}

/* ---------- size cache ---------- */

static char *read_file(const char *path, size_t *len) {
    FILE *f = fopen(path, "r");
    if (!f)
        return NULL;
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        return NULL;
    }
    long n = ftell(f);
    if (n < 0 || n > 1024 * 1024) {
        fclose(f);
        return NULL;
    }
    rewind(f);
    char *buf = (char *)malloc((size_t)n + 1);
    if (!buf) {
        fclose(f);
        return NULL;
    }
    size_t got = fread(buf, 1, (size_t)n, f);
    buf[got] = '\0';
    fclose(f);
    if (len)
        *len = got;
    return buf;
}

static int cache_find(char *buf, const char *id, const char *state, const char *target, uint64_t *out) {
    if (!buf)
        return 0;
    char *p = buf;
    while (*p) {
        char *nl = strchr(p, '\n');
        if (nl)
            *nl = '\0';
        char *f1 = p;
        char *t1 = strchr(f1, '\t');
        char *f2 = t1 ? t1 + 1 : NULL;
        char *t2 = f2 ? strchr(f2, '\t') : NULL;
        char *f3 = t2 ? t2 + 1 : NULL;
        char *t3 = f3 ? strchr(f3, '\t') : NULL;
        char *f4 = t3 ? t3 + 1 : NULL;
        if (f4) {
            *t1 = '\0';
            *t2 = '\0';
            *t3 = '\0';
            if (strcmp(f1, id) == 0 && strcmp(f2, state) == 0 && strcmp(f3, target) == 0) {
                if (out)
                    *out = strtoull(f4, NULL, 10);
                return 1;
            }
        }
        if (!nl)
            break;
        p = nl + 1;
    }
    return 0;
}

static void cache_update(const char *id, const char *state, const char *target, uint64_t bytes) {
    size_t len = 0;
    char *buf = read_file(CACHE_PATH, &len);
    char tmp[PATH_MAX];
    if (snprintf(tmp, sizeof(tmp), "%s.tmp", CACHE_PATH) >= (int)sizeof(tmp)) {
        free(buf);
        return;
    }
    FILE *f = fopen(tmp, "w");
    if (!f) {
        free(buf);
        return;
    }
    int replaced = 0;
    if (buf) {
        char *p = buf;
        while (*p) {
            char *nl = strchr(p, '\n');
            if (nl)
                *nl = '\0';
            char *t = strchr(p, '\t');
            if (t) {
                *t = '\0';
                if (strcmp(p, id) == 0) {
                    fprintf(f, "%s\t%s\t%s\t%llu\n", id, state, target, (unsigned long long)bytes);
                    replaced = 1;
                } else {
                    *t = '\t';
                    fprintf(f, "%s\n", p);
                }
            }
            if (!nl)
                break;
            p = nl + 1;
        }
    }
    if (!replaced)
        fprintf(f, "%s\t%s\t%s\t%llu\n", id, state, target, (unsigned long long)bytes);
    fclose(f);
    rename(tmp, CACHE_PATH);
    free(buf);
}

static void recover_entry(const Entry *e) {
    char moved[PATH_MAX], restore[PATH_MAX];
    if (snprintf(moved, sizeof(moved), "%s.stashit-moved", e->path) >= (int)sizeof(moved))
        return;
    if (snprintf(restore, sizeof(restore), "%s.stashit-restore", e->path) >= (int)sizeof(restore))
        return;
    struct stat st;
    int have_path = (lstat(e->path, &st) == 0);
    int have_moved = (lstat(moved, &st) == 0);
    int have_restore = (lstat(restore, &st) == 0);
    if (have_moved && !have_path) {
        if (rename(moved, e->path) == 0)
            journal("recover: %s <- %s", e->path, moved);
    } else if (have_moved && have_path) {
        rm_rf(moved);
    }
    if (have_restore) {
        int hp = (lstat(e->path, &st) == 0);
        if (!hp) {
            if (rename(restore, e->path) == 0)
                journal("recover: %s <- %s", e->path, restore);
        } else {
            rm_rf(restore);
        }
    }
}

/* was this exact stash recorded by StashIt? check the current cache and the
 * 0.1.0/0.1.1 cache so stashes made before the cache file was renamed are found */
static int cache_has_stashed(const char *id, const char *target) {
    uint64_t dummy = 0;
    size_t clen = 0;
    char *cbuf = read_file(CACHE_PATH, &clen);
    int ours = cache_find(cbuf, id, "stashed", target, &dummy);
    free(cbuf);
    if (!ours) {
        cbuf = read_file(LEGACY_CACHE_PATH, &clen);
        ours = cache_find(cbuf, id, "stashed", target, &dummy);
        free(cbuf);
    }
    return ours;
}

/* put back paths from older StashIt builds that are no longer safe to stash.
 * require_cache=1: restore only if StashIt's cache recorded this stash;
 * require_cache=0: restore any symlink of this path into /var/stash/_.* (fonts on iOS 7+). */
static int restore_legacy_entry(const LegacyEntry *le, int require_cache) {
    struct stat st;
    if (lstat(le->path, &st) != 0 || !S_ISLNK(st.st_mode))
        return 0;
    char target[PATH_MAX];
    ssize_t n = readlink(le->path, target, sizeof(target) - 1);
    if (n <= 0)
        return 0;
    target[n] = '\0';
    if (!is_stash_dir(target))
        return 0;
    struct stat ts;
    if (lstat(target, &ts) != 0 || !S_ISDIR(ts.st_mode))
        return 0;
    if (require_cache && !cache_has_stashed(le->id, target))
        return 0;
    uint64_t bytes = dir_alloc(target);
    uint64_t logical = dir_logical(target);
    uint64_t rf = 0;
    free_space("/", &rf, NULL);
    if (rf < bytes + MIN_FREE_MARGIN) {
        journal("auto-restore skipped (no space) %s", le->path);
        return 0;
    }
    char restore[PATH_MAX];
    if (snprintf(restore, sizeof(restore), "%s.stashit-restore", le->path) >= (int)sizeof(restore))
        return 0;
    rm_rf(restore);
    g_copied = 0;
    g_prog_copy = 1;
    g_prog_total = logical;
    g_prog_last = 0;
    prog_copy_tick(1);
    int cerr = copy_entry(target, restore);
    prog_copy_tick(1);
    g_prog_copy = 0;
    if (cerr != 0 || g_copied != logical) {
        rm_rf(restore);
        return 0;
    }
    if (unlink(le->path) != 0) {
        rm_rf(restore);
        return 0;
    }
    if (rename(restore, le->path) != 0)
        return 0;
    char parent[PATH_MAX], lnk[PATH_MAX];
    parent_dir(target, parent, sizeof(parent));
    snprintf(lnk, sizeof(lnk), "%s.lnk", parent);
    rm_rf(target);
    rmdir(parent);
    unlink(lnk);
    cache_update(le->id, "removed", "-", bytes);
    journal("auto-restore %s <- %s (%llu bytes)", le->path, target, (unsigned long long)bytes);
    return 1;
}

static void restore_legacy(void) {
    int fm = darwin_major();
    for (int i = 0; kLegacy[i].id; i++) {
        int isfont = !strcmp(kLegacy[i].id, "fonts") || !strcmp(kLegacy[i].id, "fonts_sys");
        /* On iOS 5-6 stashing Fonts/Cache is safe and stays as chosen by the user.
         * On iOS 7+ (Darwin >= 14) moving /System/Library/Fonts breaks SpringBoard
         * and WebKit/Safari, so any font stash left by an older build is always
         * restored (even if the old cache file is gone). */
        if (isfont && fm < 14)
            continue;
        restore_legacy_entry(&kLegacy[i], isfont ? 0 : 1);
    }
}

/* ---------- commands ---------- */

static int cmd_list(int fresh) {
    restore_legacy();
    uint64_t rf = 0, rt = 0;
    free_space("/", &rf, &rt);
    printf("ROOT\t%llu\t%llu\n", (unsigned long long)rf, (unsigned long long)rt);

    size_t clen = 0;
    char *cbuf = fresh ? NULL : read_file(CACHE_PATH, &clen);
    int dirty = 0;
    enum { MAXE = 32 };
    static char rid[MAXE][64], rstate[MAXE][16], rtarget[MAXE][PATH_MAX];
    static uint64_t rbytes[MAXE];
    int rn = 0;

    int nent = 0;
    for (int i = 0; kEntries[i].id; i++)
        nent++;
    int proc = 0;
    prog_emit("LIST", 0, (uint64_t)nent);

    for (int i = 0; kEntries[i].id && rn < MAXE; i++) {
        const Entry *e = &kEntries[i];
        if (!entry_applicable(e)) {
            proc++;
            prog_emit("LIST", (uint64_t)proc, (uint64_t)nent);
            continue;
        }
        recover_entry(e);
        char target[PATH_MAX];
        int st = path_state(e->path, target, sizeof(target));
        const char *stname = st == 1 ? "real" : st == 2 ? "stashed" : st == 0 ? "missing" : "other";
        uint64_t bytes = 0;
        const char *key = (st == 2) ? target : "-";
        if (st == 1 || st == 2) {
            uint64_t cb = 0;
            if (cbuf && cache_find(cbuf, e->id, stname, key, &cb)) {
                bytes = cb;
            } else {
                bytes = dir_alloc(st == 2 ? target : e->path);
                dirty = 1;
            }
        }
        printf("ENTRY\t%s\t%s\t%s\t%llu\t%s\t%s\n", e->id, e->path, stname,
               (unsigned long long)bytes, e->group, st == 2 ? target : "");
        snprintf(rid[rn], sizeof(rid[rn]), "%s", e->id);
        snprintf(rstate[rn], sizeof(rstate[rn]), "%s", stname);
        snprintf(rtarget[rn], sizeof(rtarget[rn]), "%s", (st == 2) ? target : "-");
        rbytes[rn] = bytes;
        rn++;
        proc++;
        prog_emit("LIST", (uint64_t)proc, (uint64_t)nent);
    }

    if (dirty || fresh || !cbuf) {
        char tmp[PATH_MAX];
        if (snprintf(tmp, sizeof(tmp), "%s.tmp", CACHE_PATH) < (int)sizeof(tmp)) {
            FILE *f = fopen(tmp, "w");
            if (f) {
                for (int i = 0; i < rn; i++)
                    fprintf(f, "%s\t%s\t%s\t%llu\n", rid[i], rstate[i], rtarget[i], (unsigned long long)rbytes[i]);
                fclose(f);
                rename(tmp, CACHE_PATH);
            }
        }
    }
    free(cbuf);
    return 0;
}

static int err_out(const char *msg) {
    printf("ERR\t%s\n", msg);
    return 1;
}

static int cmd_stash(const Entry *e) {
    recover_entry(e);
    struct stat st;
    if (lstat(e->path, &st) != 0)
        return err_out("not found");
    if (S_ISLNK(st.st_mode))
        return err_out("already stashed or symlink");
    if (!S_ISDIR(st.st_mode))
        return err_out("not a directory");

    uint64_t bytes = dir_alloc(e->path);
    uint64_t logical = dir_logical(e->path);
    uint64_t vf = 0;
    free_space("/var", &vf, NULL);
    if (vf < bytes + MIN_FREE_MARGIN)
        return err_out("not enough free space on /var");

    if (mkdir_p(STASH_ROOT, 0755) != 0)
        return err_out("cannot create /var/stash");

    char tmpl[PATH_MAX];
    snprintf(tmpl, sizeof(tmpl), "%s/_.XXXXXX", STASH_ROOT);
    if (!mkdtemp(tmpl))
        return err_out("mkdtemp failed");
    chmod(tmpl, 0755);
    chown(tmpl, 0, admin_gid());

    char lnk[PATH_MAX], dst[PATH_MAX], moved[PATH_MAX];
    snprintf(lnk, sizeof(lnk), "%s.lnk", tmpl);
    snprintf(dst, sizeof(dst), "%s/%s", tmpl, base_name(e->path));
    snprintf(moved, sizeof(moved), "%s.stashit-moved", e->path);

    g_prog_copy = 1;
    g_prog_total = logical;
    g_prog_last = 0;
    g_copied = 0;
    prog_emit("COPY", 0, logical);
    if (copy_entry(e->path, dst) != 0) {
        int se = errno;
        g_prog_copy = 0;
        rm_rf(tmpl);
        char m[128];
        snprintf(m, sizeof(m), "copy failed: %s", strerror(se));
        return err_out(m);
    }
    if (g_copied != logical) {
        g_prog_copy = 0;
        rm_rf(tmpl);
        return err_out("copy verification failed (size mismatch)");
    }
    prog_copy_tick(1);
    g_prog_copy = 0;

    FILE *lf = fopen(lnk, "w");
    if (!lf) {
        int se = errno;
        rm_rf(tmpl);
        char m[128];
        snprintf(m, sizeof(m), "cannot write .lnk: %s", strerror(se));
        return err_out(m);
    }
    fputs(e->path, lf);
    fclose(lf);
    chmod(lnk, 0644);

    if (rename(e->path, moved) != 0) {
        int se = errno;
        rm_rf(tmpl);
        unlink(lnk);
        char m[128];
        snprintf(m, sizeof(m), "rename failed: %s", strerror(se));
        return err_out(m);
    }
    if (symlink(dst, e->path) != 0) {
        int se = errno;
        rename(moved, e->path);
        rm_rf(tmpl);
        unlink(lnk);
        char m[128];
        snprintf(m, sizeof(m), "symlink failed: %s", strerror(se));
        return err_out(m);
    }
    rm_rf(moved);
    cache_update(e->id, "stashed", dst, bytes);
    journal("stash %s -> %s (%llu bytes)", e->path, dst, (unsigned long long)bytes);
    printf("OK\t%llu\t%s\n", (unsigned long long)bytes, dst);
    return 0;
}

static int cmd_unstash(const Entry *e) {
    recover_entry(e);
    struct stat st;
    if (lstat(e->path, &st) != 0)
        return err_out("not found");
    if (!S_ISLNK(st.st_mode))
        return err_out("not stashed");
    char target[PATH_MAX];
    ssize_t n = readlink(e->path, target, sizeof(target) - 1);
    if (n <= 0)
        return err_out("readlink failed");
    target[n] = '\0';
    if (!is_stash_dir(target))
        return err_out("symlink does not point to /var/stash");
    struct stat ts;
    if (lstat(target, &ts) != 0 || !S_ISDIR(ts.st_mode))
        return err_out("stash target missing");

    uint64_t bytes = dir_alloc(target);
    uint64_t logical = dir_logical(target);
    uint64_t rf = 0;
    free_space("/", &rf, NULL);
    if (rf < bytes + MIN_FREE_MARGIN)
        return err_out("not enough free space on system partition");

    char restore[PATH_MAX];
    snprintf(restore, sizeof(restore), "%s.stashit-restore", e->path);
    rm_rf(restore);

    g_prog_copy = 1;
    g_prog_total = logical;
    g_prog_last = 0;
    g_copied = 0;
    prog_emit("COPY", 0, logical);
    if (copy_entry(target, restore) != 0) {
        int se = errno;
        g_prog_copy = 0;
        rm_rf(restore);
        char m[128];
        snprintf(m, sizeof(m), "copy back failed: %s", strerror(se));
        return err_out(m);
    }
    if (g_copied != logical) {
        g_prog_copy = 0;
        rm_rf(restore);
        return err_out("copy verification failed (size mismatch)");
    }
    prog_copy_tick(1);
    g_prog_copy = 0;
    if (unlink(e->path) != 0) {
        int se = errno;
        rm_rf(restore);
        char m[128];
        snprintf(m, sizeof(m), "unlink failed: %s", strerror(se));
        return err_out(m);
    }
    if (rename(restore, e->path) != 0) {
        int se = errno;
        char m[128];
        snprintf(m, sizeof(m), "restore rename failed: %s (recover on next start)", strerror(se));
        return err_out(m);
    }
    char parent[PATH_MAX], lnk[PATH_MAX];
    parent_dir(target, parent, sizeof(parent));
    snprintf(lnk, sizeof(lnk), "%s.lnk", parent);
    rm_rf(target);
    rmdir(parent);
    unlink(lnk);
    cache_update(e->id, "real", "-", bytes);
    journal("unstash %s <- %s (%llu bytes)", e->path, target, (unsigned long long)bytes);
    printf("OK\t%llu\t%s\n", (unsigned long long)bytes, e->path);
    return 0;
}

int main(int argc, char **argv) {
    /* setuid root helper: drop to a clean root identity */
    setgid(0);
    setuid(0);

    umask(022);
    if (argc < 2)
        return err_out("usage: list | stash <id> | unstash <id> | recover | restorelegacy");

    const char *cmd = argv[1];
    if (!strcmp(cmd, "list"))
        return cmd_list(argc >= 3 && !strcmp(argv[2], "fresh"));
    if (!strcmp(cmd, "restorelegacy")) {
        restore_legacy();
        printf("OK\n");
        return 0;
    }
    if (!strcmp(cmd, "recover")) {
        for (int i = 0; kEntries[i].id; i++)
            recover_entry(&kEntries[i]);
        restore_legacy();
        printf("OK\n");
        return 0;
    }
    if (!strcmp(cmd, "stash") || !strcmp(cmd, "unstash")) {
        if (argc < 3)
            return err_out("missing id");
        const Entry *e = find_entry(argv[2]);
        if (!e)
            return err_out("unknown id");
        if (!entry_applicable(e))
            return err_out("not applicable on this iOS");
        if (geteuid() != 0)
            return err_out("not running as root (setuid bit missing?)");
        return !strcmp(cmd, "stash") ? cmd_stash(e) : cmd_unstash(e);
    }
    return err_out("unknown command");
}
