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
#define OUT_URBS 12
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

// ------------------------------------------------------------------------ loop

// A looper pedal. Every sound frame that comes in has a number, and so has
// every frame that goes out. One short test sound at the start tells how many
// frames lie between the two ([lag]); after that the place in the loop follows
// from the numbers alone, so layers can not drift apart.
#define HIST 131072  // the last seconds, in and out, a power of two
#define SEAM 480     // 10 ms, blends the end of a loop into its start
#define PROBE 2048

enum { LOOP_EMPTY, LOOP_REC, LOOP_PLAY, LOOP_DUB, LOOP_STOP };

typedef struct {
  atomic_int open;
  int channels, sampleBytes, rate;
  int64_t in, out;  // frames so far
  double lastIn;    // when the latest came, in ms
  float *hist, *said;
  float *base, *layer;  // what is safe, and the latest layer on top
  int64_t max, start, len, stopAt;
  int state, hasLayer, layerOn;
  float layerGain, playGain, dubGain, volume, match, leak;
  int64_t lag, probeAt;
  float probe[PROBE];
  atomic_int slips;
} looper;

static double now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static float glide(float v, float to, float step) {
  return v < to ? (v + step > to ? to : v + step) : (v - step < to ? to : v - step);
}

static int64_t loop_place(const looper *l, int64_t in) {
  int64_t p = (in - l->start) % l->len;
  return p < 0 ? p + l->len : p;
}

// what the loop plays in the next outgoing frame
static float loop_next(looper *l) {
  int64_t o = l->out++;
  float v = 0;
  int sounding = l->state == LOOP_PLAY || l->state == LOOP_DUB;
  if (l->len > 0 && (sounding || l->playGain > 0)) {
    int64_t p = loop_place(l, o + l->lag);
    l->playGain = glide(l->playGain, sounding, 1 / 240.f);
    l->layerGain = glide(l->layerGain, l->layerOn, 1 / 240.f);
    v = (l->base[p] + l->layer[p] * l->layerGain) * l->playGain * l->volume;
  }
  l->said[o & (HIST - 1)] = v;
  v *= l->match;
  float a = fabsf(v);
  if (a > .8f) v = copysignf(.8f + .2f * tanhf((a - .8f) / .2f), v);
  if (l->probeAt >= 0 && o >= l->probeAt && o < l->probeAt + PROBE)
    v += l->probe[o - l->probeAt];
  return v;
}

static void loop_layer(looper *l, int64_t i, float x) {
  l->layer[loop_place(l, i)] += x;
}

static void loop_seam(looper *l, int64_t i, float x) {
  int64_t k = i - l->stopAt;
  float w = (float)k / SEAM;
  l->base[k] = l->base[k] * w + x * (1 - w);
}

// the guitar's next frame; gives back guitar and loop together
static float loop_take(looper *l, float x) {
  int64_t i = l->in++;
  float with = i - l->lag >= 0 && l->out - (i - l->lag) < HIST
                   ? l->said[(i - l->lag) & (HIST - 1)] : 0;
  x -= l->leak * with;
  l->hist[i & (HIST - 1)] = x;
  if (l->state == LOOP_REC || i < l->stopAt) {
    int64_t k = i - l->start;
    if (k >= 0 && k < l->max) l->base[k] = x;
    if (l->state == LOOP_REC && k >= l->max - 1) {  // full: play what is there
      l->len = l->max;
      l->stopAt = i + 1;
      l->state = LOOP_PLAY;
    }
  } else if (l->stopAt >= 0 && i < l->stopAt + SEAM) {
    loop_seam(l, i, x);
  }
  if (l->state == LOOP_DUB || l->dubGain > 0) {
    l->dubGain = glide(l->dubGain, l->state == LOOP_DUB, 1 / 240.f);
    if (l->len > 0) loop_layer(l, i, x * l->dubGain);
  }
  return x + with;
}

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
  double off = m->offsetKnown ? m->inFrames - m->outFrames - m->offset : 0;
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
  m->offsetKnown = 0;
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
      if (c->m.running) {
        music *m = &c->m;
        m->inFrames += (double)(c->in - before) / c->frame;
        if (!m->offsetKnown && m->inFrames > m->rate / 2) {
          m->offset = m->inFrames - m->outFrames;
          m->offsetKnown = 1;
        }
      }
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
  free(c->l.hist); free(c->l.said); free(c->l.base); free(c->l.layer);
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
  if (m->depth < 2 || m->depth > OUT_URBS) m->depth = OUT_URBS;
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
  l->channels = channels;
  l->sampleBytes = sampleBytes;
  l->rate = rate;
  l->max = (int64_t)rate * seconds;
  l->hist = calloc(HIST, sizeof(float));
  l->said = calloc(HIST, sizeof(float));
  l->base = calloc(l->max, sizeof(float));
  l->layer = calloc(l->max, sizeof(float));
  if (!l->hist || !l->said || !l->base || !l->layer) {
    free(l->hist); free(l->said); free(l->base); free(l->layer);
    return 0;
  }
  l->in = l->out = 0;
  l->start = l->len = 0;
  l->stopAt = -1;
  l->state = LOOP_EMPTY;
  l->hasLayer = l->layerOn = 0;
  l->layerGain = l->playGain = l->dubGain = 0;
  l->volume = l->match = 1;
  l->leak = 0;
  l->lag = rate / 20;
  l->probeAt = -1;
  l->slips = 0;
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
  free(l->hist); free(l->said); free(l->base); free(l->layer);
  l->hist = l->said = l->base = l->layer = NULL;
  c->m.depth = OUT_URBS;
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

// The big button. [age] is how long ago it was touched, in ms.
void fretty_loop_tap(capture *c, double age) {
  looper *l = &c->l;
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  double since = now_ms() - l->lastIn;
  if (since > 25) since = 25;
  int64_t i = l->in + (int64_t)((since - age) * l->rate / 1000);
  if (i < l->in - HIST / 2) i = l->in - HIST / 2;
  if (i < 0) i = 0;
  switch (l->state) {
    case LOOP_EMPTY:
      l->start = i;
      l->len = 0;
      l->stopAt = -1;
      l->playGain = l->dubGain = 0;
      for (int64_t k = i; k < l->in; k++) l->base[k - i] = l->hist[k & (HIST - 1)];
      l->state = LOOP_REC;
      break;
    case LOOP_REC:
      if (i - l->start < l->rate * 3 / 10) break;  // a double touch
      l->len = i - l->start;
      l->stopAt = i;
      for (int64_t k = i; k < l->in && k < i + SEAM; k++)
        loop_seam(l, k, l->hist[k & (HIST - 1)]);
      l->state = LOOP_PLAY;
      break;
    case LOOP_PLAY:
      if (l->hasLayer && l->layerOn)
        for (int64_t k = 0; k < l->len; k++) l->base[k] += l->layer[k];
      memset(l->layer, 0, l->len * sizeof(float));
      l->hasLayer = l->layerOn = 1;
      l->layerGain = 1;
      for (int64_t k = i; k < l->in; k++) loop_layer(l, k, l->hist[k & (HIST - 1)]);
      l->dubGain = i < l->in;
      l->state = LOOP_DUB;
      break;
    case LOOP_DUB:
      l->state = LOOP_PLAY;
      break;
    case LOOP_STOP:
      l->start = l->out + l->lag;
      l->stopAt = -1;
      l->state = LOOP_PLAY;
      break;
  }
  pthread_mutex_unlock(&c->lock);
}

void fretty_loop_stop(capture *c) {
  looper *l = &c->l;
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  if (l->state == LOOP_REC) {
    if (l->in - l->start < l->rate * 3 / 10) {
      l->state = LOOP_EMPTY;
      l->len = 0;
    } else {
      l->len = l->in - l->start;
      l->stopAt = l->in;
      l->state = LOOP_STOP;
    }
  } else if (l->state != LOOP_EMPTY) {
    l->state = LOOP_STOP;
  }
  pthread_mutex_unlock(&c->lock);
}

// takes the latest layer away, or brings it back
void fretty_loop_undo(capture *c) {
  looper *l = &c->l;
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  if (l->hasLayer) {
    if (l->state == LOOP_DUB) {
      l->state = LOOP_PLAY;
      l->dubGain = 0;
    }
    l->layerOn = !l->layerOn;
  }
  pthread_mutex_unlock(&c->lock);
}

void fretty_loop_clear(capture *c) {
  looper *l = &c->l;
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  l->state = LOOP_EMPTY;
  l->len = 0;
  l->stopAt = -1;
  l->hasLayer = l->layerOn = 0;
  l->playGain = l->dubGain = 0;
  pthread_mutex_unlock(&c->lock);
}

void fretty_loop_volume(capture *c, float v) {
  if (c->l.open) c->l.volume = v < 0 ? 0 : v > 2 ? 2 : v;
}

// state, place ms, length ms, has a layer, layer on, lag frames, holes
void fretty_loop_info(capture *c, int *v) {
  looper *l = &c->l;
  memset(v, 0, 7 * sizeof *v);
  if (!l->open) return;
  pthread_mutex_lock(&c->lock);
  int64_t at = l->state == LOOP_REC ? l->in - l->start
               : l->state == LOOP_PLAY || l->state == LOOP_DUB ? loop_place(l, l->in) : 0;
  v[0] = l->state;
  v[1] = (int)(at * 1000 / l->rate);
  v[2] = (int)(l->len * 1000 / l->rate);
  v[3] = l->hasLayer;
  v[4] = l->layerOn;
  v[5] = (int)l->lag;
  v[6] = l->slips;
  pthread_mutex_unlock(&c->lock);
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
JNI(jintArray, loopInfo)(JNIEnv *env, jclass k, jlong h) {
  jint v[7];
  fretty_loop_info((capture *)(intptr_t)h, v);
  jintArray out = (*env)->NewIntArray(env, 7);
  if (out) (*env)->SetIntArrayRegion(env, out, 0, 7, v);
  return out;
}

JNI(jint, giveBack)(JNIEnv *env, jclass k, jint fd, jint iface) {
  return fretty_give_back(fd, iface);
}
#endif
