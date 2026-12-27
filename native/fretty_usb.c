// Reads the sound a USB audio device sends, straight from the USB port.
//
// Android's own recording is shared between apps: when the camera starts to
// film with sound, every other recording app is given silence. Talking to the
// USB port directly stays outside of that, and there is no path from here to
// the phone's microphone.
#include <errno.h>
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

// Picks the best recording format in the raw descriptors. Returns 1 if found.
int fretty_find_format(const uint8_t *d, int len, usb_format *best) {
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
      // sound towards the phone: isochronous, in, and not a feedback pipe
      if ((p[2] & 0x80) && (p[3] & 3) == 1 && ((p[3] >> 4) & 3) != 1 && pcm &&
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
} capture;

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
      put(c, (uint8_t *)u->buffer + k * c->packetSize, n);
    } else {
      // keep the timing right with a moment of silence
      c->badPackets++;
      put(c, NULL, c->lastGood);
    }
  }
}

// one finished block, or a negative error
static int reap(capture *c) {
  struct usbdevfs_urb *u = NULL;
  if (FR_IOCTL(c->fd, USBDEVFS_REAPURBNDELAY, &u) < 0) return -errno;
  int i = (int)(intptr_t)u->usercontext;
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
    while (!c->stop && (r = reap(c)) >= 0) {
      struct usbdevfs_urb *u = c->urb[r];
      if (u->status == -ENODEV || u->status == -ESHUTDOWN) {
        c->dead = 1;
        break;
      }
      take(c, u);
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
  for (int tries = 0; c->inflight > 0 && tries < 50; tries++) {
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
  int ok = c->ring != NULL;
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
  pthread_mutex_destroy(&c->lock);
  pthread_cond_destroy(&c->more);
  free(c->ring);
  free(c);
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

JNI(jintArray, findFormat)(JNIEnv *env, jclass k, jbyteArray raw) {
  jsize len = (*env)->GetArrayLength(env, raw);
  jbyte *d = (*env)->GetByteArrayElements(env, raw, NULL);
  usb_format f;
  int ok = d && fretty_find_format((const uint8_t *)d, len, &f);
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

JNI(jint, giveBack)(JNIEnv *env, jclass k, jint fd, jint iface) {
  return fretty_give_back(fd, iface);
}
#endif
