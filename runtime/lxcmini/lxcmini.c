/* lxcmini: minimal container launcher for the DSH engine on Android.
 * Real kernel namespaces + chroot; no proot, no third-party runtime.
 *
 * Host network stays shared so the app reaches the engine on 127.0.0.1.
 * The parent (host ns) waits on the container's PID 1 and forwards signals,
 * so killing the launch chain tears the container down instead of orphaning it. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <unistd.h>

static pid_t g_child = -1;

static void die(const char *what) {
    fprintf(stderr, "lxcmini: %s: %s\n", what, strerror(errno));
    exit(127);
}

/* Forward termination signals to the container's PID 1 so the namespace dies
 * with the launch chain rather than leaving an orphaned engine. */
static void forward(int sig) {
    if (g_child > 0) kill(g_child, sig);
}

static void ensure_dir(const char *path) {
    mkdir(path, 0755); /* EEXIST and read-only parents are fine */
}

static void mnt(const char *src, const char *tgt, const char *type,
                unsigned long flags, const char *data) {
    ensure_dir(tgt);
    if (mount(src, tgt, type, flags, data) != 0 && errno != EBUSY)
        fprintf(stderr, "lxcmini: mount %s -> %s: %s\n", src, tgt, strerror(errno));
}

/* spec is SRC or SRC:DST; DST defaults to SRC. */
static void bind_path(const char *spec) {
    char buf[512];
    snprintf(buf, sizeof buf, "%s", spec);
    char *colon = strchr(buf, ':');
    const char *src = buf, *dst;
    if (colon) { *colon++ = '\0'; dst = colon; } else dst = buf;
    ensure_dir(dst);
    if (mount(src, dst, NULL, MS_BIND | MS_REC, NULL) != 0 && errno != EBUSY)
        fprintf(stderr, "lxcmini: bind %s -> %s: %s\n", src, dst, strerror(errno));
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "usage: lxcmini <rootfs> [-b src[:dst]]... -- <cmd> [args...]\n");
        return 2;
    }
    const char *rootfs = argv[1];
    int i = 2;
    const char *binds[64];
    int nbinds = 0;
    while (i < argc && strcmp(argv[i], "--") != 0) {
        if (strcmp(argv[i], "-b") == 0 && i + 1 < argc) {
            if (nbinds < 64) binds[nbinds++] = argv[i + 1];
            i += 2;
        } else {
            fprintf(stderr, "lxcmini: unknown option %s\n", argv[i]);
            return 2;
        }
    }
    if (i < argc && strcmp(argv[i], "--") == 0) i++;
    if (i >= argc) { fprintf(stderr, "lxcmini: no command\n"); return 2; }

    /* Host network stays shared: the app probes 127.0.0.1 on the picked port. */
    if (unshare(CLONE_NEWNS | CLONE_NEWPID | CLONE_NEWUTS | CLONE_NEWIPC) != 0)
        die("unshare");

    pid_t pid = fork();
    if (pid < 0) die("fork");
    if (pid > 0) {
        /* Parent: host namespace. Watch our own parent (the su chain) and the
         * container, so a torn-down launch never leaves a running engine. */
        g_child = pid;
        prctl(PR_SET_PDEATHSIG, SIGTERM);
        if (getppid() == 1) forward(SIGTERM); /* parent already gone */
        struct sigaction sa;
        memset(&sa, 0, sizeof sa);
        sa.sa_handler = forward;
        sigaction(SIGTERM, &sa, NULL);
        sigaction(SIGINT, &sa, NULL);
        sigaction(SIGHUP, &sa, NULL);
        int st = 0;
        while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
        return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
    }

    /* Child: PID 1 of the new PID namespace. Watch the launcher too, so a
     * SIGKILL on the launcher (which cannot be caught) still tears the
     * container down through this signal rather than orphaning the engine. */
    prctl(PR_SET_PDEATHSIG, SIGTERM);
    if (getppid() == 1) _exit(0); /* launcher already gone */
    if (mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) != 0)
        die("make-rprivate");
    if (chroot(rootfs) != 0) die("chroot");
    if (chdir("/") != 0) die("chdir");

    mnt("proc", "/proc", "proc", MS_NOSUID | MS_NOEXEC | MS_NODEV, NULL);
    mnt("sysfs", "/sys", "sysfs", MS_NOSUID | MS_NOEXEC | MS_NODEV | MS_RDONLY, NULL);
    mnt("devtmpfs", "/dev", "devtmpfs", MS_NOSUID, "mode=755");
    /* User-mounted devtmpfs instances are an empty tree on this kernel (the
     * boot instance keeps the kernel's nodes), so create the standard nodes
     * here. /dev/ptmx (c 5 2) plus the devpts mounted at /dev/pts below is
     * the layout openpty(3) expects: the kernel resolves the ptmx node to the
     * devpts instance in the same directory. */
    static const struct { const char *path; mode_t mode; unsigned maj, min; } nodes[] = {
        {"/dev/null",    0666, 1, 3},
        {"/dev/zero",    0666, 1, 5},
        {"/dev/full",    0666, 1, 7},
        {"/dev/random",  0666, 1, 8},
        {"/dev/urandom", 0666, 1, 9},
        {"/dev/tty",     0666, 5, 0},
        {"/dev/ptmx",    0666, 5, 2},
    };
    for (size_t n = 0; n < sizeof nodes / sizeof nodes[0]; n++) {
        dev_t dev = makedev(nodes[n].maj, nodes[n].min);
        struct stat st;
        /* This devtmpfs tree outlives a run: a redirect into a missing node
         * leaves a plain file there, so replace anything that is not it. */
        if (stat(nodes[n].path, &st) == 0 && S_ISCHR(st.st_mode) && st.st_rdev == dev) continue;
        unlink(nodes[n].path);
        if (mknod(nodes[n].path, S_IFCHR | nodes[n].mode, dev) != 0)
            fprintf(stderr, "lxcmini: mknod %s: %s\n", nodes[n].path, strerror(errno));
    }
    ensure_dir("/dev/pts");
    mnt("devpts", "/dev/pts", "devpts", MS_NOSUID | MS_NOEXEC, "newinstance,ptmxmode=0666,mode=0620");
    ensure_dir("/dev/shm");
    mnt("tmpfs", "/dev/shm", "tmpfs", MS_NOSUID | MS_NODEV, "mode=1777");
    /* /dev/fd and friends: devtmpfs does not create these; Node expects them. */
    unlink("/dev/fd"); symlink("/proc/self/fd", "/dev/fd");
    unlink("/dev/stdin"); symlink("/proc/self/fd/0", "/dev/stdin");
    unlink("/dev/stdout"); symlink("/proc/self/fd/1", "/dev/stdout");
    unlink("/dev/stderr"); symlink("/proc/self/fd/2", "/dev/stderr");
    unlink("/dev/random"); symlink("/dev/urandom", "/dev/random");
    ensure_dir("/run");
    mnt("tmpfs", "/run", "tmpfs", MS_NOSUID | MS_NODEV, "mode=755");
    ensure_dir("/tmp");
    mnt("tmpfs", "/tmp", "tmpfs", MS_NOSUID | MS_NODEV, NULL);

    for (int k = 0; k < nbinds; k++) bind_path(binds[k]);

    sethostname("dsh-go", 6);
    execvp(argv[i], &argv[i]);
    die("exec");
    return 127;
}
