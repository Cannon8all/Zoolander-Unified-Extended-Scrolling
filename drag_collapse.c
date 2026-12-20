/* drag_collapse.c — collapse a full-width Scrolling column to 50% when a
 * modifier-free title-bar drag starts.
 *
 * The compositor's title-bar drag is an internal gesture: the config cannot
 * intercept it (no drag event, no bind, no pointer-position API). This
 * watcher reads raw evdev instead: on BTN_LEFT press it integrates relative
 * pointer motion; once the pointer has moved past MOVE_THRESHOLD while the
 * button is still held (a drag, not a click), it asks the compositor to
 * collapse the focused column via stack_columns.collapse_if_full(). The
 * native drag continues; the column shrinks mid-drag so the drop lands as a
 * clean half-width column.
 *
 * Build:  cc -O2 -o ~/.config/zoolander/drag_collapse drag_collapse.c
 * Run:    ~/.config/zoolander/drag_collapse >>drag_collapse.log 2>&1 &
 * Needs:  user in the `input` group; WAYLAND_DISPLAY=wayland-0.
 */
#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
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
#define ZCTL          "/usr/bin/zoolanderctl"

/* struct input_event, laid out by hand so the build needs no kernel
 * headers: two longs, two unsigned shorts, one int = 24 bytes. */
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

static struct dev devs[MAXDEV];
static int ndev;

static void log_msg(const char *msg)
{
    char buf[32];
    time_t t = time(NULL);
    strftime(buf, sizeof buf, "%H:%M:%S ", localtime(&t));
    fputs(buf, stderr);
    fputs(msg, stderr);
    fputc('\n', stderr);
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

static void handle_event(struct dev *d, const struct ev *e)
{
    if (e->type == EV_KEY && e->code == BTN_LEFT) {
        if (e->value == 1) {          /* button down: arm */
            d->press = 1;
            d->fired = 0;
            d->dx = d->dy = 0;
        } else if (e->value == 0) {   /* button up: disarm */
            d->press = 0;
        }
    } else if (e->type == EV_REL && d->press && !d->fired) {
        if (e->code == REL_X)
            d->dx += e->value;
        else if (e->code == REL_Y)
            d->dy += e->value;
        long mag = d->dx < 0 ? -d->dx : d->dx;
        long magy = d->dy < 0 ? -d->dy : d->dy;
        if (mag + magy >= MOVE_THRESHOLD) {
            d->fired = 1;
            d->press = 0;             /* one collapse per press */
            collapse();
            log_msg("drag detected -> collapse eval fired");
        }
    }
}

int main(void)
{
    signal(SIGCHLD, SIG_IGN);

    int lockfd = open(LOCKFILE, O_CREAT | O_RDWR, 0644);
    if (lockfd < 0) {
        log_msg("cannot open lockfile");
        return 1;
    }
    if (flock(lockfd, LOCK_EX | LOCK_NB) != 0) {
        log_msg("another daemon is running; exiting");
        return 0;
    }

    DIR *dir = opendir("/dev/input");
    if (!dir) {
        log_msg("cannot open /dev/input");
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
        log_msg("no readable input devices; exiting");
        return 1;
    }
    log_msg("watching input devices");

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