// Reads the sound a USB audio device sends, straight from the USB port.
//
// Android's own recording is shared between apps: when the camera starts to
// film with sound, every other recording app is given silence. Talking to the
// USB port directly stays outside of that, and there is no path from here to
// the phone's microphone.
#include <errno.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
#include <linux/usbdevice_fs.h>

#ifndef FR_IOCTL
#define FR_IOCTL ioctl
#define FR_POLL poll
#endif

#define URBS 48
#define PACKETS 16

// ---------------------------------------------------------------- descriptors

typedef struct {
  int iface, alt, endpoint, packetSize, interval;
  int channels, sampleBytes, bits, rate, uac;
  int controlIface, clock, rateSettable;
} usb_format;

static int le(const uint8_t *p, int n) {
  int v = 0;
  for (int i = 0; i < n; i++) v |= p[i] << (8 * i);
  return v;
}

// finds the clock behind an entity of a class 2 device
static int find_clock(const uint8_t *d, int len, int controlIface, int id,
                      int depth) {
  int here = 0;
  if (depth > 6) return 0;
  for (int i = 0; i + 1 < len && d[i] >= 2; i += d[i]) {
    if (i + d[i] > len) break;
    if (d[i + 1] == 4 && d[i] >= 9) here = d[i + 2] == controlIface;
    if (!here || d[i + 1] != 0x24 || d[i] < 5 || d[i + 3] != id) continue;
    switch (d[i + 2]) {
      case 0x0a: return id;                                       // clock source
      case 0x0b:                                                  // selector
        return d[i] > 5 ? find_clock(d, len, controlIface, d[i + 5], depth + 1) : 0;
      case 0x0c: return find_clock(d, len, controlIface, d[i + 4], depth + 1);
      case 0x02:
        return d[i] > 7 ? find_clock(d, len, controlIface, d[i + 7], depth + 1) : 0;
      case 0x03:
        return d[i] > 8 ? find_clock(d, len, controlIface, d[i + 8], depth + 1) : 0;
    }
  }
  return 0;
}

static int score(const usb_format *f) {
  int s = 0;
  if (f->channels == 2) s += 1000;
  else if (f->channels > 2) s += 500;
  if (f->rate == 48000) s += 200;
  else if (f->rate == 44100) s += 100;
  if (f->bits <= 24) s += f->bits;
  else s += 20;
  return s;
}

// Picks the best format in the raw descriptors, for sound from the device or,
// with [out], to it. Returns 1 if found.
static int find_format(const uint8_t *d, int len, usb_format *best, int out) {
  usb_format f;
  int found = 0, streaming = 0, control = -1, link = 0, pcm = 0, configs = 0;
  memset(&f, 0, sizeof f);
  memset(best, 0, sizeof *best);
  for (int i = 0; i + 1 < len; i += d[i]) {
    if (d[i] < 2 || i + d[i] > len) break;
    const uint8_t *p = d + i;
    int n = p[0];
    if (p[1] == 2 && ++configs > 1) break;  // only the active configuration
    if (p[1] == 4 && n >= 9) {
      streaming = p[5] == 1 && p[6] == 2;
      if (p[5] == 1 && p[6] == 1) control = p[2];
      memset(&f, 0, sizeof f);
      f.iface = p[2];
      f.alt = p[3];
      f.uac = p[7] == 0x20 ? 2 : p[7] == 0 ? 1 : 3;
      f.controlIface = control;
      link = 0;
      pcm = 0;
    } else if (streaming && p[1] == 0x24 && n >= 6) {
      if (p[2] == 1) {
        link = p[3];
        if (f.uac == 1 && n >= 7) pcm = le(p + 5, 2) == 1;
        if (f.uac == 2 && n >= 16) {
          pcm = (p[6] & 1) != 0;
          f.channels = p[10];
        }
      } else if (p[2] == 2 && p[3] == 1) {
        if (f.uac == 1 && n >= 8) {
          f.channels = p[4];
          f.sampleBytes = p[5];
          f.bits = p[6];
          int kinds = p[7];
          if (kinds == 0 && n >= 14) {
            int lo = le(p + 8, 3), hi = le(p + 11, 3);
            f.rate = lo <= 48000 && hi >= 48000 ? 48000 : hi;
          }
          for (int k = 0; k < kinds && 8 + 3 * k + 2 < n; k++) {
            int r = le(p + 8 + 3 * k, 3);
            if (r == 48000 || (f.rate != 48000 && r == 44100) || !f.rate)
              f.rate = r;
          }
        }
        if (f.uac == 2) {
          f.sampleBytes = p[4];
          f.bits = p[5];
          f.rate = 48000;  // asked from the clock later
        }
      }
    } else if (streaming && p[1] == 5 && n >= 7) {
      // sound: isochronous, the right way round, and not a feedback pipe
      if (((p[2] & 0x80) == 0) == out && (p[3] & 3) == 1 && ((p[3] >> 4) & 3) != 1 && pcm &&
          f.channels > 0 && f.sampleBytes >= 2 && f.sampleBytes <= 4 &&
          (f.uac == 1 || f.uac == 2)) {
        int mps = le(p + 4, 2);
        f.endpoint = p[2];
        f.packetSize = (mps & 0x7ff) * (1 + ((mps >> 11) & 3));
        f.interval = p[6];
        if (f.uac == 2) {
          f.clock = find_clock(d, len, f.controlIface, link, 0);
          f.rateSettable = f.clock != 0;
        }
        if (f.packetSize > 0 && (!found || score(&f) > score(best))) {
          *best = f;
          found = 1;
        }
      }
    } else if (streaming && p[1] == 0x25 && n >= 4 && p[2] == 1) {
      if (found && f.uac == 1 && best->iface == f.iface && best->alt == f.alt)
        best->rateSettable = p[3] & 1;
    }
  }
  return found;
}

int fretty_find_format(const uint8_t *d, int len, usb_format *best) {
  return find_format(d, len, best, 0);
}

int fretty_find_playback(const uint8_t *d, int len, usb_format *best) {
  return find_format(d, len, best, 1);
}

// ----------------------------------------------------------------------- music

// Music for the amp. It is made on the phone's clock and played on the amp's,
// so it is stretched by a few millionths to keep the store evenly filled.
#define OUT_URBS 24
#define OUT_USUAL 12
#define OUT_MAX_PACKETS 64
#define TAPS 16
#define PHASES 128
#define STORE 48000  // frames, a power of two is not needed
#define TARGET 2880  // 60 ms at 48 kHz

typedef struct {
  float *store;  // interleaved stereo
  uint64_t in;   // frames written, under lock
  double at;     // frames played, under lock
  int primed;
  float fade;
  float sinc[PHASES + 1][TAPS];
  // the pipe
  atomic_int want, running;
  int endpoint, packetSize, channels, sampleBytes, interval, inInterval, rate;
  int packets, inflight;
  double perPacket, owed;
  double dryAt;  // when the blocks under way will have run out, in ms
  int depth;  // blocks under way at once: fewer answer faster
  double outFrames;
  double inFrames, offset;
  double even;  // in minus out, evened over about a second, for single readings
  int evened;   // jump with every block that arrives
  int offsetKnown;
  struct usbdevfs_urb *urb[OUT_URBS];
  char queued[OUT_URBS];
  atomic_llong gaps;
} music;

static void music_init(music *m) {
  m->store = calloc(STORE * 2, sizeof(float));
  for (int p = 0; p <= PHASES; p++) {
    double sum = 0, h[TAPS];
    for (int k = 0; k < TAPS; k++) {
      double x = k - (TAPS / 2 - 1) - (double)p / PHASES;
      double c = .94, w = x / (TAPS / 2);
      double s = fabs(x) < 1e-9 ? c : sin(M_PI * c * x) / (M_PI * x);
      double win = fabs(w) >= 1 ? 0 : .42 + .5 * cos(M_PI * w) + .08 * cos(2 * M_PI * w);
      h[k] = s * win;
      sum += h[k];
    }
    for (int k = 0; k < TAPS; k++) m->sinc[p][k] = (float)(h[k] / sum);
  }
}

// the next stereo frame, or silence when the store has run dry
static void music_next(music *m, float *l, float *r) {
  double fill = (double)m->in - m->at;
  *l = *r = 0;
  if (!m->primed) {
    if (fill < TARGET) return;
    m->primed = 1;
    m->fade = 0;
  }
  if (fill > STORE / 2) m->at = (double)m->in - TARGET;  // a pile-up, catch up
  if (fill < TAPS + 2) {
    m->primed = 0;
    m->gaps++;
    return;
  }
  uint64_t base = (uint64_t)m->at;
  double frac = (m->at - (double)base) * PHASES;
  int phase = (int)frac;
  float part = (float)(frac - phase), a = 0, b = 0;
  const float *h0 = m->sinc[phase], *h1 = m->sinc[phase + 1];
  for (int k = 0; k < TAPS; k++) {
    size_t i = (size_t)((base + k) % STORE) * 2;
    float h = h0[k] + (h1[k] - h0[k]) * part;
    a += m->store[i] * h;
    b += m->store[i + 1] * h;
  }
  if (m->fade < 1) {
    a *= m->fade;
    b *= m->fade;
    m->fade += 1 / 480.f;
  }
  *l = a;
  *r = b;
  double pull = (fill - TARGET) * 2e-7;
  m->at += 1 + (pull > .001 ? .001 : pull < -.001 ? -.001 : pull);
}

#include "fretty_loop.h"

static void put_sample(uint8_t *to, int bytes, float v) {
  if (v > .99999f) v = .99999f;
  if (v < -1) v = -1;
  int32_t x = (int32_t)(v * 2147483647.0f);
  for (int b = 0; b < bytes; b++) to[b] = (uint8_t)(x >> (8 * (4 - bytes + b)));
}

// --------------------------------------------------------------------- capture

typedef struct {
  int fd, frame, packetSize, lastGood, inflight;
  unsigned char endpoint;
  pthread_t thread;
  pthread_mutex_t lock;
  pthread_cond_t more;
  atomic_int stop, dead;
  struct usbdevfs_urb *urb[URBS];
  char queued[URBS];
  uint8_t *ring;
  size_t cap;
  uint64_t in, out;  // under lock
  atomic_llong badPackets, dropped;
  music m;
  looper l;
} capture;

// the loop hears each packet before anyone else, and adds itself to it
static void loop_hear(capture *c, uint8_t *d, int n) {
  looper *l = &c->l;
  const int b = l->sampleBytes, ch = l->channels;
  pthread_mutex_lock(&c->lock);
  for (int f = 0; f + c->frame <= n; f += c->frame) {
    float x[2] = {0, 0};
    int32_t raw[2] = {0, 0};
    for (int k = 0; k < ch && k < 2; k++) {
      for (int q = 0; q < b; q++)
        raw[k] |= (int32_t)((uint32_t)d[f + k * b + q] << (8 * (4 - b + q)));
      x[k] = raw[k] / 2147483648.f;
    }
    float one = ch > 1 ? (x[0] + x[1]) / 2 : x[0];
    float add = loop_take(l, one) - one;
    if (l->leak == 0 && add != 0)
      for (int k = 0; k < ch && k < 2; k++) put_sample(d + f + k * b, b, x[k] + add);
  }
  l->lastIn = now_ms();
  pthread_mutex_unlock(&c->lock);
}

static void put(capture *c, const uint8_t *data, int n) {
  n -= n % c->frame;
  if (n <= 0) return;
  pthread_mutex_lock(&c->lock);
  if (c->cap - (size_t)(c->in - c->out) < (size_t)n) {
    c->dropped += n;
  } else {
    size_t at = c->in % c->cap, first = c->cap - at;
    if (first > (size_t)n) first = n;
    if (data) {
      memcpy(c->ring + at, data, first);
      memcpy(c->ring, data + first, n - first);
    } else {
      memset(c->ring + at, 0, first);
      memset(c->ring, 0, n - first);
    }
    c->in += n;
  }
  pthread_cond_signal(&c->more);
  pthread_mutex_unlock(&c->lock);
}

static int submit(capture *c, int i) {
  struct usbdevfs_urb *u = c->urb[i];
  u->type = USBDEVFS_URB_TYPE_ISO;
  u->endpoint = c->endpoint;
  u->status = 0;
  u->flags = USBDEVFS_URB_ISO_ASAP;
  u->buffer_length = PACKETS * c->packetSize;
  u->actual_length = 0;
  u->start_frame = 0;
  u->number_of_packets = PACKETS;
  u->error_count = 0;
  u->usercontext = (void *)(intptr_t)i;
  for (int k = 0; k < PACKETS; k++) {
    u->iso_frame_desc[k].length = c->packetSize;
    u->iso_frame_desc[k].actual_length = 0;
    u->iso_frame_desc[k].status = 0;
  }
  if (FR_IOCTL(c->fd, USBDEVFS_SUBMITURB, u) < 0) return -errno;
  c->queued[i] = 1;
  c->inflight++;
  return 0;
}

static void take(capture *c, struct usbdevfs_urb *u) {
  for (int k = 0; k < PACKETS; k++) {
    int n = (int)u->iso_frame_desc[k].actual_length;
    if (u->iso_frame_desc[k].status == 0) {
      if (n > c->packetSize) n = c->packetSize;
      if (n > 0) c->lastGood = n;
      if (c->l.open) loop_hear(c, (uint8_t *)u->buffer + k * c->packetSize, n);
      put(c, (uint8_t *)u->buffer + k * c->packetSize, n);
    } else {
      // keep the timing right with a moment of silence
      c->badPackets++;
      if (c->l.open) {
        memset((uint8_t *)u->buffer + k * c->packetSize, 0, c->lastGood);
        loop_hear(c, (uint8_t *)u->buffer + k * c->packetSize, c->lastGood);
      }
      put(c, NULL, c->lastGood);
    }
  }
}

#define IS_MUSIC 1000

static int submit_music(capture *c, int i) {
  music *m = &c->m;
  struct usbdevfs_urb *u = m->urb[i];
  const int frame = m->channels * m->sampleBytes;
  uint8_t *to = u->buffer;
  // follow the amp's own clock, known from how fast its sound comes in
  double part = 1.0 / ++m->evened;
  m->even += (m->inFrames - m->outFrames - m->even) * (part > .004 ? part : .004);
  if (!m->offsetKnown && m->evened > 300) {
    m->offset = m->even;
    m->offsetKnown = 1;
  }
  double off = m->offsetKnown ? m->even - m->offset : 0;
  double pace = m->perPacket + off * 2e-5 * m->perPacket / 48;
  double most = m->packetSize / frame;
  pthread_mutex_lock(&c->lock);
  for (int k = 0; k < m->packets; k++) {
    m->owed += pace;
    int n = (int)m->owed;
    if (n > most) n = (int)most;
    m->owed -= n;
    if (m->owed > 2) m->owed = 0;
    for (int f = 0; f < n; f++) {
      float side[2];
      music_next(m, &side[0], &side[1]);
      if (c->l.open) {
        float v = loop_next(&c->l);
        side[0] += v;
        side[1] += v;
      }
      for (int ch = 0; ch < m->channels; ch++, to += m->sampleBytes)
        put_sample(to, m->sampleBytes, m->channels == 1 ? (side[0] + side[1]) / 2
                                       : ch < 2         ? side[ch]
                                                        : 0);
    }
    m->outFrames += n;
    u->iso_frame_desc[k].length = n * frame;
    u->iso_frame_desc[k].actual_length = 0;
    u->iso_frame_desc[k].status = 0;
  }
  pthread_mutex_unlock(&c->lock);
  u->type = USBDEVFS_URB_TYPE_ISO;
  u->endpoint = m->endpoint;
  u->status = 0;
  u->flags = USBDEVFS_URB_ISO_ASAP;
  u->buffer_length = (int)(to - (uint8_t *)u->buffer);
  u->actual_length = 0;
  u->start_frame = 0;
  u->number_of_packets = m->packets;
  u->error_count = 0;
  u->usercontext = (void *)(intptr_t)(IS_MUSIC + i);
  if (FR_IOCTL(c->fd, USBDEVFS_SUBMITURB, u) < 0) return -errno;
  m->queued[i] = 1;
  m->inflight++;
  return 0;
}

static void begin_music(capture *c) {
  music *m = &c->m;
  double perIn = (double)c->lastGood / c->frame;
  if (perIn < 1) return;  // the speed of the port shows once sound comes in
  double inPerSecond = m->rate / perIn;
  int slots = inPerSecond * (1 << (m->inInterval - 1)) < 2828 ? 1000 : 8000;
  double outPerSecond = (double)slots / (1 << (m->interval - 1));
  m->perPacket = m->rate / outPerSecond;
  m->packets = (int)(outPerSecond / 250);
  if (m->packets < 1) m->packets = 1;
  if (m->packets > OUT_MAX_PACKETS) m->packets = OUT_MAX_PACKETS;
  m->owed = m->outFrames = m->inFrames = 0;
  m->offsetKnown = m->evened = 0;
  m->even = 0;
  m->running = 1;
  for (int i = 0; i < m->depth; i++)
    if (submit_music(c, i) < 0) break;
  m->dryAt = now_ms() + m->inflight * 1000.0 * m->packets * m->perPacket / m->rate + 20;
  if (!m->inflight) {
    m->running = 0;
    m->want = 0;
  }
}

static void end_music(capture *c) {
  music *m = &c->m;
  for (int i = 0; i < OUT_URBS; i++)
    if (m->queued[i]) FR_IOCTL(c->fd, USBDEVFS_DISCARDURB, m->urb[i]);
}

// one finished block, or a negative error
static int reap(capture *c) {
  struct usbdevfs_urb *u = NULL;
  if (FR_IOCTL(c->fd, USBDEVFS_REAPURBNDELAY, &u) < 0) return -errno;
  int i = (int)(intptr_t)u->usercontext;
  if (i >= IS_MUSIC) {
    c->m.queued[i - IS_MUSIC] = 0;
    c->m.inflight--;
    return i;
  }
  c->queued[i] = 0;
  c->inflight--;
  return i;
}

static void *run(void *arg) {
  capture *c = arg;
  setpriority(PRIO_PROCESS, 0, -19);
  int fails = 0;
  for (int i = 0; i < URBS && !c->stop; i++)
    if (submit(c, i) < 0) break;
  if (!c->inflight) c->dead = 1;
  while (!c->stop && !c->dead) {
    struct pollfd p = {.fd = c->fd, .events = POLLOUT};
    FR_POLL(&p, 1, 100);
    int r = -EAGAIN;
    if (c->m.want && !c->m.running) begin_music(c);
    while (!c->stop && (r = reap(c)) >= 0) {
      if (r >= IS_MUSIC) {
        music *m = &c->m;
        int status = m->urb[r - IS_MUSIC]->status;
        if (status == -ENODEV || status == -ESHUTDOWN) {
          c->dead = 1;
          break;
        }
        double t = now_ms(), late = t - m->dryAt;
        if (m->want && late > 0) {
          // everything had run out: step over the hole to stay in time
          int64_t hole = (int64_t)(late * m->rate / 1000);
          m->outFrames += hole;
          pthread_mutex_lock(&c->lock);
          c->l.out += hole;
          c->l.slips++;
          pthread_mutex_unlock(&c->lock);
          m->dryAt = t;
        } else if (late <= 0) {
          m->dryAt = t + m->inflight * 1000.0 * m->packets * m->perPacket / m->rate;
        }
        if (m->want) {
          submit_music(c, r - IS_MUSIC);
          m->dryAt += 1000.0 * m->packets * m->perPacket / m->rate;
          // the phone was too slow for so few blocks: keep more ready
          for (int more = 0; late > 0 && more < 4 && m->depth < OUT_URBS; more++) {
            double sent = m->outFrames;
            if (submit_music(c, m->depth) < 0) break;
            sent = m->outFrames - sent;
            m->offset -= sent;  // these stay ahead, the pace must not make up for them
            m->even -= sent;
            m->depth++;
            m->dryAt += 1000.0 * m->packets * m->perPacket / m->rate;
          }
        }
        else end_music(c);
        if (!m->inflight) m->running = 0;
        continue;
      }
      struct usbdevfs_urb *u = c->urb[r];
      if (u->status == -ENODEV || u->status == -ESHUTDOWN) {
        c->dead = 1;
        break;
      }
      uint64_t before = c->in;
      take(c, u);
      if (c->m.running) c->m.inFrames += (double)(c->in - before) / c->frame;
      int e = submit(c, r);
      if (e == 0) {
        fails = 0;
      } else if (e == -ENODEV || ++fails > URBS) {
        c->dead = 1;
        break;
      }
    }
    if (r == -ENODEV) c->dead = 1;
    if (!c->inflight) c->dead = 1;
    if ((p.revents & (POLLHUP | POLLERR)) && r < 0) c->dead = 1;
  }
  for (int i = 0; i < URBS; i++)
    if (c->queued[i]) FR_IOCTL(c->fd, USBDEVFS_DISCARDURB, c->urb[i]);
  end_music(c);
  for (int tries = 0; c->inflight + c->m.inflight > 0 && tries < 50; tries++) {
    int r = reap(c);
    if (r == -ENODEV) break;
    if (r < 0) usleep(4000);
  }
  pthread_mutex_lock(&c->lock);
  pthread_cond_broadcast(&c->more);
  pthread_mutex_unlock(&c->lock);
  return NULL;
}

capture *fretty_start(int fd, int endpoint, int packetSize, int frame,
                      int bytesPerSecond) {
  if (frame <= 0 || packetSize < frame) return NULL;
  capture *c = calloc(1, sizeof *c);
  if (!c) return NULL;
  c->fd = fd;
  c->endpoint = endpoint;
  c->packetSize = packetSize;
  c->frame = frame;
  c->cap = (size_t)bytesPerSecond * 6;  // six seconds of patience
  c->cap -= c->cap % frame;
  c->ring = malloc(c->cap);
  pthread_mutex_init(&c->lock, NULL);
  pthread_condattr_t clock;
  pthread_condattr_init(&clock);
  pthread_condattr_setclock(&clock, CLOCK_MONOTONIC);
  pthread_cond_init(&c->more, &clock);
  music_init(&c->m);
  int ok = c->ring != NULL && c->m.store != NULL;
  for (int i = 0; i < URBS; i++) {
    c->urb[i] = calloc(1, sizeof(struct usbdevfs_urb) +
                              PACKETS * sizeof(struct usbdevfs_iso_packet_desc));
    if (c->urb[i]) c->urb[i]->buffer = malloc(PACKETS * packetSize);
    if (!c->urb[i] || !c->urb[i]->buffer) ok = 0;
  }
  if (ok && pthread_create(&c->thread, NULL, run, c) == 0) return c;
  for (int i = 0; i < URBS; i++)
    if (c->urb[i]) {
      free(c->urb[i]->buffer);
      free(c->urb[i]);
    }
  free(c->m.store);
  free(c->ring);
  free(c);
  return NULL;
}

// Waits for sound. 0 means none came in time, -1 that the device is gone.
int fretty_read(capture *c, uint8_t *to, int max, int waitMs) {
  max -= max % c->frame;
  struct timespec until;
  clock_gettime(CLOCK_MONOTONIC, &until);
  until.tv_nsec += (long)(waitMs % 1000) * 1000000L;
  until.tv_sec += waitMs / 1000 + until.tv_nsec / 1000000000L;
  until.tv_nsec %= 1000000000L;
  pthread_mutex_lock(&c->lock);
  while (c->in == c->out && !c->dead && !c->stop)
    if (pthread_cond_timedwait(&c->more, &c->lock, &until) == ETIMEDOUT) break;
  size_t have = (size_t)(c->in - c->out);
  int n = have < (size_t)max ? (int)have : max;
  size_t at = c->out % c->cap, first = c->cap - at;
  if (first > (size_t)n) first = n;
  memcpy(to, c->ring + at, first);
  memcpy(to + first, c->ring, n - first);
  c->out += n;
  pthread_mutex_unlock(&c->lock);
  if (n == 0 && c->dead) return -1;
  return n;
}

void fretty_stop(capture *c) {
  c->stop = 1;
  pthread_join(c->thread, NULL);
  for (int i = 0; i < URBS; i++) {
    free(c->urb[i]->buffer);
    free(c->urb[i]);
  }
  for (int i = 0; i < OUT_URBS; i++)
    if (c->m.urb[i]) {
      free(c->m.urb[i]->buffer);
      free(c->m.urb[i]);
    }
  free(c->m.store);
  loop_free(&c->l);
  pthread_mutex_destroy(&c->lock);
  pthread_cond_destroy(&c->more);
  free(c->ring);
  free(c);
}

// Opens the way to the amp. The music itself comes with fretty_music_write.
int fretty_music_start(capture *c, int endpoint, int packetSize, int channels,
                       int sampleBytes, int interval, int inInterval, int rate) {
  music *m = &c->m;
  if (m->want || m->running) return 0;
  if (m->depth < 2 || m->depth > OUT_URBS) m->depth = OUT_USUAL;
  if (channels < 1 || sampleBytes < 2 || sampleBytes > 4 || interval < 1 ||
      interval > 8 || inInterval < 1 || inInterval > 8 ||
      packetSize < channels * sampleBytes)
    return 0;
  m->endpoint = endpoint;
  m->packetSize = packetSize;
  m->channels = channels;
  m->sampleBytes = sampleBytes;
  m->interval = interval;
  m->inInterval = inInterval;
  m->rate = rate;
  for (int i = 0; i < OUT_URBS; i++)
    if (!m->urb[i]) {
      m->urb[i] = calloc(1, sizeof(struct usbdevfs_urb) +
                                OUT_MAX_PACKETS * sizeof(struct usbdevfs_iso_packet_desc));
      if (m->urb[i]) m->urb[i]->buffer = malloc((size_t)OUT_MAX_PACKETS * packetSize);
      if (!m->urb[i] || !m->urb[i]->buffer) return 0;
    }
  pthread_mutex_lock(&c->lock);
  m->in = 0;
  m->at = 0;
  m->primed = 0;
  pthread_mutex_unlock(&c->lock);
  m->want = 1;
  return 1;
}

// Interleaved 16 bit stereo at the amp's rate.
void fretty_music_write(capture *c, const int16_t *s, int frames, float gain) {
  music *m = &c->m;
  if (!m->want) return;
  pthread_mutex_lock(&c->lock);
  for (int i = 0; i < frames; i++, m->in++) {
    size_t at = (size_t)(m->in % STORE) * 2;
    m->store[at] = s[i * 2] / 32768.f * gain;
    m->store[at + 1] = s[i * 2 + 1] / 32768.f * gain;
  }
  if ((double)m->in - m->at > STORE - TAPS * 4) m->at = (double)m->in - TARGET;
  pthread_mutex_unlock(&c->lock);
}

void fretty_music_stop(capture *c) {
  c->m.want = 0;
  for (int i = 0; i < 100 && c->m.running && !c->dead; i++) usleep(4000);
}

// ---- the looper pedal, from the outside

// Call before the music pipe opens, so that it opens as a short one.
int fretty_loop_open(capture *c, int channels, int sampleBytes, int rate, int seconds) {
  looper *l = &c->l;
  if (l->open) return 1;
  memset(l, 0, sizeof *l);
  l->channels = channels;
  l->sampleBytes = sampleBytes;
  l->rate = rate;
  l->max = (int64_t)rate * seconds;
  l->hist = calloc(HIST, sizeof(float));
  l->said = calloc(HIST, sizeof(float));
  l->noise = calloc(HIST, sizeof(float));
  l->pre = calloc(loop_pre_length(l), sizeof(float));
  l->preLow = calloc(loop_pre_length(l), sizeof(float));
  if (!l->hist || !l->said || !l->noise || !l->pre || !l->preLow) {
    loop_free(l);
    return 0;
  }
  l->stopAt = -1;
  l->state = LOOP_EMPTY;
  l->volume = l->match = 1;
  l->lag = rate / 20;
  l->probeAt = -1;
  l->fromTop = l->ring = l->keepClick = 1;
  l->bpm = 90;
  l->beats = l->wantBeats = 4;
  l->beat = rate * 60.0 / l->bpm;
  l->clickLevel = 1;
  l->clickAge = -1;
  if (!c->m.running) c->m.depth = 8;
  // a soft hiss that fits nothing but itself
  uint32_t r = 2463534242u;
  float a = 0;
  for (int k = 0; k < PROBE; k++) {
    r ^= r << 13; r ^= r >> 17; r ^= r << 5;
    a += .5f * ((r / 4294967296.f * 2 - 1) - a);
    l->probe[k] = .12f * a * (.5f - .5f * cosf(2 * (float)M_PI * k / PROBE));
  }
  l->lastIn = now_ms();
  pthread_mutex_lock(&c->lock);
  l->open = 1;
  pthread_mutex_unlock(&c->lock);
  return 1;
}

void fretty_loop_close(capture *c) {
  looper *l = &c->l;
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  l->open = 0;
  pthread_mutex_unlock(&c->lock);
  usleep(30000);  // a packet may be half way through
  pthread_mutex_lock(&c->lock);
  loop_free(l);
  c->m.depth = OUT_USUAL;
  pthread_mutex_unlock(&c->lock);
}

// Plays the test sound and looks for it in what comes back during the next
// half second. With [first] it learns the lag and the level, otherwise whether
// the loop leaks into the guitar's own signal. Gives the strength found, 0
// when it was not there. Blocks for about 0.7 s.
float fretty_loop_probe(capture *c, int first) {
  looper *l = &c->l;
  const int reach = l->rate * 2 / 5;
  if (!l->open) return 0;
  // the music pipe needs half a second to find its pace
  for (int i = 0; i < 200 && !(c->m.running && c->m.offsetKnown) && !c->dead && l->open; i++)
    usleep(10000);
  if (!c->m.running || !c->m.offsetKnown) return 0;
  pthread_mutex_lock(&c->lock);
  int64_t at = l->probeAt = l->out + 64;
  pthread_mutex_unlock(&c->lock);
  for (int i = 0; i < 150 && l->in < at + reach + PROBE + l->rate / 5 && !c->dead && l->open; i++)
    usleep(10000);
  const int n = reach + PROBE;
  float *x = malloc(n * sizeof(float));
  if (!x) return 0;
  // in and out begin their count at different moments, so look around too
  int64_t from = first ? at - l->rate / 20 : at + l->lag - 8;
  int lags = first ? reach : 17;
  pthread_mutex_lock(&c->lock);
  if (!l->open) {
    pthread_mutex_unlock(&c->lock);
    free(x);
    return 0;
  }
  for (int k = 0; k < lags + PROBE; k++) {
    int64_t i = from + k;
    x[k] = i >= 0 && i < l->in && l->in - i < HIST ? l->hist[i & (HIST - 1)] : 0;
  }
  l->probeAt = -1;
  pthread_mutex_unlock(&c->lock);
  double own = 0, best = 0, sum = 0;
  int where = 0;
  for (int k = 0; k < PROBE; k++) own += l->probe[k] * l->probe[k];
  for (int d = 0; d < lags; d++) {
    float s = 0;
    for (int k = 0; k < PROBE; k++) s += x[d + k] * l->probe[k];
    double g = s / own;
    sum += fabs(g);
    if (fabs(g) > fabs(best)) best = g, where = d;
  }
  free(x);
  if (first) {
    if (fabs(best) < .02 || fabs(best) < 8 * sum / lags) return 0;
    pthread_mutex_lock(&c->lock);
    l->lag = from + where - at;
    float m = 1 / (float)fabs(best);
    l->match = m < .25f ? .25f : m > 4 ? 4 : m;
    l->leak = 0;
    pthread_mutex_unlock(&c->lock);
  } else {
    pthread_mutex_lock(&c->lock);
    l->leak = fabs(best) * l->match > .1 ? (float)best * l->match : 0;
    pthread_mutex_unlock(&c->lock);
  }
  return (float)best;
}

// from the top, ring on, metronome, tempo, beats in a bar, bars (0 = open end),
// how loud it ticks, tick on after the first recording, tick right now,
// the next layer is a bass
#define LOOP_WISHES 10
void fretty_loop_set(capture *c, const double *v) {
  looper *l = &c->l;
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  l->fromTop = v[0] != 0;
  l->ring = v[1] != 0;
  l->metro = v[2] != 0;
  l->clickLevel = v[6] < 0 ? 0 : v[6] > 2 ? 2 : (float)v[6];
  l->keepClick = v[7] != 0;
  l->asBass = v[9] != 0;
  int preview = v[8] != 0;
  l->bpm = v[3] < 30 ? 30 : v[3] > 260 ? 260 : v[3];
  l->wantBeats = v[4] < 1 ? 1 : v[4] > 12 ? 12 : (int)v[4];
  l->wantBars = v[5] < 0 ? 0 : (int)v[5];
  if (l->len > 0 && !l->toBeat && l->state != LOOP_REC) {
    // played without a metronome: the ticks fit themselves to the loop
    l->beats = l->wantBeats;
    l->beat = l->rate * 60.0 / l->bpm;
    l->turnBeats = loop_turn_beats(l);
  }
  if (l->state == LOOP_EMPTY) {
    double beat = l->beat;
    l->beats = l->wantBeats;
    l->beat = l->rate * 60.0 / l->bpm;
    if (preview && (!l->preview || beat != l->beat)) l->grid = l->out + l->lag + 480;
  }
  l->preview = preview;
  pthread_mutex_unlock(&c->lock);
}

// ends the first recording at index i, or at the nearest bar with a metronome
static int loop_close_at(looper *l, int64_t i, int down) {
  int64_t n = i - l->start;
  if (l->toBeat) {
    double bar = l->beat * l->beats;
    int64_t bars = down ? (int64_t)floor(n / bar) : llround(n / bar);
    if (bars < 1) {
      if (down) return 0;
      bars = 1;
    }
    n = llround(bars * bar);
    l->turnBeats = (int)bars * l->beats;
    if (n > l->max) return 0;
  } else if (n < l->rate * 3 / 10) {
    return 0;  // a double touch
  }
  l->len = n;
  l->stopAt = l->start + n;
  if (!l->toBeat) l->turnBeats = loop_turn_beats(l);
  if (l->stopAt >= l->in) return 1;  // the sound to come completes it
  loop_closed(l);
  loop_tail_begin(l, l->v[0], l->stopAt);
  for (int64_t k = l->stopAt; k < l->in && l->tail; k++) loop_tail(l, k, l->hist[k & (HIST - 1)]);
  // more was taken in than belongs to the loop
  memset(l->v[0]->peak + n / BLOCK + 1, 0,
         (l->v[0]->room / BLOCK - n / BLOCK) * sizeof(float));
  l->state = LOOP_PLAY;
  return 1;
}

static int64_t loop_index_of(looper *l, double age) {
  double since = now_ms() - l->lastIn;
  if (since > 25) since = 25;
  int64_t i = l->in + (int64_t)((since - age) * l->rate / 1000);
  if (i < l->in - HIST / 2) i = l->in - HIST / 2;
  return i < 0 ? 0 : i;
}

// The big button. [age] is how long ago it was touched, in ms.
void fretty_loop_tap(capture *c, double age) {
  looper *l = &c->l;
  if (!l->open) return;
  // what may be needed is made first, so that the sound never waits for it
  layer *fresh = NULL, *old = NULL;
  if (l->state == LOOP_EMPTY) fresh = layer_new(l->max + 1, l->asBass);
  if (l->state == LOOP_PLAY && loop_can_add(l)) fresh = layer_new(l->len, l->asBass);
  pthread_mutex_lock(&c->lock);
  int64_t i = loop_index_of(l, age);
  switch (l->state) {
    case LOOP_EMPTY:
      if (!fresh) break;
      fresh->id = 1;
      l->v[0] = fresh;
      l->octaveOf = NULL;
      l->n = 1;
      fresh = NULL;
      l->len = 0;
      l->stopAt = -1;
      l->playGain = 0;
      l->preview = 0;
      l->beat = l->rate * 60.0 / l->bpm;
      l->beats = l->wantBeats;
      l->bars = l->metro ? l->wantBars : 0;
      l->toBeat = l->metro;
      if (l->metro) {
        l->grid = l->out + l->lag + 240;
        l->start = l->grid + llround(l->beats * l->beat);
        if (l->bars) {
          l->len = llround(l->bars * l->beats * l->beat);
          if (l->len > l->max) l->len = 0;
          else l->stopAt = l->start + l->len;
          l->turnBeats = l->bars * l->beats;
        }
        l->state = LOOP_COUNT;
      } else {
        l->start = l->grid = i;
        for (int64_t k = i; k < l->in; k++) loop_first(l, k - i, l->hist[k & (HIST - 1)]);
        l->state = LOOP_REC;
      }
      break;
    case LOOP_COUNT:  // changed my mind
      l->state = LOOP_EMPTY;
      l->len = 0;
      old = l->v[0];
      l->n = 0;
      break;
    case LOOP_REC:
      if (l->stopAt < 0 || l->bars) loop_close_at(l, i, 0);
      break;
    case LOOP_PLAY: {
      if (!fresh || !loop_can_add(l)) break;
      if (l->n && l->v[l->n - 1]->undone) {
        old = l->v[--l->n];
        if (l->tail == old) l->tail = NULL;
      }
      for (int id = 1; !fresh->id; id++) {
        int taken = 0;
        for (int k = 0; k < l->n; k++) taken |= l->v[k]->id == id;
        if (!taken) fresh->id = id;
      }
      l->dub = l->v[l->n++] = fresh;
      l->octaveOf = NULL;
      fresh = NULL;
      l->dubTop = l->fromTop;
      if (l->fromTop) {
        int64_t p = loop_place(l, i);
        // a touch just after the top still means this turn
        l->dubAt = p < l->rate / 4 && p < l->len / 4 ? i - p : i - p + l->len;
        l->dubEnd = l->dubAt + l->len;
      } else {
        l->dubAt = i;
        l->dubEnd = INT64_MAX;
      }
      l->state = l->fromTop && l->dubAt > l->in ? LOOP_WAIT : LOOP_DUB;
      int64_t from = l->dubAt - (l->dubTop ? loop_pre_length(l) : 0);
      if (from < l->in - HIST / 2) from = l->in - HIST / 2;
      for (int64_t k = from < 0 ? 0 : from; k < l->in; k++) {
        float w = loop_dub_weight(l, k);
        if (w > 0) loop_add(l, l->dub, loop_place(l, k), l->hist[k & (HIST - 1)] * w);
      }
      break;
    }
    case LOOP_WAIT:  // changed my mind
      old = l->dub;
      l->dub = NULL;
      l->n--;
      l->state = LOOP_PLAY;
      break;
    case LOOP_DUB:
      l->dubEnd = l->in;
      break;
    case LOOP_STOP:
      l->start = l->out + l->lag;
      l->stopAt = -1;
      l->tail = NULL;
      l->state = LOOP_PLAY;
      break;
  }
  pthread_mutex_unlock(&c->lock);
  layer_free(fresh);
  layer_free(old);
}

void fretty_loop_stop(capture *c) {
  looper *l = &c->l;
  if (!l->open) return;
  layer *old = NULL;
  pthread_mutex_lock(&c->lock);
  if (l->state == LOOP_REC && !loop_close_at(l, l->in, 1)) l->state = LOOP_COUNT;
  if (l->state == LOOP_COUNT) {
    l->state = LOOP_EMPTY;
    l->len = 0;
    old = l->v[0];
    l->n = 0;
  } else if (l->state != LOOP_EMPTY) {
    if (l->state == LOOP_REC) loop_closed(l);
    if (l->state == LOOP_WAIT) {
      old = l->dub;
      l->n--;
    }
    l->dub = NULL;
    l->state = LOOP_STOP;
  }
  pthread_mutex_unlock(&c->lock);
  layer_free(old);
}

// takes the latest layer away, or brings it back
void fretty_loop_undo(capture *c) {
  looper *l = &c->l;
  if (!l->open) return;
  layer *old = NULL;
  pthread_mutex_lock(&c->lock);
  if (l->n > 1) {
    if (l->state == LOOP_WAIT) {  // nothing in it yet
      old = l->dub;
      l->n--;
      l->state = LOOP_PLAY;
    } else {
      l->v[l->n - 1]->undone ^= 1;
      if (l->state == LOOP_DUB) l->state = LOOP_PLAY;
    }
    l->dub = NULL;
  }
  pthread_mutex_unlock(&c->lock);
  layer_free(old);
}

// lets everything that is about to go fade out first
static void loop_hush(capture *c, layer *y) {
  looper *l = &c->l;
  for (int i = 0; i < 25 && c->m.running && !c->dead; i++) {
    pthread_mutex_lock(&c->lock);
    float g = y && l->playGain > 0 ? y->gain : l->playGain;
    pthread_mutex_unlock(&c->lock);
    if (g <= 0) return;
    usleep(3000);
  }
}

void fretty_loop_clear(capture *c) {
  looper *l = &c->l;
  if (!l->open) return;
  layer *old[LAYERS];
  int n;
  pthread_mutex_lock(&c->lock);
  l->state = LOOP_STOP;
  l->dub = l->tail = NULL;
  pthread_mutex_unlock(&c->lock);
  loop_hush(c, NULL);
  pthread_mutex_lock(&c->lock);
  n = l->n;
  memcpy(old, l->v, sizeof old);
  l->n = 0;
  l->len = 0;
  l->stopAt = -1;
  l->playGain = 0;
  l->state = LOOP_EMPTY;
  pthread_mutex_unlock(&c->lock);
  for (int k = 0; k < n; k++) layer_free(old[k]);
}

static layer *loop_find(looper *l, int id) {
  for (int k = 0; k < l->n; k++)
    if (l->v[k]->id == id) return l->v[k];
  return NULL;
}

// Turns a finished layer into a bass, or back. The guitar itself is kept.
// Takes a moment for a long loop, so not for the thread that draws.
int fretty_loop_bass(capture *c, int id, int on) {
  looper *l = &c->l;
  float *copy = NULL, *low = NULL;
  int64_t n = 0;
  int have = 0;
  if (!l->open) return 0;
  pthread_mutex_lock(&c->lock);
  layer *y = loop_find(l, id);
  int busy = l->state == LOOP_REC || l->state == LOOP_COUNT || l->dub == y || l->tail == y;
  if (y && y->low && !busy) {
    y->bass = on;
    have = 1;
  } else if (y && on && !busy && loop_used(l, l->n) + l->len * 4 <= LOOP_ROOM) {
    n = l->len;
    if ((copy = malloc(n * sizeof(float)))) memcpy(copy, y->d, n * sizeof(float));
  }
  pthread_mutex_unlock(&c->lock);
  if (have || !copy) return have;
  low = malloc(n * sizeof(float));
  bass *b = malloc(sizeof *b);
  if (low && b) {
    // the end of the loop leads into its start
    bass_start(b, l->rate);
    for (int64_t k = n > l->rate ? n - l->rate : 0; k < n; k++) bass_next(b, copy[k]);
    for (int64_t k = 0; k < n; k++) low[k] = bass_next(b, copy[k]);
    pthread_mutex_lock(&c->lock);
    y = l->open ? loop_find(l, id) : NULL;
    if (y && !y->low && l->len == n) {
      y->low = low;
      y->bass = 1;
      low = NULL;
      have = 1;
    }
    pthread_mutex_unlock(&c->lock);
  }
  free(b);
  free(copy);
  free(low);
  return have;
}

void fretty_loop_layer(capture *c, int id, int on, float level) {
  looper *l = &c->l;
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  layer *y = loop_find(l, id);
  if (y) {
    y->on = on;
    y->level = level < 0 ? 0 : level > 2 ? 2 : level;
  }
  pthread_mutex_unlock(&c->lock);
}

void fretty_loop_remove(capture *c, int id) {
  looper *l = &c->l;
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  layer *y = loop_find(l, id);
  int busy = l->state == LOOP_REC || l->state == LOOP_COUNT, last = l->n < 2;
  if (y && !busy) {
    y->dead = 1;
    if (l->dub == y) {
      l->dub = NULL;
      l->state = LOOP_PLAY;
    }
    if (l->tail == y) l->tail = NULL;
  }
  pthread_mutex_unlock(&c->lock);
  if (!y || busy) return;
  if (last) return fretty_loop_clear(c);
  loop_hush(c, y);
  pthread_mutex_lock(&c->lock);
  for (int k = 0, to = 0; k < l->n; k++)
    if (l->v[k] != y) l->v[to++] = l->v[k];
  l->n--;
  pthread_mutex_unlock(&c->lock);
  layer_free(y);
}

void fretty_loop_volume(capture *c, float v) {
  if (c->l.open) c->l.volume = v < 0 ? 0 : v > 2 ? 2 : v;
}

// state, place ms, length ms, layers, latest one undone, lag frames, holes,
// beat in the bar from 1 or 0, beats or ms until it starts, may add a layer,
// tempo of the loop x 10, bars in the loop
#define LOOP_INFO 12
void fretty_loop_info(capture *c, int *v) {
  looper *l = &c->l;
  memset(v, 0, LOOP_INFO * sizeof *v);
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  const int turning = l->state == LOOP_PLAY || l->state == LOOP_DUB || l->state == LOOP_WAIT;
  int64_t at = l->state == LOOP_REC ? l->in - l->start : turning ? loop_place(l, l->in) : 0;
  v[0] = l->state;
  v[1] = (int)(at * 1000 / l->rate);
  v[2] = (int)(l->len * 1000 / l->rate);
  v[3] = l->state == LOOP_COUNT ? 0 : l->n;
  v[4] = l->n > 0 && l->v[l->n - 1]->undone;
  v[5] = (int)l->lag;
  v[6] = l->slips;
  if (l->metro || l->preview) {
    if (turning && l->turnBeats > 0)
      v[7] = (int)(loop_place(l, l->in) * l->turnBeats / l->len) % l->beats + 1;
    else if (l->state == LOOP_REC || l->state == LOOP_COUNT || l->preview)
      v[7] = l->in < l->grid ? 0 : (int)((l->in - l->grid) / l->beat) % l->beats + 1;
  }
  if (l->state == LOOP_COUNT) {
    double left = ceil((l->start - l->in) / l->beat);
    v[8] = left > l->beats ? l->beats : left < 1 ? 1 : (int)left;
  }
  if (l->state == LOOP_WAIT) v[8] = (int)((l->dubAt - l->in) * 1000 / l->rate);
  v[9] = loop_can_add(l);
  if (l->len > 0 && l->turnBeats > 0) {
    v[10] = (int)lround(600.0 * l->rate * l->turnBeats / l->len);
    v[11] = l->turnBeats / l->beats;
  }
  pthread_mutex_unlock(&c->lock);
}

// for each layer: id, on, level, undone, bass, and [steps] heights of its picture.
// Gives the number of values written.
int fretty_loop_layers(capture *c, float *out, int steps) {
  looper *l = &c->l;
  int w = 0;
  if (!l->open) return 0;
  pthread_mutex_lock(&c->lock);
  int64_t all = l->len > 0 ? l->len : l->state == LOOP_REC ? l->in - l->start : 0;
  if (all > l->max) all = l->max;
  for (int k = 0; k < l->n && l->state != LOOP_COUNT; k++) {
    layer *y = l->v[k];
    if (y->dead) continue;
    out[w++] = y->id;
    out[w++] = y->on;
    out[w++] = y->level;
    out[w++] = y->undone;
    out[w++] = y->bass;
    for (int s = 0; s < steps; s++) {
      int64_t a = all * s / steps / BLOCK, b = all * (s + 1) / steps / BLOCK;
      float most = 0;
      for (int64_t q = a; q <= b && q * BLOCK < all; q++)
        if (y->peak[q] > most) most = y->peak[q];
      out[w++] = most;
    }
  }
  pthread_mutex_unlock(&c->lock);
  return w;
}

#define CURVE 8192
static void loop_fft(float *re, float *im) {
  for (int i = 1, j = 0; i < CURVE; i++) {
    int bit = CURVE >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) {
      float t = re[i]; re[i] = re[j]; re[j] = t;
      t = im[i]; im[i] = im[j]; im[j] = t;
    }
  }
  for (int n = 2; n <= CURVE; n <<= 1) {
    const double a = -2 * M_PI / n;
    for (int k = 0; k < n / 2; k++) {
      const float cr = (float)cos(a * k), ci = (float)sin(a * k);
      for (int i = k; i < CURVE; i += n) {
        const int j = i + n / 2;
        const float xr = re[j] * cr - im[j] * ci, xi = re[j] * ci + im[j] * cr;
        re[j] = re[i] - xr; im[j] = im[i] - xi;
        re[i] += xr; im[i] += xi;
      }
    }
  }
}

// How strong a layer is from 35 Hz to 7 kHz, in dB, over the whole loop.
// The steps are equal on a musical scale. Gives 0 when there is nothing.
int fretty_loop_curve(capture *c, int id, float *out, int steps) {
  looper *l = &c->l;
  float *re = malloc(CURVE * 2 * sizeof(float)), *im = re ? re + CURVE : NULL;
  double *sum = calloc(CURVE / 2 + 1, sizeof(double));
  int windows = 0, found = 0;
  if (!re || !sum || !l->open) goto done;
  for (int w = 0; w < 14; w++) {
    pthread_mutex_lock(&c->lock);
    layer *y = l->open && l->len > 0 && l->state != LOOP_REC ? loop_find(l, id) : NULL;
    if (y) {
      int64_t from = l->len * w / 14;
      for (int k = 0; k < CURVE; k++) re[k] = (y->bass && y->low ? y->low : y->d)[(from + k) % l->len];
    }
    pthread_mutex_unlock(&c->lock);
    if (!y) goto done;
    if (w * (int64_t)CURVE / 2 > l->len + CURVE) break;
    double e = 0;
    for (int k = 0; k < CURVE; k++) {
      re[k] *= .5f - .5f * cosf(2 * (float)M_PI * k / CURVE);
      im[k] = 0;
      e += re[k] * re[k];
    }
    if (e < 1e-9) continue;
    loop_fft(re, im);
    for (int k = 0; k <= CURVE / 2; k++) sum[k] += re[k] * re[k] + im[k] * im[k];
    windows++;
  }
  if (!windows) goto done;
  for (int s = 0; s < steps; s++) {
    // a sixth of an octave to each side
    const double f = 35 * pow(200, (double)s / (steps - 1)), bin = (double)l->rate / CURVE;
    double lo = f / 1.122 / bin, hi = f * 1.122 / bin, e = 0;
    for (int k = (int)lo; k <= (int)hi + 1 && k <= CURVE / 2; k++) {
      double a = k - .5 > lo ? k - .5 : lo, b = k + .5 < hi ? k + .5 : hi;
      if (b > a) e += sum[k] * (b - a);
    }
    out[s] = (float)(10 * log10(e / windows + 1e-12));
  }
  found = 1;
done:
  free(re);
  free(sum);
  return found;
}

// Hands an interface back to Android's own driver.
int fretty_give_back(int fd, int iface) {
  struct usbdevfs_ioctl cmd = {
      .ifno = iface, .ioctl_code = USBDEVFS_CONNECT, .data = NULL};
  return FR_IOCTL(fd, USBDEVFS_IOCTL, &cmd) < 0 ? -errno : 0;
}

#ifdef __ANDROID__
#include <jni.h>

#define JNI(ret, name) \
  JNIEXPORT ret JNICALL Java_com_tuntori_mightieramp_UsbSound_##name

JNI(jintArray, findFormat)(JNIEnv *env, jclass k, jbyteArray raw, jboolean toDevice) {
  jsize len = (*env)->GetArrayLength(env, raw);
  jbyte *d = (*env)->GetByteArrayElements(env, raw, NULL);
  usb_format f;
  int ok = d && find_format((const uint8_t *)d, len, &f, toDevice ? 1 : 0);
  if (d) (*env)->ReleaseByteArrayElements(env, raw, d, JNI_ABORT);
  if (!ok) return NULL;
  jint v[13] = {f.iface,        f.alt,         f.endpoint, f.packetSize,
                f.interval,     f.channels,    f.sampleBytes, f.bits,
                f.rate,         f.uac,         f.controlIface, f.clock,
                f.rateSettable};
  jintArray out = (*env)->NewIntArray(env, 13);
  if (out) (*env)->SetIntArrayRegion(env, out, 0, 13, v);
  return out;
}

JNI(jlong, start)(JNIEnv *env, jclass k, jint fd, jint ep, jint packet,
                  jint frame, jint bps) {
  return (jlong)(intptr_t)fretty_start(fd, ep, packet, frame, bps);
}

JNI(jint, read)(JNIEnv *env, jclass k, jlong h, jbyteArray to, jint waitMs) {
  capture *c = (capture *)(intptr_t)h;
  uint8_t part[16384];
  jsize room = (*env)->GetArrayLength(env, to);
  if (room > (jsize)sizeof part) room = sizeof part;
  int n = fretty_read(c, part, room, waitMs);
  if (n > 0) (*env)->SetByteArrayRegion(env, to, 0, n, (const jbyte *)part);
  return n;
}

JNI(jlong, lostBytes)(JNIEnv *env, jclass k, jlong h) {
  capture *c = (capture *)(intptr_t)h;
  return c->dropped + c->badPackets * c->lastGood;
}

JNI(void, stop)(JNIEnv *env, jclass k, jlong h) {
  fretty_stop((capture *)(intptr_t)h);
}

JNI(jboolean, musicStart)(JNIEnv *env, jclass k, jlong h, jint ep, jint packet,
                          jint channels, jint bytes, jint interval, jint inInterval,
                          jint rate) {
  return (jboolean)fretty_music_start((capture *)(intptr_t)h, ep, packet, channels,
                                      bytes, interval, inInterval, rate);
}

JNI(void, musicWrite)(JNIEnv *env, jclass k, jlong h, jshortArray s, jint frames,
                      jfloat gain) {
  jshort *p = (*env)->GetShortArrayElements(env, s, NULL);
  if (!p) return;
  fretty_music_write((capture *)(intptr_t)h, p, frames, gain);
  (*env)->ReleaseShortArrayElements(env, s, p, JNI_ABORT);
}

JNI(void, musicStop)(JNIEnv *env, jclass k, jlong h) {
  fretty_music_stop((capture *)(intptr_t)h);
}

JNI(jboolean, loopOpen)(JNIEnv *env, jclass k, jlong h, jint channels, jint bytes,
                        jint rate, jint seconds) {
  return (jboolean)fretty_loop_open((capture *)(intptr_t)h, channels, bytes, rate, seconds);
}
JNI(void, loopClose)(JNIEnv *env, jclass k, jlong h) {
  fretty_loop_close((capture *)(intptr_t)h);
}
JNI(jfloat, loopProbe)(JNIEnv *env, jclass k, jlong h, jboolean first) {
  return fretty_loop_probe((capture *)(intptr_t)h, first);
}
JNI(void, loopTap)(JNIEnv *env, jclass k, jlong h, jdouble age) {
  fretty_loop_tap((capture *)(intptr_t)h, age);
}
JNI(void, loopStop)(JNIEnv *env, jclass k, jlong h) {
  fretty_loop_stop((capture *)(intptr_t)h);
}
JNI(void, loopUndo)(JNIEnv *env, jclass k, jlong h) {
  fretty_loop_undo((capture *)(intptr_t)h);
}
JNI(void, loopClear)(JNIEnv *env, jclass k, jlong h) {
  fretty_loop_clear((capture *)(intptr_t)h);
}
JNI(void, loopVolume)(JNIEnv *env, jclass k, jlong h, jfloat v) {
  fretty_loop_volume((capture *)(intptr_t)h, v);
}
JNI(void, loopSet)(JNIEnv *env, jclass k, jlong h, jdoubleArray wishes) {
  jdouble v[LOOP_WISHES] = {0};
  if ((*env)->GetArrayLength(env, wishes) != LOOP_WISHES) return;
  (*env)->GetDoubleArrayRegion(env, wishes, 0, LOOP_WISHES, v);
  fretty_loop_set((capture *)(intptr_t)h, v);
}
JNI(void, loopLayer)(JNIEnv *env, jclass k, jlong h, jint id, jboolean on, jfloat level) {
  fretty_loop_layer((capture *)(intptr_t)h, id, on, level);
}
JNI(void, loopRemove)(JNIEnv *env, jclass k, jlong h, jint id) {
  fretty_loop_remove((capture *)(intptr_t)h, id);
}
JNI(jintArray, loopInfo)(JNIEnv *env, jclass k, jlong h) {
  jint v[LOOP_INFO];
  fretty_loop_info((capture *)(intptr_t)h, v);
  jintArray out = (*env)->NewIntArray(env, LOOP_INFO);
  if (out) (*env)->SetIntArrayRegion(env, out, 0, LOOP_INFO, v);
  return out;
}
JNI(jfloatArray, loopLayers)(JNIEnv *env, jclass k, jlong h, jint steps) {
  if (steps < 1 || steps > 400) return NULL;
  float *v = malloc(LAYERS * (5 + steps) * sizeof(float));
  if (!v) return NULL;
  int n = fretty_loop_layers((capture *)(intptr_t)h, v, steps);
  jfloatArray out = (*env)->NewFloatArray(env, n);
  if (out) (*env)->SetFloatArrayRegion(env, out, 0, n, v);
  free(v);
  return out;
}
JNI(jfloatArray, loopCurve)(JNIEnv *env, jclass k, jlong h, jint id, jint steps) {
  float v[200];
  if (steps < 2 || steps > 200) return NULL;
  int n = fretty_loop_curve((capture *)(intptr_t)h, id, v, steps) ? steps : 0;
  jfloatArray out = (*env)->NewFloatArray(env, n);
  if (out && n) (*env)->SetFloatArrayRegion(env, out, 0, n, v);
  return out;
}

JNI(jboolean, loopBass)(JNIEnv *env, jclass k, jlong h, jint id, jboolean on) {
  return (jboolean)fretty_loop_bass((capture *)(intptr_t)h, id, on);
}

JNI(jint, giveBack)(JNIEnv *env, jclass k, jint fd, jint iface) {
  return fretty_give_back(fd, iface);
}
#endif
