/* drag_collapse.c — two drag gestures the compositor cannot expose to
 * config (its title-bar drag is internal: no drag event, no bind, no
 * pointer API), watched here from raw evdev:
 *
 *  1. COLLAPSE: a left-drag past MOVE_THRESHOLD collapses a full-width
 *     focused column to 50% mid-drag (stack_columns.collapse_if_full),
 *     so the drop lands as a clean half-width column.
 *  2. SPLIT-ON-DROP: while the button is held, the drag ghost's position
 *     is sampled from layout_info (~25 Hz, throttled, only while moving).
 *     On release, if the ghost centre sits in the TOP or BOTTOM 30% band
 *     of another window (same output not enforced yet; addresses only),
 *     the two are paired into a vertical 50/50 stack via
 *     zl_split.drag_split(dragged, target, order) once the native drop
 *     has committed. Centre drops keep the native insert/swap behaviour.
 *
 * If layout_info never reports the ghost position, the split silently
 * never fires (self-probing); touch the probe file to log decisions:
 *     touch /tmp/drag_split_probe.log.enabled
 * Kill switch for the split gesture:
 *     touch ~/.config/zoolander/drag_split_disabled
 *
 * Build:  cc -O2 -o ~/.config/zoolander/drag_collapse drag_collapse.c
 * Run:    ~/.config/zoolander/drag_collapse >/dev/null 2>&1 &
 * Needs:  user in the `input` group; WAYLAND_DISPLAY=wayland-0.
 */
#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/select.h>
#include <time.h>
#include <unistd.h>

#define EV_KEY        0x01
#define EV_REL        0x02
#define BTN_LEFT      0x110
#define REL_X         0x00
#define REL_Y         0x01
#define MOVE_THRESHOLD 25 /* integrated px separating a drag from a click */
#define MAXDEV        64
#define EVSZ          24  /* sizeof(struct input_event) on x86_64 */
#define LOCKFILE      "/home/cannonball/.config/zoolander/drag_collapse.lock"
#define KILLFILE      "/home/cannonball/.config/zoolander/drag_split_disabled"
#define PROBEFILE     "/tmp/drag_split_probe.log.enabled"
#define PROBELOG      "/tmp/drag_split_probe.log"
#define ZCTL          "/usr/bin/zoolanderctl"
#define POLL_MS       40  /* layout_info poll interval while dragging */
#define MAXWINS       64
#define LAYOUT_BUF    65536

struct ev {
    long sec, usec;
    unsigned short type, code;
    int value;
};

struct dev {
    int fd;
    int press, fired;
    long dx, dy;
    char acc[256]; /* partial-event carry */
    int acclen;
};

struct win {
    int a;
    int x, y, w, h;      /* geom */
    int sx, sy, sw, sh;  /* shown */
    int skip;            /* floating or hidden: never a split target */
};

static struct dev devs[MAXDEV];
static int ndev;

static char lbuf[LAYOUT_BUF];

/* ------------------------------------------------------------------ */
/* layout_info fetching + minimal parsing (pattern scan, no JSON lib) */
/* ------------------------------------------------------------------ */

static int fetch_layout(void)
{
    FILE *p = popen(ZCTL " eval 'return zl.layout_info()'", "r");
    if (!p)
        return -1;
    size_t n = fread(lbuf, 1, sizeof lbuf - 1, p);
    pclose(p);
    lbuf[n] = '\0';
    return (int)n;
}

/* Parse four comma-separated ints starting at p; return past the last. */
static const char *scan_rect(const char *p, int *v)
{
    for (int i = 0; i < 4; i++) {
        char *end;
        v[i] = (int)strtol(p, &end, 10);
        if (end == p)
            return NULL;
        p = end;
        if (i < 3) {
            if (*p != ',')
                return NULL;
            p++;
        }
    }
    return p;
}

static int parse_windows(const char *s, struct win *out, int max, int *focus)
{
    int n = 0;
    *focus = -1;
    const char *f = strstr(s, "\"focus\":");
    if (f)
        *focus = (int)strtol(f + 8, NULL, 10);
    const char *p = s;
    while (n < max) {
        const char *obj = strstr(p, "{\"a\":");
        if (!obj)
            break;
        const char *nxt = strstr(obj + 5, "{\"a\":");
        const char *objend = nxt ? nxt : s + strlen(s);
        struct win w;
        memset(&w, 0, sizeof w);
        char *end;
        w.a = (int)strtol(obj + 5, &end, 10);
        if (end == obj + 5) {
            p = obj + 5;
            continue;
        }
        const char *g = strstr(obj, "\"geom\":[");
        if (g && g < objend)
            scan_rect(g + 7, (int *)&w.x); /* x,y,w,h contiguous */
        const char *sh = strstr(obj, "\"shown\":[");
        if (sh && sh < objend)
            scan_rect(sh + 8, (int *)&w.sx);
        w.skip = (strstr(obj, "\"floating\":true") &&
                  strstr(obj, "\"floating\":true") < objend) ||
                 (strstr(obj, "\"hidden\":true") &&
                  strstr(obj, "\"hidden\":true") < objend);
        out[n++] = w;
        p = objend;
    }
    return n;
}

static long long now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* ------------------------------------------------------------------ */
/* drag state: ghost sampling while held, zone decision on release     */
/* ------------------------------------------------------------------ */

static struct {
    int active;            /* left button held */
    int focus;             /* focused address during the drag */
    struct win base;       /* dragged window's rect at press */
    struct win last;       /* dragged window's rect at last poll */
    int geom_moved, shown_moved;
    struct win snap[MAXWINS];
    int nsnap;             /* last full snapshot */
    long long last_poll;
} dg;

static const struct win *find_win(struct win *list, int n, int addr)
{
    for (int i = 0; i < n; i++)
        if (list[i].a == addr)
            return &list[i];
    return NULL;
}

static void drag_poll(void)
{
    long long t = now_ms();
    if (t - dg.last_poll < POLL_MS)
        return;
    dg.last_poll = t;
    if (fetch_layout() <= 0)
        return;
    struct win snap[MAXWINS];
    int focus;
    int n = parse_windows(lbuf, snap, MAXWINS, &focus);
    if (n <= 0)
        return;
    if (focus > 0)
        dg.focus = focus;
    memcpy(dg.snap, snap, sizeof snap[0] * (size_t)n);
    dg.nsnap = n;
    const struct win *f = find_win(snap, n, dg.focus);
    if (!f)
        return;
    dg.last = *f;
    if (dg.base.x == f->x && dg.base.y == f->y &&
        dg.base.w == f->w && dg.base.h == f->h)
        dg.geom_moved = 0;
    else
        dg.geom_moved = 1;
    if (dg.base.sx == f->sx && dg.base.sy == f->sy &&
        dg.base.sw == f->sw && dg.base.sh == f->sh)
        dg.shown_moved = 0;
    else
        dg.shown_moved = 1;
}

static void probe_log(const char *fmt, ...)
    __attribute__((format(printf, 1, 2)));

static void probe_log(const char *fmt, ...)
{
    if (access(PROBEFILE, F_OK) != 0)
        return;
    FILE *p = fopen(PROBELOG, "a");
    if (!p)
        return;
    va_list ap;
    va_start(ap, fmt);
    vfprintf(p, fmt, ap);
    va_end(ap);
    fputc('\n', p);
    fclose(p);
}

static void collapse(void)
{
    pid_t p = fork();
    if (p == 0) {
        setenv("WAYLAND_DISPLAY", "wayland-0", 1);
        execl(ZCTL, "zoolanderctl", "eval",
              "return tostring(_G.zl_stack.collapse_if_full())", (char *)NULL);
        _exit(127);
    }
    /* parent does not wait: SIGCHLD is ignored, so the child reaps itself */
}

/* Decide the split for a completed drag and fire it after the native
 * drop commits. No-op unless the ghost visibly moved (i.e. layout_info
 * really reports drag positions) and the release point lands in a
 * top/bottom band of another window. */
static void drag_release(void)
{
    dg.active = 0;
    if (!dg.geom_moved && !dg.shown_moved) {
        probe_log("release: ghost never moved; no split");
        return;
    }
    if (access(KILLFILE, F_OK) == 0)
        return;
    /* release point: the ghost rect (geom preferred, shown as fallback) */
    struct win ghost = dg.last;
    if (!dg.geom_moved && dg.shown_moved) {
        ghost.x = dg.last.sx;
        ghost.y = dg.last.sy;
        ghost.w = dg.last.sw;
        ghost.h = dg.last.sh;
    }
    int pcx = ghost.x + ghost.w / 2;
    int pcy = ghost.y + ghost.h / 2;
    const struct win *target = NULL;
    const char *order = NULL;
    for (int i = 0; i < dg.nsnap; i++) {
        const struct win *w = &dg.snap[i];
        if (w->a == dg.focus || w->skip)
            continue;
        if (pcx < w->x || pcx >= w->x + w->w ||
            pcy < w->y || pcy >= w->y + w->h)
            continue;
        if (pcy - w->y < w->h * 3 / 10)
            order = "d";        /* dropped in the top band */
        else if (pcy - w->y > w->h * 7 / 10)
            order = "t";        /* dropped in the bottom band */
        else
            continue;           /* centre: native behaviour stands */
        target = w;
        break;
    }
    if (!target) {
        probe_log("release: no top/bottom-band target; native drop stands");
        return;
    }
    /* wait for the native drop to commit: dragged window's rect settles */
    struct win prev = dg.last;
    for (int k = 0; k < 5; k++) {
        struct timespec ts = {0, 40 * 1000 * 1000};
        nanosleep(&ts, NULL);
        if (fetch_layout() <= 0)
            break;
        struct win snap[MAXWINS];
        int focus;
        int n = parse_windows(lbuf, snap, MAXWINS, &focus);
        if (n <= 0)
            break;
        const struct win *f = find_win(snap, n, dg.focus);
        if (f && f->x == prev.x && f->y == prev.y &&
            f->w == prev.w && f->h == prev.h)
            break;              /* settled */
        if (f)
            prev = *f;
    }
    probe_log("release: F=%d P=(%d,%d) T=%d order=%s -> drag_split",
              dg.focus, pcx, pcy, target->a, order);
    char evalbuf[128];
    snprintf(evalbuf, sizeof evalbuf,
             "return tostring(_G.zl_split.drag_split(%d, %d, \"%s\"))",
             dg.focus, target->a, order);
    pid_t p = fork();
    if (p == 0) {
        setenv("WAYLAND_DISPLAY", "wayland-0", 1);
        execl(ZCTL, "zoolanderctl", "eval", evalbuf, (char *)NULL);
        _exit(127);
    }
}

static void handle_event(struct dev *d, const struct ev *e)
{
    if (e->type == EV_KEY && e->code == BTN_LEFT) {
        if (e->value == 1) {          /* button down: arm */
            d->press = 1;
            d->fired = 0;
            d->dx = d->dy = 0;
            dg.active = 1;
            dg.geom_moved = dg.shown_moved = 0;
            dg.nsnap = 0;
            dg.last_poll = 0;
            drag_poll();              /* press-time snapshot */
            dg.base = dg.last;
        } else if (e->value == 0) {   /* button up: disarm */
            d->press = 0;
            if (dg.active)
                drag_release();
        }
    } else if (e->type == EV_REL) {
        if (d->press) {
            if (!d->fired) {
                if (e->code == REL_X)
                    d->dx += e->value;
                else if (e->code == REL_Y)
                    d->dy += e->value;
                long mag = d->dx < 0 ? -d->dx : d->dx;
                long magy = d->dy < 0 ? -d->dy : d->dy;
                if (mag + magy >= MOVE_THRESHOLD) {
                    d->fired = 1;
                    collapse();
                }
            }
            if (dg.active)
                drag_poll();          /* sample the ghost while moving */
        }
    }
}

int main(void)
{
    signal(SIGCHLD, SIG_IGN);

    int lockfd = open(LOCKFILE, O_CREAT | O_RDWR, 0644);
    if (lockfd < 0) {
        return 1;
    }
    if (flock(lockfd, LOCK_EX | LOCK_NB) != 0) {
        return 0;
    }

    DIR *dir = opendir("/dev/input");
    if (!dir) {
        return 1;
    }
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL && ndev < MAXDEV) {
        if (strncmp(ent->d_name, "event", 5) != 0)
            continue;
        char path[512];
        snprintf(path, sizeof path, "/dev/input/%s", ent->d_name);
        int fd = open(path, O_RDONLY);
        if (fd < 0)
            continue;
        devs[ndev].fd = fd;
        ndev++;
    }
    closedir(dir);
    if (ndev == 0) {
        return 1;
    }

    fd_set readfds;
    for (;;) {
        FD_ZERO(&readfds);
        int maxfd = -1;
        for (int i = 0; i < ndev; i++) {
            FD_SET(devs[i].fd, &readfds);
            if (devs[i].fd > maxfd)
                maxfd = devs[i].fd;
        }
        if (select(maxfd + 1, &readfds, NULL, NULL, NULL) <= 0)
            continue;
        for (int i = 0; i < ndev; i++) {
            struct dev *d = &devs[i];
            if (!FD_ISSET(d->fd, &readfds))
                continue;
            char tmp[512];
            ssize_t n = read(d->fd, tmp, sizeof tmp);
            if (n <= 0)
                continue;
            if (d->acclen + (size_t)n >= sizeof d->acc) {
                /* pathological: drop the carry and start fresh */
                d->acclen = 0;
            }
            memcpy(d->acc + d->acclen, tmp, (size_t)n);
            d->acclen += (int)n;
            while (d->acclen >= EVSZ) {
                struct ev e;
                memcpy(&e, d->acc, EVSZ);
                handle_event(d, &e);
                int left = d->acclen - EVSZ;
                memmove(d->acc, d->acc + EVSZ, (size_t)left);
                d->acclen = left;
            }
        }
    }
    return 0;
}