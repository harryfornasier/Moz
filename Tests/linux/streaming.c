// A program for Linux that does what a music player does: it downloads in parts
// with pauses, reads from a cache file while that is still being written, abandons
// downloads to continue elsewhere, waits in all the ways that Soloist uses, and runs
// a lot of different code in the meantime.  It has to work with the translator, too.
//
// usage: streaming [files] [network] [code]
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/select.h>
#include <sys/sendfile.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/syscall.h>
#include <sys/timerfd.h>
#include <sys/uio.h>
#include <time.h>
#include <unistd.h>

#define CHECK(x) \
    do { \
        if (!(x)) { \
            printf("FAILED line %d: %s (%s)\n", __LINE__, #x, strerror(errno)); \
            exit(1); \
        } \
    } while (0)
#define SIZE (6 << 20)

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

/// What the file has at an offset.
static uint8_t byte_at(long i) { return (i * 2654435761u) >> 13 ^ i >> 16; }

static void check_bytes(const uint8_t *p, long offset, long n) {
    for (long i = 0; i < n; i++) {
        if (p[i] != byte_at(offset + i)) {
            printf("FAILED: wrong byte at %ld\n", offset + i);
            exit(1);
        }
    }
}

// Files

static void files(void) {
    char dir[] = "/tmp/streaming.XXXXXX", path[99], other[99];
    static uint8_t data[1 << 16], back[1 << 16];
    struct stat st;
    struct statvfs vfs;
    unsigned cpu = 99999;
    CHECK(!syscall(SYS_getcpu, &cpu, 0, 0) && cpu < 4096);
    CHECK(mkdtemp(dir));
    // Players do not cache if there seems to be no space.
    CHECK(!statvfs(dir, &vfs));
    printf("%.1f GB free of %.1f GB\n", (double)vfs.f_bavail * vfs.f_frsize / 1e9, (double)vfs.f_blocks * vfs.f_frsize / 1e9);
    CHECK(vfs.f_frsize >= 512 && vfs.f_bavail <= vfs.f_blocks && (double)vfs.f_bavail * vfs.f_frsize > 1e8);
    sprintf(path, "%s/a", dir);
    sprintf(other, "%s/b", dir);
    int fd = open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    CHECK(fd >= 0);
    CHECK(open(path, O_RDWR | O_CREAT | O_EXCL, 0600) == -1 && errno == EEXIST);
    CHECK(!ftruncate(fd, SIZE) && !fstat(fd, &st) && st.st_size == SIZE);
    // Parts arrive in any order.
    for (int i = SIZE / (int)sizeof data - 1; i >= 0; i--) {
        for (unsigned j = 0; j < sizeof data; j++) data[j] = byte_at((long)i * sizeof data + j);
        struct iovec parts[2] = {{data, 1000}, {data + 1000, sizeof data - 1000}};
        if (i & 1) CHECK(pwrite(fd, data, sizeof data, (long)i * sizeof data) == sizeof data);
        else CHECK(lseek(fd, (long)i * sizeof data, SEEK_SET) >= 0 && writev(fd, parts, 2) == sizeof data);
    }
    CHECK(!fdatasync(fd) && !fsync(fd));
    int reader = open(path, O_RDONLY | O_CLOEXEC);
    CHECK(reader >= 0);
    for (long at = 77; at < SIZE - (long)sizeof back; at += 500000) {
        CHECK(pread(reader, back, sizeof back, at) == sizeof back);
        check_bytes(back, at, sizeof back);
    }
    CHECK(pread(reader, back, 100, SIZE) == 0);
    uint8_t *map = mmap(0, SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    CHECK(map != MAP_FAILED);
    check_bytes(map, 0, SIZE);
    map[5000] ^= 1;
    CHECK(!msync(map, SIZE, MS_SYNC) && pread(reader, back, 1, 5000) == 1 && back[0] == (uint8_t)(byte_at(5000) ^ 1));
    map[5000] ^= 1;
    CHECK(!munmap(map, SIZE));
    // Copies, in whatever way is there.
    int out = open(other, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    CHECK(out >= 0 && !lseek(reader, 0, SEEK_SET));
    long n = syscall(SYS_copy_file_range, reader, 0, out, 0, (size_t)SIZE, 0);
    printf("copy_file_range: %ld (%s)\n", n, n < 0 ? strerror(errno) : "ok");
    CHECK(n > 0 || errno == ENOSYS || errno == EXDEV || errno == EINVAL);
    CHECK(!ftruncate(out, 0) && !lseek(out, 0, SEEK_SET));
    off_t from = 0;
    while (from < SIZE) CHECK(sendfile(out, fd, &from, SIZE - from) > 0);
    CHECK(!fstat(out, &st) && st.st_size == SIZE && pread(out, back, sizeof back, 123456) == sizeof back);
    check_bytes(back, 123456, sizeof back);
    // Locks belong to what was opened.
    int again = open(path, O_RDWR | O_CLOEXEC);
    CHECK(again >= 0 && !flock(fd, LOCK_EX | LOCK_NB) && flock(again, LOCK_EX | LOCK_NB) == -1 && errno == EWOULDBLOCK);
    CHECK(!flock(fd, LOCK_UN) && !flock(again, LOCK_EX | LOCK_NB));
    struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET};
    CHECK(!fcntl(fd, F_SETLK, &lock));
    lock.l_type = F_UNLCK;
    CHECK(!flock(again, LOCK_UN) && !fcntl(fd, F_SETLK, &lock));
    lock.l_type = F_WRLCK;
    CHECK(!fcntl(fd, F_SETLK, &lock) && !flock(again, LOCK_EX | LOCK_NB));
    // Replacing and removing while open.
    CHECK(!rename(other, path) && !fstat(fd, &st) && st.st_size == SIZE && pread(fd, back, 100, 99) == 100);
    check_bytes(back, 99, 100);
    struct timespec times[2] = {{1000000000, 0}, {1100000000, 0}};
    CHECK(!utimensat(AT_FDCWD, path, times, 0) && !stat(path, &st) && st.st_mtim.tv_sec == 1100000000);
    int found = 0;
    DIR *d = opendir(dir);
    for (struct dirent *e; (e = readdir(d));) found += !strcmp(e->d_name, "a") && e->d_type == DT_REG;
    CHECK(found == 1 && !closedir(d));
    CHECK(!unlink(path) && pread(out, back, 100, 99) == 100 && access(path, F_OK) == -1 && errno == ENOENT);
    check_bytes(back, 99, 100);
    CHECK(!rmdir(dir));
}

// Network

static int port;

static void send_all(int fd, const void *p, long n) {
    for (long k; n > 0; n -= k, p = (char *)p + k) {
        if ((k = send(fd, p, n, MSG_NOSIGNAL)) <= 0) return;
    }
}

/// Answers requests of 16 bytes, offset and size, until the other side goes away.
static void *serve(void *arg) {
    int fd = (long)arg;
    long request[2];
    uint8_t *data = malloc(1 << 16);
    while (recv(fd, request, 16, MSG_WAITALL) == 16) {
        for (long at = request[0], n; at < request[0] + request[1]; at += n) {
            n = request[0] + request[1] - at;
            if (n > 1 << 16) n = 1 << 16;
            for (long i = 0; i < n; i++) data[i] = byte_at(at + i);
            send_all(fd, data, n);
        }
    }
    free(data);
    close(fd);
    return 0;
}

static void *accept_all(void *arg) {
    int fd;
    pthread_t thread;
    while ((fd = accept((long)arg, 0, 0)) >= 0) {
        CHECK(!pthread_create(&thread, 0, serve, (void *)(long)fd));
        pthread_detach(thread);
    }
    return 0;
}

static int start_connecting(void) {
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    int one = 1, fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    CHECK(fd >= 0 && !setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one));
    CHECK(!connect(fd, (void *)&a, sizeof a) || errno == EINPROGRESS);
    return fd;
}

static void check_connected(int fd) {
    int error = -1;
    socklen_t n = sizeof error;
    CHECK(!getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &n) && !error);
}

static void request(int fd, long offset, long size) {
    long r[2] = {offset, size};
    CHECK(send(fd, r, 16, MSG_NOSIGNAL) == 16);
}

enum { kPoll, kSelect };

static void wait_for(int kind, int fd, int events) {
    if (kind == kPoll) {
        struct pollfd p[2] = {{fd, events, 0}, {-1, POLLIN, 0}};
        CHECK(poll(p, 2, 5000) == 1 && (p[0].revents & events));
    } else {
        fd_set set;
        struct timeval t = {5, 0};
        FD_ZERO(&set);
        FD_SET(fd, &set);
        CHECK(select(fd + 1, events & POLLIN ? &set : 0, events & POLLOUT ? &set : 0, 0, &t) == 1);
    }
}

/// Takes `size` bytes, and pauses for a while in between, like when enough is buffered.
static void receive(int kind, int fd, long offset, long size, int pauses) {
    static __thread uint8_t data[16384];
    long next = size / (pauses + 1);
    for (long got = 0, n; got < size; got += n) {
        if (pauses && got >= next) {
            usleep(300000);
            next += size / (pauses + 1);
        }
        while ((n = recv(fd, data, size - got < (long)sizeof data ? size - got : (long)sizeof data, 0)) == -1) {
            CHECK(errno == EAGAIN);
            wait_for(kind, fd, POLLIN);
        }
        CHECK(n > 0);
        check_bytes(data, offset + got, n);
    }
}

static void blocking(int kind) {
    double start = now();
    int fd = start_connecting();
    wait_for(kind, fd, POLLOUT);
    check_connected(fd);
    request(fd, 0, 131072);
    receive(kind, fd, 0, 131072, 0);
    // The rest comes over the same connection, some time later.
    usleep(500000);
    request(fd, 131072, 4 << 20);
    receive(kind, fd, 131072, 4 << 20, 3);
    // Seeking leaves a download behind.
    for (int i = 1; i < 20; i++) {
        request(fd, i * 100003, 3 << 20);
        receive(kind, fd, i * 100003, 70000, 0);
        close(fd);
        fd = start_connecting();
        wait_for(kind, fd, POLLOUT);
        check_connected(fd);
    }
    // Many small ones show how long waiting takes.
    double small = now();
    for (int i = 0; i < 50; i++) {
        request(fd, i, 1000);
        receive(kind, fd, i, 1000, 0);
    }
    printf("%s: %.2f s, 50 small requests %.0f ms\n", kind == kPoll ? "poll" : "select", now() - start, (now() - small) * 1000);
    close(fd);
}

static int post;

static void *poster(void *arg) {
    uint64_t one = 1;
    for (int i = 0; i < 100; i++) {
        usleep(3000);
        CHECK(write(post, &one, 8) == 8);
    }
    return 0;
}

enum { EACH = 2 << 20 };

struct Download {
    int fd, connected, chunk;
    long got;
    double resume;
};

/// Reads until there is nothing, or it is time for a pause.  Returns whether it is done.
static int download(struct Download *c, int number) {
    static uint8_t data[16384];
    while (c->got < EACH && !c->resume) {
        long n = recv(c->fd, data, sizeof data, 0);
        if (n == -1) {
            CHECK(errno == EAGAIN);
            return 0;
        }
        CHECK(n > 0);
        check_bytes(data, number * 1000 + c->got, n);
        c->got += n;
        if (c->got > (c->chunk + 1) * (EACH / 4) && c->got < EACH) {
            c->chunk++;
            c->resume = now() + .1 * (number + 1);
        }
    }
    return c->got == EACH;
}

/// How late things are that should take 20 ms, in ms.
static void timers(void) {
    int ep = epoll_create1(0), timer = timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK);
    struct epoll_event ev = {EPOLLIN, {0}};
    struct itimerspec soon = {{0, 0}, {0, 20000000}};
    pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
    pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
    double late[5] = {0}, start;
    uint64_t value;
    CHECK(!epoll_ctl(ep, EPOLL_CTL_ADD, timer, &ev));
    for (int i = 0; i < 30; i++) {
        start = now();
        usleep(20000);
        late[0] += now() - start;
        start = now();
        CHECK(!poll(0, 0, 20));
        late[1] += now() - start;
        start = now();
        CHECK(!epoll_wait(ep, &ev, 1, 20));
        late[2] += now() - start;
        start = now();
        CHECK(!timerfd_settime(timer, 0, &soon, 0) && epoll_wait(ep, &ev, 1, 5000) == 1 && read(timer, &value, 8) == 8);
        late[3] += now() - start;
        start = now();
        struct timespec t;
        clock_gettime(CLOCK_REALTIME, &t);
        t.tv_nsec += 20000000;
        if (t.tv_nsec >= 1000000000) t.tv_sec++, t.tv_nsec -= 1000000000;
        pthread_mutex_lock(&mutex);
        CHECK(pthread_cond_timedwait(&condition, &mutex, &t) == ETIMEDOUT);
        pthread_mutex_unlock(&mutex);
        late[4] += now() - start;
    }
    for (int i = 0; i < 5; i++) late[i] = late[i] / 30 * 1000 - 20;
    printf("late: usleep %.1f, poll %.1f, epoll %.1f, timerfd %.1f, condition %.1f ms\n", late[0], late[1], late[2], late[3], late[4]);
    close(ep), close(timer);
}

/// Edge-triggered, with a timer and an eventfd, like Boost.Asio does it.
static void edges(void) {
    enum { N = 6 };
    struct epoll_event ev, evs[16];
    struct Download c[N] = {0};
    int ep = epoll_create1(EPOLL_CLOEXEC), timer = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC | TFD_NONBLOCK), left = N;
    uint64_t posted = 0, value;
    int ticks = 0;
    pthread_t thread;
    post = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
    CHECK(ep >= 0 && timer >= 0 && post >= 0);
    ev = (struct epoll_event){EPOLLIN | EPOLLERR | EPOLLET, {.u32 = 100}};
    CHECK(!epoll_ctl(ep, EPOLL_CTL_ADD, post, &ev));
    ev = (struct epoll_event){EPOLLIN | EPOLLERR, {.u32 = 101}};
    CHECK(!epoll_ctl(ep, EPOLL_CTL_ADD, timer, &ev));
    for (int i = 0; i < N; i++) {
        c[i].fd = start_connecting();
        ev = (struct epoll_event){EPOLLIN | EPOLLOUT | EPOLLPRI | EPOLLERR | EPOLLHUP | EPOLLET, {.u32 = i}};
        CHECK(!epoll_ctl(ep, EPOLL_CTL_ADD, c[i].fd, &ev));
    }
    struct itimerspec soon = {{0, 0}, {0, 20000000}};
    CHECK(!timerfd_settime(timer, 0, &soon, 0) && !pthread_create(&thread, 0, poster, 0));
    double start = now();
    while (left || posted < 100) {
        CHECK(now() - start < 40);
        int n = epoll_wait(ep, evs, 16, 5000);
        CHECK(n > 0);
        for (int k = 0; k < n; k++) {
            unsigned i = evs[k].data.u32;
            if (i == 100) {
                while (read(post, &value, 8) == 8) posted += value;
                CHECK(errno == EAGAIN);
            } else if (i == 101) {
                CHECK(read(timer, &value, 8) == 8);
                ticks++;
                CHECK(!timerfd_settime(timer, 0, &soon, 0));
                // Those that were paused go on, without any new event.
                for (int j = 0; j < N; j++) {
                    if (c[j].resume && now() >= c[j].resume) {
                        c[j].resume = 0;
                        left -= download(&c[j], j);
                    }
                }
            } else {
                if (!c[i].connected && (evs[k].events & EPOLLOUT)) {
                    check_connected(c[i].fd);
                    c[i].connected = 1;
                    request(c[i].fd, i * 1000, EACH);
                }
                if ((evs[k].events & EPOLLIN) && !c[i].resume && c[i].got < EACH) left -= download(&c[i], i);
            }
        }
    }
    pthread_join(thread, 0);
    printf("epoll: %.2f s, %d ticks\n", now() - start, ticks);
    for (int i = 0; i < N; i++) close(c[i].fd);
    close(ep), close(timer), close(post);
}

static void network(void) {
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t n = sizeof a;
    pthread_t thread;
    int fd = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0);
    CHECK(fd >= 0 && !bind(fd, (void *)&a, n) && !listen(fd, 50) && !getsockname(fd, (void *)&a, &n));
    port = ntohs(a.sin_port);
    CHECK(!pthread_create(&thread, 0, accept_all, (void *)(long)fd));
    timers();
    blocking(kPoll);
    blocking(kSelect);
    edges();
}

// Code

#define F1(n) \
    __attribute__((noinline, aligned(64))) static uint32_t f##n(uint32_t x) { \
        x = x * (2u * n + 1) + n; \
        for (int i = 0; i < 3; i++) { \
            if (x & (1u << (n % 31))) x ^= x >> 3; \
            else x += 0x9e3779b9u ^ n; \
        } \
        return x; \
    }
#define F10(n) F1(n##0) F1(n##1) F1(n##2) F1(n##3) F1(n##4) F1(n##5) F1(n##6) F1(n##7) F1(n##8) F1(n##9)
#define F100(n) F10(n##0) F10(n##1) F10(n##2) F10(n##3) F10(n##4) F10(n##5) F10(n##6) F10(n##7) F10(n##8) F10(n##9)
#define F1000(n) F100(n##0) F100(n##1) F100(n##2) F100(n##3) F100(n##4) F100(n##5) F100(n##6) F100(n##7) F100(n##8) F100(n##9)
#define P1(n) f##n,
#define P10(n) P1(n##0) P1(n##1) P1(n##2) P1(n##3) P1(n##4) P1(n##5) P1(n##6) P1(n##7) P1(n##8) P1(n##9)
#define P100(n) P10(n##0) P10(n##1) P10(n##2) P10(n##3) P10(n##4) P10(n##5) P10(n##6) P10(n##7) P10(n##8) P10(n##9)
#define P1000(n) P100(n##0) P100(n##1) P100(n##2) P100(n##3) P100(n##4) P100(n##5) P100(n##6) P100(n##7) P100(n##8) P100(n##9)
F1000(1) F1000(2) F1000(3) F1000(4)
static uint32_t (*const functions[])(uint32_t) = {P1000(1) P1000(2) P1000(3) P1000(4)};
enum { COUNT = sizeof functions / sizeof *functions };

static atomic_int is_done;
static uint8_t *copies;

static uint64_t work(void) {
    static __thread float samples[4096];
    uint64_t hash = 14695981039346656037u;
    double phase = 0;
    for (int round = 0; round < 40; round++) {
        for (int i = 0; i < 4096; i++) samples[i] = (float)((i * 7919 + round) % 2000) / 1000 - 1;
        for (int i = 1; i < 4096; i++) samples[i] = samples[i] * .7f + samples[i - 1] * .3f;
        for (int i = 0; i < 4096; i++) phase += samples[i], hash = (hash ^ (uint32_t)(int32_t)(samples[i] * 32767)) * 1099511628211u;
    }
    return hash ^ (uint64_t)(int64_t)(phase * 1000);
}

static void *worker(void *arg) {
    uint64_t expected = *(uint64_t *)arg;
    long n = 0;
    while (!is_done) {
        CHECK(work() == expected);
        n++;
    }
    return (void *)n;
}

/// Decoding must go on correctly while the translator has more code than it can keep.
static void code(void) {
    // Copies count as different code.  They only refer to themselves.
    uintptr_t low = -1, high = 0;
    for (int i = 0; i < COUNT; i++) {
        uintptr_t p = (uintptr_t)functions[i];
        if (p < low) low = p;
        if (p > high) high = p;
    }
    long size = ((high - low + 4096 + 65535) & -65536);
    enum { COPIES = 40 };
    copies = mmap(0, size * COPIES, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    CHECK(copies != MAP_FAILED);
    for (int i = 0; i < COPIES; i++) memcpy(copies + i * size, (void *)low, high - low + 256);
    CHECK(!mprotect(copies, size * COPIES, PROT_READ | PROT_EXEC));
    uint32_t expected = 1;
    for (int i = 0; i < COUNT; i++) expected = functions[i](expected);
    uint64_t result = work();
    pthread_t threads[3];
    for (int i = 0; i < 3; i++) CHECK(!pthread_create(&threads[i], 0, worker, &result));
    double start = now();
    int rounds = 0;
    while (now() - start < 20 && rounds < 12 * COPIES) {
        uint8_t *copy = copies + (long)(rounds++ % COPIES) * size;
        uint32_t x = 1;
        for (int i = 0; i < COUNT; i++) x = ((uint32_t(*)(uint32_t))(copy + ((uintptr_t)functions[i] - low)))(x);
        CHECK(x == expected);
    }
    is_done = 1;
    long total = 0;
    for (int i = 0; i < 3; i++) {
        void *n;
        pthread_join(threads[i], &n);
        CHECK(n);
        total += (long)n;
    }
    printf("code: %d rounds of %d functions, %ld results in %.1f s\n", rounds, COUNT, total, now() - start);
}

static int is_clear(const uint8_t *bytes, long size) {
    for (long i = 0; i < size; i++) if (bytes[i]) return 0;
    return 1;
}

/// Memory that was given back is empty when it is used again.
static void memory(void) {
    enum { PAGE = 4096 };
    uint8_t *some = mmap(0, 64 * PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    CHECK(some != MAP_FAILED);
    memset(some, 5, 64 * PAGE);
    CHECK(!mprotect(some + 5 * PAGE, PAGE, PROT_READ));
    CHECK(!mprotect(some + 7 * PAGE, PAGE, PROT_NONE));
    CHECK(!madvise(some + 2 * PAGE, 40 * PAGE, MADV_DONTNEED));
    CHECK(!mprotect(some + 7 * PAGE, PAGE, PROT_READ | PROT_WRITE));
    CHECK(is_clear(some + 2 * PAGE, 40 * PAGE));
    CHECK(some[2 * PAGE - 1] == 5 && some[42 * PAGE] == 5);
    some[3 * PAGE] = 1;
    CHECK(some[3 * PAGE] == 1);
    // Others may still see this one.
    uint8_t *shared = mmap(0, PAGE, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    CHECK(shared != MAP_FAILED);
    shared[9] = 6;
    CHECK(!madvise(shared, PAGE, MADV_DONTNEED) && shared[9] == 6);
    puts("memory: OK");
}

int main(int count, char **arguments) {
    setvbuf(stdout, 0, _IOLBF, 0);
    for (int i = 1; i < count; i++) {
        if (!strcmp(arguments[i], "files")) files();
        if (!strcmp(arguments[i], "memory")) memory();
        if (!strcmp(arguments[i], "network")) network();
        if (!strcmp(arguments[i], "code")) code();
    }
    puts("ALL OK");
}
