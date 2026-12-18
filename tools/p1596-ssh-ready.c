/*
 * Installer-local, opt-in launcher for the stock foreground OpenSSH job.
 * /private/var/jb is published by jb_seed only after the copy. Account
 * databases are created afterwards. Do not launch an old or half-ready
 * prefix, block boot, or retry indefinitely. Auth arguments are unchanged.
 */
/* iPhoneOS 16.5 hides O_NOFOLLOW in strict POSIX mode. Use the SDK's
 * Darwin namespace on Apple; retain POSIX.1-2008 for the Linux fixture. */
#if defined(__APPLE__) && defined(__MACH__)
#define _DARWIN_C_SOURCE 1
#else
#define _POSIX_C_SOURCE 200809L
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#ifndef P1596_ROOT
#define P1596_ROOT ""
#endif
#ifndef P1596_OWNER
#define P1596_OWNER 0
#endif
#ifndef P1596_WAIT_SECONDS
#define P1596_WAIT_SECONDS 240
#endif
#ifndef P1596_POLL_SECONDS
#define P1596_POLL_SECONDS 2
#endif

#define PREFIX P1596_ROOT "/private/var/jb"
#define IMAGE_PREFIX P1596_ROOT "/jb"
#define HOST_KEY P1596_ROOT "/private/var/root/.ssh/ssh_host_ed25519_key"
#define SSHD_ARG "/var/jb/usr/sbin/sshd"

static bool
entry(const char *path, bool directory, mode_t must, mode_t forbid)
{
    struct stat st;
    return lstat(path, &st) == 0 &&
        (directory ? S_ISDIR(st.st_mode) : S_ISREG(st.st_mode)) &&
        st.st_uid == P1596_OWNER &&
        (st.st_mode & must) == must && (st.st_mode & forbid) == 0;
}

static ssize_t
stamp(const char *path, char bytes[512])
{
    const int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        return -1;
    }
    const ssize_t n = read(fd, bytes, 512);
    (void)close(fd);
    return n == 512 ? -1 : n;
}

static bool
ready(void)
{
    char expected[512], active[512];
    if (!entry(PREFIX, true, 0100, 0022) ||
        !entry(PREFIX "/usr", true, 0100, 0022) ||
        !entry(PREFIX "/usr/sbin", true, 0100, 0022) ||
        !entry(PREFIX "/etc", true, 0100, 0022) ||
        !entry(PREFIX "/.seeded", false, 0400, 0022) ||
        !entry(PREFIX "/.scion-stamp", false, 0400, 0022) ||
        !entry(PREFIX "/etc/pwd.db", false, 0400, 0022) ||
        !entry(PREFIX "/etc/spwd.db", false, 0400, 0077) ||
        !entry(PREFIX "/usr/sbin/sshd", false, 0100, 0022) ||
        !entry(HOST_KEY, false, 0400, 0077)) {
        return false;
    }
    const ssize_t n = stamp(IMAGE_PREFIX "/.scion-stamp", expected);
    return n > 0 && n == stamp(PREFIX "/.scion-stamp", active) &&
        memcmp(expected, active, (size_t)n) == 0;
}

int
main(int argc, char **argv)
{
    struct timespec start, now;
    if (argc < 3 || strcmp(argv[1], SSHD_ARG) != 0 ||
        strcmp(argv[2], "-D") != 0 || clock_gettime(CLOCK_MONOTONIC, &start) != 0) {
        fputs("p1596-ssh: invalid launcher configuration\n", stderr);
        return 1;
    }
    for (;;) {
        if (ready()) {
            fputs("p1596-ssh: matching prefix and account databases ready\n", stderr);
            execv(PREFIX "/usr/sbin/sshd", argv + 1);
            perror("p1596-ssh: exec sshd");
            return 1;
        }
        if (clock_gettime(CLOCK_MONOTONIC, &now) != 0 ||
            now.tv_sec - start.tv_sec >= P1596_WAIT_SECONDS) {
            fputs("p1596-ssh: prefix/account databases/host key not ready; SSH unavailable this boot\n", stderr);
            return 1;
        }
        struct timespec delay = { P1596_POLL_SECONDS, 0 };
        while (nanosleep(&delay, &delay) != 0 && errno == EINTR) {
        }
    }
}
