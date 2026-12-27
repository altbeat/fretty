// The looper against a pretend amp that behaves like the Mighty Lite: it plays
// what it gets by USB together with the guitar, and sends the guitar back.
#include <assert.h>
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <linux/usbdevice_fs.h>
static int fake_ioctl(int fd, unsigned long req, void *arg);
static int fake_poll(struct pollfd *p, int n, int ms);
#define FR_IOCTL fake_ioctl
#define FR_POLL fake_poll
#include "fretty_usb.c"

#define ALL (1 << 22)
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static struct usbdevfs_urb *q[2][128], *done[256];
static int qn[2], pos[2], dn, perMs = 1, asleep;
static double t0, owe, playLevel, recLevel, leakLevel;
static long slot, playedN;
static float *guitar, *loopHeard;  // by the amp's own clock
static float fifo[1 << 16];
static long fin, fout;
static int flowing;

static double ms(void) { return now_ms(); }

static void drop(int d) {
  done[dn++] = q[d][0];
  for (int i = 0; i < qn[d] - 1; i++) q[d][i] = q[d][i + 1];
  qn[d]--;
  pos[d] = 0;
}

static void play(void) {
  double due = (ms() - t0) * perMs;
  while (slot < due) {
    slot++;
    if (qn[1]) {
      struct usbdevfs_urb *u = q[1][0];
      int k = pos[1];
      uint8_t *b = u->buffer;
      for (int i = 0; i < k; i++) b += u->iso_frame_desc[i].length;
      int n = u->iso_frame_desc[k].length / 8;
      for (int f = 0; f < n; f++) fifo[fin++ & 65535] = ((int32_t *)b)[f * 2] / 2147483648.f;
      if (++pos[1] == u->number_of_packets) drop(1);
    }
    if (!flowing && fin - fout >= 144) flowing = 1;
    struct usbdevfs_urb *u = qn[0] ? q[0][0] : NULL;
    int k = pos[0];
    int32_t *s = u ? (int32_t *)((uint8_t *)u->buffer + k * (u->buffer_length / u->number_of_packets)) : NULL;
    owe += 48.0 / perMs;
    int n = (int)owe;
    owe -= n;
    for (int f = 0; f < n; f++, playedN++) {
      float v = 0;
      if (flowing && fin > fout) v = fifo[fout++ & 65535] * playLevel;
      else flowing = 0;
      if (playedN < ALL) loopHeard[playedN] = v;
      float g = playedN < ALL ? guitar[playedN] : 0;
      if (s) s[f * 2] = s[f * 2 + 1] = (int32_t)((g * recLevel + v * recLevel * leakLevel) * 2147483000.f);
    }
    if (u) {
      u->iso_frame_desc[k].actual_length = n * 8;
      if (++pos[0] == u->number_of_packets) drop(0);
    }
  }
}

static int fake_ioctl(int fd, unsigned long req, void *arg) {
  int ret = 0;
  pthread_mutex_lock(&mu);
  if (req == USBDEVFS_SUBMITURB) {
    struct usbdevfs_urb *u = arg;
    int d = !(u->endpoint & 0x80);
    if (!t0) t0 = ms();
    play();
    q[d][qn[d]++] = u;
  } else if (req == USBDEVFS_DISCARDURB) {
    for (int d = 0; d < 2; d++)
      for (int i = 0; i < qn[d]; i++)
        if (q[d][i] == arg) {
          done[dn++] = q[d][i];
          if (!i) pos[d] = 0;
          for (int j = i; j < qn[d] - 1; j++) q[d][j] = q[d][j + 1];
          qn[d]--;
          break;
        }
  } else if (req == USBDEVFS_REAPURBNDELAY) {
    play();
    if (!dn) {
      errno = EAGAIN;
      ret = -1;
    } else {
      *(struct usbdevfs_urb **)arg = done[0];
      for (int i = 0; i < dn - 1; i++) done[i] = done[i + 1];
      dn--;
    }
  }
  pthread_mutex_unlock(&mu);
  return ret;
}
static int fake_poll(struct pollfd *p, int n, int w) {
  if (asleep) {
    int z = asleep;
    asleep = 0;
    usleep(z * 1000);
  }
  usleep(1500);
  p->revents = POLLOUT;
  return 1;
}

static capture *C;
static atomic_int reading;
static double fileEnergy;
static void *reader(void *x) {
  uint8_t b[16384];
  while (reading) {
    int n = fretty_read(C, b, sizeof b, 100);
    for (int i = 0; i < n / 4; i++) {
      double v = ((int32_t *)b)[i] / 2147483648.0;
      fileEnergy += v * v;
    }
  }
  return 0;
}

static long amp_now(void) {
  pthread_mutex_lock(&mu);
  play();
  long n = playedN;
  pthread_mutex_unlock(&mu);
  return n;
}
static void sleep_ms(int n) { usleep(n * 1000); }

// the best match of what is heard at [at] with the guitar [back] frames before
static long reach = 60;
static void match(long at, long n, long back, double *level, double *db, long *off) {
  double best = -1;
  for (long d = -reach; d <= reach; d++) {
    double xy = 0, xx = 0, yy = 0;
    for (long i = 0; i < n; i += 3) {
      double x = guitar[at + i - back + d], y = loopHeard[at + i];
      xy += x * y; xx += x * x; yy += y * y;
    }
    double r = xy / sqrt(xx * yy + 1e-30);
    if (r > best) {
      best = r;
      *off = d;
      *level = xy / (xx + 1e-30);
      *db = 10 * log10(1 / (1 - r * r + 1e-12));
    }
  }
}
static double loud(const float *x, long at, long n) {
  double e = 0;
  for (long i = 0; i < n; i++) e += x[at + i] * x[at + i];
  return sqrt(e / n);
}

// where in the first loop the sound heard at [u] comes from
static long place_at(long u, long t1, long L) {
  double best = 0;
  long where = -1;
  for (long p = 0; p + 8000 < L; p++) {
    double xy = 0, xx = 0;
    for (long i = 0; i < 8000; i += 16) {
      xy += guitar[t1 + p + i] * loopHeard[u + i];
      xx += guitar[t1 + p + i] * guitar[t1 + p + i];
    }
    if (xy / sqrt(xx) > best) best = xy / sqrt(xx), where = p;
  }
  return where;
}

int main(void) {
  setvbuf(stdout, 0, _IONBF, 0);
  guitar = calloc(ALL, 4);
  loopHeard = calloc(ALL, 4);
  struct { int perMs; double play, rec, leak; } cases[] = {{1, .5, .6, 0}, {8, .9, .35, 0}, {1, .5, .8, 1}};
  for (unsigned z = 0; z < sizeof cases / sizeof *cases; z++) {
    perMs = cases[z].perMs; playLevel = cases[z].play; recLevel = cases[z].rec;
    t0 = owe = 0; slot = playedN = fin = fout = 0; flowing = 0;
    qn[0] = qn[1] = dn = pos[0] = pos[1] = 0; asleep = 0; fileEnergy = 0;
    memset(loopHeard, 0, ALL * 4L);
    uint32_t r = 7;
    float a = 0;
    for (long i = 0; i < ALL; i++) {  // never repeats, so every delay shows
      r ^= r << 13; r ^= r >> 17; r ^= r << 5;
      a += .2f * ((r / 4294967296.f * 2 - 1) - a);
      guitar[i] = i < 48000 * 3 ? .002f * a : .5f * a;
    }
    leakLevel = 1;  // Loopback, for the measuring
    C = fretty_start(3, 0x82, 48 / perMs * 8 + 8, 8, 384000);
    assert(C);
    pthread_t th;
    reading = 1;
    pthread_create(&th, 0, reader, 0);
    sleep_ms(200);
    assert(fretty_loop_open(C, 2, 4, 48000, 60));
    assert(fretty_music_start(C, 1, 48 / perMs * 8 + 8, 2, 4, 1, 1, 48000));
    float back = fretty_loop_probe(C, 1);
    leakLevel = cases[z].leak;
    sleep_ms(100);
    float leak = fretty_loop_probe(C, 0);
    printf("%d/ms: lag %.1f ms, comes back at %.3f, leaks %.3f\n", perMs, C->l.lag / 48.0, back, leak);
    assert(fabs(back - playLevel * recLevel) < .02);
    assert(cases[z].leak ? C->l.leak > .5 : C->l.leak == 0);
    while (amp_now() < 48000 * 3 + 4800) sleep_ms(5);

    long t1 = amp_now();
    fretty_loop_tap(C, 0);
    sleep_ms(1000);
    fretty_loop_tap(C, 0);
    long t2 = amp_now();
    long L = C->l.len;
    printf("  loop %ld frames, touched for %ld\n", L, t2 - t1);
    assert(labs(L - (t2 - t1)) < 48 * 8);
    sleep_ms(900);
    double lv, db;
    long off, at = t2 + 4800;
    match(at, 24000, L, &lv, &db, &off);
    printf("  repeat: %ld frames off, level %.2f of the guitar, %.0f dB clean\n", off, lv, db);
    assert(off == 0 && fabs(lv - 1) < .06 && db > 28);
    long first = t2;
    while (first < t2 + 9600 && fabs(loopHeard[first]) < 1e-3) first++;
    printf("  first repeat starts %.0f ms after the touch\n", (first - t2) / 48.0);
    assert(first - t2 < 48 * 90);

    // two turns of layering; everything heard is known, so it can be summed
    long d1 = amp_now();
    fretty_loop_tap(C, 0);
    sleep_ms((int)(L / 48) * 2 + 300);  // two turns and a bit
    long d2 = amp_now();
    fretty_loop_tap(C, 0);
    sleep_ms(1300);
    int info[7];
    fretty_loop_info(C, info);
    assert(info[0] == LOOP_PLAY && info[3] && info[4]);
    long w = d2 + 9600, n = 12000;
    double e = 0, ref = 0;
    // heard = first loop + every pass of the layer, whole loops ago
    double *A = calloc(n, sizeof(double));
    for (long i = 0; i < n; i++) {
      for (long b2 = L; b2 <= w + i; b2 += L) {
        long src = w + i - b2;
        int inFirst = src >= t1 + 2400 && src < t2 - 2400, inDub = src >= d1 + 2400 && src < d2 - 2400;
        if (inFirst || inDub) A[i] += guitar[src];
        if (src < t1) break;
      }
      e += (loopHeard[w + i] - A[i]) * (loopHeard[w + i] - A[i]);
      ref += A[i] * A[i];
    }
    free(A);
    printf("  layers: %.0f dB from the exact sum\n", 10 * log10(e / ref));
    assert(e / ref < .02);

    double both = loud(loopHeard, amp_now() - 24000, 20000);
    fretty_loop_undo(C);
    sleep_ms(700);
    double one = loud(loopHeard, amp_now() - 24000, 20000);
    long u = amp_now() - 15000;  // a piece that does not cross the seam
    while ((u - t1) % L > L - 14000 || (u - t1) % L < 2000) u -= 500;
    match(u, 10000, ((u - t1) / L) * L, &lv, &db, &off);
    printf("  undo: %.3f to %.3f, %ld off, %.0f dB clean\n", both, one, off, db);
    assert(one < both * .8 && off == 0 && db > 25);
    fretty_loop_undo(C);
    sleep_ms(700);
    assert(loud(loopHeard, amp_now() - 24000, 20000) > one * 1.2);

    double before = fileEnergy;
    int64_t startAtStop = C->l.start;
    fretty_loop_stop(C);
    sleep_ms(400);
    assert(fileEnergy > before);
    assert(loud(loopHeard, amp_now() - 9600, 9000) < 1e-6);
    fretty_loop_tap(C, 0);
    sleep_ms(400);
    assert(loud(loopHeard, amp_now() - 9600, 9000) > .05);

    // the phone is held up for longer than the store lasts
    fretty_loop_undo(C);
    sleep_ms(700);
    long t0first = t1;
    t1 += C->l.start - startAtStop;  // it began again at another moment
    long u0 = amp_now() - 15000;
    while ((u0 - t1) % L > L - 14000 || (u0 - t1) % L < 2000) u0 -= 500;
    assert(C->l.slips == 0);
    asleep = 90;
    sleep_ms(1500);
    u = amp_now() - 15000;
    while ((u - t1) % L > L - 14000 || (u - t1) % L < 2000) u -= 500;
    long placeNow = place_at(u, t0first, L), before2 = place_at(u0, t0first, L);
    long wrong = (placeNow - before2 - (u - u0)) % L;
    if (wrong > L / 2) wrong -= L;
    if (wrong < -L / 2) wrong += L;
    printf("  a hole of 90 ms: noticed %d, %.1f ms off after it\n", C->l.slips, wrong / 48.0);
    assert(C->l.slips == 1 && labs(wrong) < 48 * 12);

    fretty_loop_stop(C);
    sleep_ms(100);
    fretty_loop_clear(C);
    fretty_loop_info(C, info);
    assert(info[0] == LOOP_EMPTY && info[2] == 0);
    fretty_loop_tap(C, 0);
    sleep_ms(80);
    fretty_loop_tap(C, 0);  // a double touch must not end it
    fretty_loop_info(C, info);
    assert(info[0] == LOOP_REC);
    sleep_ms(500);
    fretty_loop_stop(C);
    fretty_loop_info(C, info);
    assert(info[0] == LOOP_STOP && info[2] > 450 && info[2] < 700);
    fretty_loop_close(C);
    fretty_music_stop(C);
    reading = 0;
    pthread_join(th, 0);
    fretty_stop(C);
  }
  puts("looper all good");
  return 0;
}
