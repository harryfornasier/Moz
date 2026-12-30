// A stand-in for libpulse.so.0 that plays through the audio system call of our
// translator.  It has what Soloist looks up, and behaves like PulseAudio with a
// single sink.  It gets built without Linux headers, hence the declarations.

typedef unsigned char u8;
typedef unsigned int u32;
typedef long i64;
typedef unsigned long u64;
typedef struct { i64 sec, usec; } timeval;
typedef struct { i64 sec, nsec; } timespec;
typedef struct { _Alignas(8) char opaque[64]; } sync_t;  // more than glibc needs

extern void *calloc(u64, u64);
extern void free(void *);
extern void *memcpy(void *, const void *, u64);
extern long syscall(long, ...);
extern int gettimeofday(timeval *, void *);
extern int pthread_create(u64 *, const void *, void *(*)(void *), void *);
extern int pthread_join(u64, void **);
extern u64 pthread_self(void);
extern int pthread_mutexattr_init(sync_t *);
extern int pthread_mutexattr_settype(sync_t *, int);
extern int pthread_mutex_init(sync_t *, const sync_t *);
extern int pthread_mutex_destroy(sync_t *);
extern int pthread_mutex_lock(sync_t *);
extern int pthread_mutex_unlock(sync_t *);
extern int pthread_cond_init(sync_t *, const void *);
extern int pthread_cond_destroy(sync_t *);
extern int pthread_cond_wait(sync_t *, sync_t *);
extern int pthread_cond_timedwait(sync_t *, sync_t *, const timespec *);
extern int pthread_cond_signal(sync_t *);
extern int pthread_cond_broadcast(sync_t *);

#define API __attribute__((visibility("default")))
#define SYS_AUDIO 0xB1A
#define NORM 0x10000u
#define DEFAULT_ATTR 0xffffffffu
#define MAX_QUEUE (4u << 20)
#define TICK_NS 10000000

enum { OPEN, CLOSE, WRITE, QUEUED, LATENCY, PAUSE, FLUSH, VOLUME };
enum { S16LE = 3, FLOAT32LE = 5 };
enum { CONTEXT_CONNECTING = 1, CONTEXT_READY = 4, CONTEXT_TERMINATED = 6 };
enum { STREAM_CREATING = 1, STREAM_READY, STREAM_FAILED, STREAM_TERMINATED };
enum { ERR_BADSTATE = 15, ERR_INVALID = 3 };

typedef struct { int format; u32 rate; u8 channels; } sample_spec;
typedef struct { u8 channels; int map[32]; } channel_map;
typedef struct { u8 channels; u32 values[32]; } cvolume;
typedef struct { u32 maxlength, tlength, prebuf, minreq, fragsize; } buffer_attr;

typedef struct {
  timeval timestamp;
  int synchronized_clocks;
  u64 sink_usec, source_usec, transport_usec;
  int playing;
  int write_index_corrupt;
  i64 write_index;
  int read_index_corrupt;
  i64 read_index;
  u64 configured_sink_usec, configured_source_usec;
  i64 since_underrun;
} timing_info;

typedef struct {
  u32 index;
  const char *name;
  u32 owner_module, client, sink;
  sample_spec spec;
  channel_map map;
  cvolume volume;
  u64 buffer_usec, sink_usec;
  const char *resample_method, *driver;
  int mute;
  void *proplist;
  int corked, has_volume, volume_writable;
  void *format;
} sink_input_info;

typedef struct mainloop mainloop;
typedef struct context context;
typedef struct stream stream;
typedef struct operation operation;
typedef void context_cb(context *, void *);
typedef void context_success_cb(context *, int, void *);
typedef void subscribe_cb(context *, int, u32, void *);
typedef void info_cb(context *, const sink_input_info *, int, void *);
typedef void stream_cb(stream *, void *);
typedef void stream_success_cb(stream *, int, void *);

struct operation { int refs, state; };

struct event {
  struct event *next;
  void (*run)(struct event *);
  operation *op;
  context *c;
  stream *s;
  void *cb, *arg;
  int state;
  u32 index;
  int ok;
};

struct mainloop {
  sync_t lock, work, signal;
  u64 thread;
  int running;
  struct event *first, **last;
  stream *streams;
};

struct context {
  int refs, state, error;
  mainloop *m;
  context_cb *state_cb;
  void *state_arg;
  subscribe_cb *event_cb;
  void *event_arg;
  int subscribed;
};

struct stream {
  int refs, state;
  stream *next;
  context *c;
  sample_spec spec;
  buffer_attr attr;
  u32 index;
  int handle;
  int corked, playing;
  i64 written, underrun_at;
  cvolume volume;
  timing_info timing;
  int timed;
  stream_cb *state_cb, *started_cb, *underflow_cb;
  void *state_arg, *started_arg, *underflow_arg;
};

static u32 g_index;

static u32 frame_size(const sample_spec *spec) {
  return (spec->format == S16LE ? 2 : 4) * spec->channels;
}

////////////////////////////////////////////////////////////////////////////////
// main loop

static void context_unref(context *c) {
  if (c && !--c->refs) free(c);
}

static void stream_unref(stream *s) {
  if (!s || --s->refs) return;
  if (s->handle >= 0) syscall(SYS_AUDIO, CLOSE, s->handle, 0, 0);
  context_unref(s->c);
  free(s);
}

static void op_unref(operation *op) {
  if (op && !--op->refs) free(op);
}

static struct event *post(void (*run)(struct event *), context *c, stream *s) {
  struct event *e = calloc(1, sizeof(*e));
  mainloop *m = c->m;
  e->run = run;
  e->c = c, ++c->refs;
  if ((e->s = s)) ++s->refs;
  *m->last = e;
  m->last = &e->next;
  pthread_cond_signal(&m->work);
  return e;
}

static operation *post_op(void (*run)(struct event *), context *c, stream *s,
                          void *cb, void *arg) {
  struct event *e = post(run, c, s);
  e->op = calloc(1, sizeof(*e->op));
  e->op->refs = 2;
  e->cb = cb, e->arg = arg, e->ok = 1;
  return e->op;
}

static void dispose(struct event *e) {
  op_unref(e->op);
  stream_unref(e->s);
  context_unref(e->c);
  free(e);
}

static i64 queued(stream *s) {
  i64 bytes = syscall(SYS_AUDIO, QUEUED, s->handle, 0, 0);
  if (bytes < 0) bytes = 0;
  return s->spec.format == S16LE ? bytes / 2 : bytes;
}

static int start(stream *s) {
  if (s->corked || s->playing || queued(s) < (i64)s->attr.prebuf) return 0;
  s->playing = syscall(SYS_AUDIO, PAUSE, s->handle, 0, 0) == 0;
  return s->playing;
}

static void on_started(struct event *e) {
  if (e->s->started_cb) e->s->started_cb(e->s, e->s->started_arg);
}

static void tick(stream *s) {
  if (s->state != STREAM_READY || s->corked) return;
  if (!s->playing) {
    if (start(s)) post(on_started, s->c, s);
  } else if (!queued(s) && s->written != s->underrun_at) {
    s->underrun_at = s->written;
    if (s->attr.prebuf) {
      s->playing = 0;
      syscall(SYS_AUDIO, PAUSE, s->handle, 1, 0);
    }
    if (s->underflow_cb) s->underflow_cb(s, s->underflow_arg);
  }
}

static void *mainloop_thread(void *arg) {
  mainloop *m = arg;
  pthread_mutex_lock(&m->lock);
  while (m->running) {
    struct event *e = m->first;
    int active = 0;
    if (e) {
      if (!(m->first = e->next)) m->last = &m->first;
      e->run(e);
      if (e->op) e->op->state = 1;
      dispose(e);
      continue;
    }
    for (stream *s = m->streams, *next; s; s = next) {
      ++s->refs;
      tick(s);
      next = s->next;
      active |= s->state == STREAM_READY && !s->corked;
      stream_unref(s);
    }
    if (m->first) continue;
    if (active) {
      timeval now;
      timespec until;
      gettimeofday(&now, 0);
      until.sec = now.sec;
      until.nsec = now.usec * 1000 + TICK_NS;
      if (until.nsec >= 1000000000) until.nsec -= 1000000000, ++until.sec;
      pthread_cond_timedwait(&m->work, &m->lock, &until);
    } else {
      pthread_cond_wait(&m->work, &m->lock);
    }
  }
  pthread_mutex_unlock(&m->lock);
  return 0;
}

API mainloop *pa_threaded_mainloop_new(void) {
  sync_t attr;
  mainloop *m = calloc(1, sizeof(*m));
  if (!m) return 0;
  pthread_mutexattr_init(&attr);
  pthread_mutexattr_settype(&attr, 1);  // recursive
  pthread_mutex_init(&m->lock, &attr);
  pthread_cond_init(&m->work, 0);
  pthread_cond_init(&m->signal, 0);
  m->last = &m->first;
  return m;
}

API int pa_threaded_mainloop_start(mainloop *m) {
  if (m->running) return -1;
  m->running = 1;
  if (!pthread_create(&m->thread, 0, mainloop_thread, m)) return 0;
  m->running = 0;
  return -1;
}

API void pa_threaded_mainloop_stop(mainloop *m) {
  pthread_mutex_lock(&m->lock);
  int running = m->running;
  m->running = 0;
  pthread_cond_signal(&m->work);
  pthread_mutex_unlock(&m->lock);
  if (running) pthread_join(m->thread, 0);
}

API void pa_threaded_mainloop_free(mainloop *m) {
  struct event *e;
  pa_threaded_mainloop_stop(m);
  while ((e = m->first)) {
    m->first = e->next;
    dispose(e);
  }
  pthread_cond_destroy(&m->signal);
  pthread_cond_destroy(&m->work);
  pthread_mutex_destroy(&m->lock);
  free(m);
}

API void pa_threaded_mainloop_lock(mainloop *m) {
  if (!m->running || m->thread != pthread_self()) pthread_mutex_lock(&m->lock);
}

API void pa_threaded_mainloop_unlock(mainloop *m) {
  if (!m->running || m->thread != pthread_self())
    pthread_mutex_unlock(&m->lock);
}

API void pa_threaded_mainloop_wait(mainloop *m) {
  pthread_cond_wait(&m->signal, &m->lock);
}

API void pa_threaded_mainloop_signal(mainloop *m, int wait_for_accept) {
  pthread_cond_broadcast(&m->signal);
}

// Only ever handed back to pa_context_new().
API void *pa_threaded_mainloop_get_api(mainloop *m) { return m; }

////////////////////////////////////////////////////////////////////////////////
// odds and ends

API int pa_operation_get_state(const operation *op) { return op->state; }
API void pa_operation_unref(operation *op) { op_unref(op); }
API void *pa_proplist_new(void) { return calloc(1, 1); }
API void pa_proplist_free(void *p) { free(p); }
API int pa_proplist_sets(void *p, const char *k, const char *v) { return 0; }

API timeval *pa_gettimeofday(timeval *tv) {
  gettimeofday(tv, 0);
  return tv;
}

API u64 pa_timeval_diff(const timeval *a, const timeval *b) {
  i64 d = (a->sec - b->sec) * 1000000 + a->usec - b->usec;
  return d < 0 ? -d : d;
}

API u64 pa_usec_to_bytes(u64 usec, const sample_spec *spec) {
  return usec * spec->rate / 1000000 * frame_size(spec);
}

API u32 pa_cvolume_avg(const cvolume *v) {
  u64 sum = 0;
  for (int i = 0; i < v->channels; ++i) sum += v->values[i];
  return v->channels ? sum / v->channels : 0;
}

API cvolume *pa_cvolume_set(cvolume *v, unsigned channels, u32 volume) {
  v->channels = channels > 32 ? 32 : channels;
  for (int i = 0; i < v->channels; ++i) v->values[i] = volume;
  return v;
}

API const char *pa_strerror(int error) {
  switch (error) {
    case 0: return "OK";
    case ERR_INVALID: return "Invalid argument";
    case ERR_BADSTATE: return "Bad state";
    default: return "Audio error";
  }
}

////////////////////////////////////////////////////////////////////////////////
// context

static void on_context_state(struct event *e) {
  if (e->c->state == CONTEXT_TERMINATED) return;
  e->c->state = e->state;
  if (e->c->state_cb) e->c->state_cb(e->c, e->c->state_arg);
}

API context *pa_context_new(void *api, const char *name) {
  context *c = calloc(1, sizeof(*c));
  c->refs = 1;
  c->m = api;
  return c;
}

API void pa_context_unref(context *c) { context_unref(c); }
API int pa_context_errno(const context *c) { return c->error; }
API int pa_context_get_state(const context *c) { return c->state; }

API void pa_context_set_state_callback(context *c, context_cb *cb, void *arg) {
  c->state_cb = cb, c->state_arg = arg;
}

API int pa_context_connect(context *c, const char *server, int flags,
                           const void *spawn) {
  if (c->state) {
    c->error = ERR_BADSTATE;
    return -ERR_BADSTATE;
  }
  c->state = CONTEXT_CONNECTING;
  post(on_context_state, c, 0)->state = CONTEXT_READY;
  return 0;
}

API void pa_context_disconnect(context *c) {
  if (c->state == CONTEXT_TERMINATED) return;
  c->state = CONTEXT_TERMINATED;
  if (c->state_cb) c->state_cb(c, c->state_arg);
}

static void on_context_success(struct event *e) {
  if (e->cb) ((context_success_cb *)e->cb)(e->c, e->ok, e->arg);
}

API void pa_context_set_subscribe_callback(context *c, subscribe_cb *cb,
                                           void *arg) {
  c->event_cb = cb, c->event_arg = arg;
}

API operation *pa_context_subscribe(context *c, int mask,
                                    context_success_cb *cb, void *arg) {
  c->subscribed = mask & 4;  // sink inputs
  return post_op(on_context_success, c, 0, cb, arg);
}

static stream *find(context *c, u32 index) {
  stream *s;
  for (s = c->m->streams; s && (s->c != c || s->index != index);) s = s->next;
  return s;
}

static void on_info(struct event *e) {
  info_cb *cb = (info_cb *)e->cb;
  stream *s = find(e->c, e->index);
  if (!cb) return;
  if (!s) {
    cb(e->c, 0, -1, e->arg);
    return;
  }
  sink_input_info info = {0};
  info.index = s->index;
  info.name = "Playback";
  info.owner_module = DEFAULT_ATTR;
  info.spec = s->spec;
  info.map.channels = s->spec.channels;
  if (s->spec.channels == 2) info.map.map[0] = 1, info.map.map[1] = 2;
  info.volume = s->volume;
  info.driver = "blink";
  info.corked = s->corked;
  info.has_volume = info.volume_writable = 1;
  cb(e->c, &info, 0, e->arg);
  cb(e->c, 0, 1, e->arg);
}

API operation *pa_context_get_sink_input_info(context *c, u32 index,
                                              info_cb *cb, void *arg) {
  operation *op = post_op(on_info, c, 0, cb, arg);
  ((struct event *)((char *)c->m->last - __builtin_offsetof(struct event, next)))
      ->index = index;
  return op;
}

static void on_volume(struct event *e) {
  on_context_success(e);
  if (e->ok && e->c->subscribed && e->c->event_cb)
    e->c->event_cb(e->c, 0x12, e->index, e->c->event_arg);  // sink input changed
}

static void apply_volume(stream *s) {
  double v = (double)pa_cvolume_avg(&s->volume) / NORM;
  syscall(SYS_AUDIO, VOLUME, s->handle, (long)(v * v * v * 1e6), 0);
}

API operation *pa_context_set_sink_input_volume(context *c, u32 index,
                                                const cvolume *volume,
                                                context_success_cb *cb,
                                                void *arg) {
  stream *s = find(c, index);
  if (s && s->handle >= 0) {
    s->volume = *volume;
    apply_volume(s);
  }
  operation *op = post_op(on_volume, c, 0, cb, arg);
  struct event *e =
      (struct event *)((char *)c->m->last - __builtin_offsetof(struct event, next));
  e->index = index;
  e->ok = !!s;
  return op;
}

////////////////////////////////////////////////////////////////////////////////
// stream

API stream *pa_stream_new_with_proplist(context *c, const char *name,
                                        const sample_spec *spec,
                                        const channel_map *map, void *p) {
  if ((spec->format != S16LE && spec->format != FLOAT32LE) || !spec->channels ||
      spec->channels > 32) {
    c->error = ERR_INVALID;
    return 0;
  }
  stream *s = calloc(1, sizeof(*s));
  s->refs = 1;
  s->c = c, ++c->refs;
  s->spec = *spec;
  s->handle = -1;
  s->index = DEFAULT_ATTR;
  s->underrun_at = 0;
  pa_cvolume_set(&s->volume, spec->channels, NORM);
  return s;
}

API stream *pa_stream_new(context *c, const char *name, const sample_spec *spec,
                          const channel_map *map) {
  return pa_stream_new_with_proplist(c, name, spec, map, 0);
}

API void pa_stream_unref(stream *s) { stream_unref(s); }
API int pa_stream_get_state(const stream *s) { return s->state; }
API u32 pa_stream_get_index(const stream *s) { return s->index; }
API int pa_stream_is_corked(const stream *s) { return s->corked; }

API void pa_stream_set_state_callback(stream *s, stream_cb *cb, void *arg) {
  s->state_cb = cb, s->state_arg = arg;
}

API void pa_stream_set_started_callback(stream *s, stream_cb *cb, void *arg) {
  s->started_cb = cb, s->started_arg = arg;
}

API void pa_stream_set_underflow_callback(stream *s, stream_cb *cb, void *arg) {
  s->underflow_cb = cb, s->underflow_arg = arg;
}

static void on_stream_state(struct event *e) {
  if (e->s->state == STREAM_TERMINATED && e->state != STREAM_TERMINATED) return;
  e->s->state = e->state;
  if (e->s->state_cb) e->s->state_cb(e->s, e->s->state_arg);
}

API int pa_stream_connect_playback(stream *s, const char *device,
                                   const buffer_attr *attr, int flags,
                                   const cvolume *volume, stream *sync) {
  context *c = s->c;
  u32 frame = frame_size(&s->spec);
  if (s->state || c->state != CONTEXT_READY) {
    c->error = ERR_BADSTATE;
    return -ERR_BADSTATE;
  }
  u32 max = MAX_QUEUE / (s->spec.format == S16LE ? 2 : 1);
  s->attr = attr ? *attr
                 : (buffer_attr){DEFAULT_ATTR, DEFAULT_ATTR, DEFAULT_ATTR,
                                 DEFAULT_ATTR, DEFAULT_ATTR};
  if (s->attr.tlength == DEFAULT_ATTR) s->attr.tlength = 2 * s->spec.rate * frame;
  if (s->attr.tlength > max) s->attr.tlength = max;
  if (s->attr.tlength < frame) s->attr.tlength = frame;
  s->attr.tlength -= s->attr.tlength % frame;
  if (s->attr.prebuf > s->attr.tlength) s->attr.prebuf = s->attr.tlength;
  s->corked = flags & 1;
  if (volume) s->volume = *volume;
  s->index = ++g_index;
  s->state = STREAM_CREATING;
  s->handle = syscall(SYS_AUDIO, OPEN, s->spec.rate, s->spec.channels, 0);
  if (s->handle >= 0) apply_volume(s);
  s->next = c->m->streams;
  c->m->streams = s, ++s->refs;
  post(on_stream_state, c, s)->state =
      s->handle >= 0 ? STREAM_READY : STREAM_FAILED;
  return 0;
}

API int pa_stream_disconnect(stream *s) {
  stream **p;
  if (!s->state || s->state == STREAM_TERMINATED) return -ERR_BADSTATE;
  if (s->handle >= 0) syscall(SYS_AUDIO, CLOSE, s->handle, 0, 0);
  s->handle = -1;
  s->state = STREAM_TERMINATED;
  post(on_stream_state, s->c, s)->state = STREAM_TERMINATED;
  for (p = &s->c->m->streams; *p; p = &(*p)->next) {
    if (*p == s) {
      *p = s->next;
      stream_unref(s);
      break;
    }
  }
  return 0;
}

API u64 pa_stream_writable_size(const stream *s) {
  if (s->state != STREAM_READY) return (u64)-1;
  i64 room = s->attr.tlength - queued((stream *)s);
  return room > 0 ? room - room % frame_size(&s->spec) : 0;
}

API int pa_stream_write(stream *s, const void *data, u64 size,
                        void (*free_cb)(void *), i64 offset, int seek) {
  const u8 *p = data;
  u64 left = size;
  if (s->state != STREAM_READY || size % frame_size(&s->spec)) {
    s->c->error = s->state != STREAM_READY ? ERR_BADSTATE : ERR_INVALID;
    return -s->c->error;
  }
  if (s->spec.format == FLOAT32LE) {
    i64 n = syscall(SYS_AUDIO, WRITE, s->handle, p, size);
    if (n > 0) left -= n;
  } else {
    float buffer[1024];
    while (left) {
      u64 n = left / 2 / s->spec.channels * s->spec.channels;
      if (n > 1024) n = 1024 - 1024 % s->spec.channels;
      for (u64 i = 0; i < n; ++i) buffer[i] = ((const short *)p)[i] / 32768.f;
      i64 done = syscall(SYS_AUDIO, WRITE, s->handle, buffer, n * 4);
      if (done <= 0) break;
      p += done / 2, left -= done / 2;
    }
  }
  s->written += size - left;
  if (free_cb) free_cb((void *)data);
  pthread_cond_signal(&s->c->m->work);
  return 0;
}

static void on_stream_success(struct event *e) {
  if (e->cb) ((stream_success_cb *)e->cb)(e->s, e->ok, e->arg);
}

API operation *pa_stream_cork(stream *s, int cork, stream_success_cb *cb,
                              void *arg) {
  if (s->state != STREAM_READY) return 0;
  s->corked = !!cork;
  if (cork) {
    s->playing = 0;
    syscall(SYS_AUDIO, PAUSE, s->handle, 1, 0);
  } else if (start(s)) {
    post(on_started, s->c, s);
  }
  return post_op(on_stream_success, s->c, s, cb, arg);
}

API operation *pa_stream_flush(stream *s, stream_success_cb *cb, void *arg) {
  if (s->state != STREAM_READY) return 0;
  s->written -= queued(s);
  syscall(SYS_AUDIO, FLUSH, s->handle, 0, 0);
  s->underrun_at = s->written;
  if (s->attr.prebuf) {
    s->playing = 0;
    syscall(SYS_AUDIO, PAUSE, s->handle, 1, 0);
  }
  return post_op(on_stream_success, s->c, s, cb, arg);
}

static void update_timing(stream *s) {
  i64 latency = syscall(SYS_AUDIO, LATENCY, s->handle, 0, 0);
  timing_info *t = &s->timing;
  gettimeofday(&t->timestamp, 0);
  t->synchronized_clocks = 1;
  t->sink_usec = t->configured_sink_usec = latency > 0 ? latency : 0;
  t->playing = s->playing;
  t->write_index = s->written;
  t->read_index = s->written - queued(s);
  t->since_underrun = s->written - s->underrun_at;
  s->timed = 1;
}

static void on_timing(struct event *e) {
  if (e->s->state == STREAM_READY) update_timing(e->s);
  on_stream_success(e);
}

API operation *pa_stream_update_timing_info(stream *s, stream_success_cb *cb,
                                            void *arg) {
  if (s->state != STREAM_READY) return 0;
  return post_op(on_timing, s->c, s, cb, arg);
}

API const timing_info *pa_stream_get_timing_info(stream *s) {
  if (s->state != STREAM_READY || !s->timed) return 0;
  return &s->timing;
}
