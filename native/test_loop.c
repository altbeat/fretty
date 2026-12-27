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
static int flowing, ranDry;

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
      else ranDry += flowing, flowing = 0;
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

// A guitar that is struck now and then instead of playing all the time.
static void pluck(long at, double f, double loudness, double decay) {
  pthread_mutex_lock(&mu);
  for (long i = 0; i < 48000 * 4 && at + i < ALL; i++) {
    double t = i / 48000.0;
    guitar[at + i] += loudness * exp(-t / decay) * (t < .001 ? t / .001 : 1) *
                      (sin(2 * M_PI * f * t) + .3 * sin(4 * M_PI * f * t));
  }
  pthread_mutex_unlock(&mu);
}
static double tone(const float *x, long at, long n, double f) {
  double c = 0, s = 0;
  for (long i = 0; i < n; i++) {
    double w = .5 - .5 * cos(2 * M_PI * i / n);
    c += w * x[at + i] * cos(2 * M_PI * f * i / 48000), s += w * x[at + i] * sin(2 * M_PI * f * i / 48000);
  }
  return sqrt(c * c + s * s) * 4 / n;
}
static void quiet(void) {
  pthread_mutex_lock(&mu);
  play();
  memset(guitar + playedN, 0, (ALL - playedN) * 4L);
  pthread_mutex_unlock(&mu);
}
static int st(void) {
  int v[LOOP_INFO];
  fretty_loop_info(C, v);
  return v[0];
}
// the amp's clock against the looper's own numbers
static long shift(void) { return amp_now() - C->l.in; }

static void pedal_like(int z) {
  int v[LOOP_INFO];
  looper *l = &C->l;
  quiet();
  // --- metronome, one bar counted in, one bar long by itself
  //                 top ring metro bpm beats bars loud keep now
  double wish[LOOP_WISHES] = {1, 1, 1, 150, 4, 1, 1, 1, 0, 0};
  fretty_loop_set(C, wish);
  sleep_ms(300);
  fretty_loop_tap(C, 0);
  fretty_loop_info(C, v);
  assert(v[0] == LOOP_COUNT && v[8] == 4);
  // numbers of the looper -> the amp's clock, exact: find the first tick
  sleep_ms(500);
  long guess = l->grid + shift(), first = -1;
  for (long q = guess - 6000; q < guess + 6000 && first < 0; q++)
    if (fabs(loopHeard[q]) > .0008) first = q;
  assert(first > 0);
  long zero = first - l->grid;  // off by the first few quiet frames at most
  assert(labs(zero - (guess - l->grid)) < 48 * 40);
  const long beat = 48000 * 60 / 150, bar = beat * 4;
  assert(l->len == bar);
  long top = l->start + zero;
  pluck(top - 48 * 30, 300, .3, .15);          // 30 ms too early, as people do
  pluck(top + beat * 3 + beat / 2, 500, .25, .8);  // still rings when it ends
  while (amp_now() < top + 2400) sleep_ms(2);
  assert(st() == LOOP_REC);
  pluck(top + bar + 4800, 1500, .3, .2);  // new playing: not part of what rings
  while (amp_now() < top + bar + 4800) sleep_ms(2);
  assert(st() == LOOP_PLAY);  // closed by itself
  while (amp_now() < top + 3 * bar + 4800) sleep_ms(2);
  // ticks, loud on the one, never late
  double one = tone(loopHeard, top - bar + 100, 4800, 587.33), two = tone(loopHeard, top - bar + beat + 100, 4800, 440);
  printf("  ticks: %.3f on the one, %.3f on the two\n", one, two);
  assert(one > two && two > .01);
  // seamless: the early note is heard before the top of the next turns
  double early = tone(loopHeard, top + 2 * bar - 48 * 28, 1200, 300), after = tone(loopHeard, top + 2 * bar + 200, 2400, 300);
  printf("  early note: %.3f before the top, %.3f after\n", early, after);
  assert(early > .02 && after > .1);
  // the last note goes on over the seam and fades instead of being cut
  double end = tone(loopHeard, top + 3 * bar - 2500, 2400, 500), over = tone(loopHeard, top + 2 * bar + 1200, 2400, 500),
         later = tone(loopHeard, top + 2 * bar + 4400, 2400, 500);
  printf("  last note: %.3f at the end, %.3f after the seam, %.3f 0.1 s on\n", end, over, later);
  assert(over > end * .6 && later < over * .75);
  double copied = tone(loopHeard, top + 2 * bar + 5000, 4800, 1500);
  printf("  a new note after the seam leaves %.3f\n", copied);
  assert(copied < .02);
  double jump = 0, usual = 0;
  for (long q = top + 2 * bar - 3000; q < top + 2 * bar + 3000; q++) {
    double d = fabs(loopHeard[q + 1] - 2 * loopHeard[q] + loopHeard[q - 1]);
    if (labs(q - (top + 2 * bar)) < 240) jump = fmax(jump, d);
    else usual = fmax(usual, d);
  }
  printf("  sharpest corner at the seam %.4f, elsewhere %.4f\n", jump, usual);
  assert(jump < usual * 1.5 + .002);

  // --- a layer: waits for the top, takes one turn, ends by itself
  fretty_loop_info(C, v);
  assert(v[10] == 1500 && v[11] == 1 && v[9]);
  while (loop_place(l, l->in) < bar / 2 || loop_place(l, l->in) > bar * 3 / 4) sleep_ms(2);
  fretty_loop_tap(C, 0);
  fretty_loop_info(C, v);
  assert(v[0] == LOOP_WAIT && v[8] > 200 && v[3] == 2);
  long lt = l->dubAt + zero;
  assert((lt - top) % bar == 0);
  pluck(lt - beat, 900, .2, .05);       // before the top: not part of it
  pluck(lt + beat, 900, .3, .1);
  pluck(lt + bar + beat * 2, 900, .3, .1);  // after its one turn: neither
  while (amp_now() < lt + 2400) sleep_ms(2);
  assert(st() == LOOP_DUB);
  while (amp_now() < lt + bar + 2400) sleep_ms(2);
  assert(st() == LOOP_PLAY);
  while (amp_now() < lt + 4 * bar) sleep_ms(2);
  double on = tone(loopHeard, lt + 2 * bar + beat + 200, 4800, 900), off1 = tone(loopHeard, lt + 3 * bar - beat + 200, 4800, 900),
         off2 = tone(loopHeard, lt + 2 * bar + beat * 2 + 9600, 4800, 900);
  printf("  layer: %.3f where it was played, %.3f and %.3f where not\n", on, off1, off2);
  assert(on > .1 && off1 < on / 15 && off2 < on / 15);

  assert(!ranDry || l->slips);  // the clocks were followed all along

  // --- a bass: the same place in time, one octave down
  wish[9] = 1;
  fretty_loop_set(C, wish);
  while (loop_place(l, l->in) < bar / 2) sleep_ms(2);
  fretty_loop_tap(C, 0);
  long bt = l->dubAt + zero;
  pluck(bt + beat, 196, .35, .3);
  while (amp_now() < bt + 3 * bar) sleep_ms(2);
  double down = tone(loopHeard, bt + 2 * bar - bar + beat + 1000, 9600, 98), up = tone(loopHeard, bt + bar + beat + 1000, 9600, 196),
         none = tone(loopHeard, bt + bar + beat * 3 + 4800, 4800, 98);
  printf("  bass: %.3f an octave down, %.3f where it was, %.3f elsewhere\n", down, up, none);
  assert(down > .1 && down > up * 1.3 && none < down / 8);
  fretty_loop_info(C, v);
  int bid = l->v[l->n - 1]->id;
  assert(fretty_loop_bass(C, bid, 0));
  sleep_ms(2 * bar / 48);
  long bturn = bt + (amp_now() - bt) / bar * bar - bar;
  assert(tone(loopHeard, bturn + beat + 1000, 9600, 98) < down / 10);
  assert(tone(loopHeard, bturn + beat + 1000, 9600, 196) > .1);
  fretty_loop_remove(C, bid);
  // and one that was played as a guitar first
  wish[9] = 0;
  fretty_loop_set(C, wish);
  assert(fretty_loop_bass(C, l->v[l->n - 1]->id, 1));
  sleep_ms(2 * bar / 48);
  bturn = lt + (amp_now() - lt) / bar * bar - bar;
  double low9 = tone(loopHeard, bturn + beat + 200, 4800, 450);
  printf("  a finished layer as bass: %.3f\n", low9);
  assert(low9 > .05);
  assert(fretty_loop_bass(C, l->v[l->n - 1]->id, 0));
  sleep_ms(100);

  // --- each layer on its own
  float *pic = malloc(sizeof(float) * LAYERS * 105), curve[64];
  int n = fretty_loop_layers(C, pic, 100);
  assert(n == 210);
  int id = (int)pic[105];
  int most = 0;
  for (int k = 0; k < 100; k++) if (pic[110 + k] > pic[110 + most]) most = k;
  printf("  picture: tallest at %d of 100\n", most);
  assert(most >= 24 && most <= 27);
  assert(fretty_loop_curve(C, id, curve, 64));
  int peak = 0;
  for (int k = 0; k < 64; k++) if (curve[k] > curve[peak]) peak = k;
  double hz = 35 * pow(200, peak / 63.0);
  printf("  curve: highest at %.0f Hz\n", hz);
  assert(hz > 780 && hz < 1040);
  fretty_loop_layer(C, id, 0, 1);
  sleep_ms(2 * bar / 48 + 200);
  long now = amp_now();
  long turn = lt + (now - lt) / bar * bar;
  double muted = tone(loopHeard, turn - bar + beat + 200, 4800, 900);
  assert(muted < on / 15);
  fretty_loop_layer(C, id, 1, 1);
  fretty_loop_remove(C, id);
  fretty_loop_info(C, v);
  assert(v[3] == 1 && v[0] == LOOP_PLAY);
  assert(!fretty_loop_curve(C, id, curve, 64));

  // eight are the most; the ninth touch changes nothing; free ones start at once
  wish[0] = 0;
  fretty_loop_set(C, wish);
  for (int k = 0; k < 7; k++) {
    fretty_loop_tap(C, 0);
    assert(st() == LOOP_DUB);
    sleep_ms(30);
    fretty_loop_tap(C, 0);
    sleep_ms(30);
    assert(st() == LOOP_PLAY);
  }
  fretty_loop_tap(C, 0);
  fretty_loop_info(C, v);
  assert(v[0] == LOOP_PLAY && v[3] == 8 && !v[9]);
  fretty_loop_undo(C);
  fretty_loop_info(C, v);
  assert(v[4] && v[9]);
  fretty_loop_remove(C, (int)pic[0]);
  fretty_loop_stop(C);
  sleep_ms(60);
  fretty_loop_clear(C);
  fretty_loop_info(C, v);
  assert(v[0] == LOOP_EMPTY && v[3] == 0);

  // --- open end with a metronome: a sloppy touch still gives whole bars
  wish[5] = 0;
  wish[3] = 200;
  fretty_loop_set(C, wish);
  fretty_loop_tap(C, 0);
  long b2 = 48000 * 60 / 200 * 4;
  while (l->in < l->start + b2 + 48 * 90) sleep_ms(1);  // 90 ms late
  fretty_loop_tap(C, 0);
  assert(st() == LOOP_PLAY && l->len == b2);
  fretty_loop_clear(C);
  fretty_loop_tap(C, 0);
  while (l->in < l->start + b2 - 48 * 90) sleep_ms(1);  // 90 ms early
  fretty_loop_tap(C, 0);
  assert(st() == LOOP_REC && l->len == b2);
  sleep_ms(200);
  assert(st() == LOOP_PLAY);
  fretty_loop_clear(C);
  // counting in and changing one's mind
  fretty_loop_tap(C, 0);
  assert(st() == LOOP_COUNT);
  fretty_loop_tap(C, 0);
  assert(st() == LOOP_EMPTY);
  wish[2] = 0; wish[8] = 1;
  fretty_loop_set(C, wish);
  long p0 = amp_now();
  sleep_ms(700);
  assert(tone(loopHeard, p0, 28000, 440) > .001);  // listening to the tempo
  wish[8] = 0;
  fretty_loop_set(C, wish);
  free(pic);
}

int main(void) {
  setvbuf(stdout, 0, _IONBF, 0);
  guitar = calloc(ALL, 4);
  loopHeard = calloc(ALL, 4);
  struct { int perMs; double play, rec, leak; } cases[] = {{1, .5, .6, 0}, {8, .9, .35, 0}, {1, .5, .8, 1}};
  for (unsigned z = 0; z < sizeof cases / sizeof *cases; z++) {
    perMs = cases[z].perMs; playLevel = cases[z].play; recLevel = cases[z].rec;
    t0 = owe = 0; slot = playedN = fin = fout = 0; flowing = ranDry = 0;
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
    //                top ring metro bpm beats bars loud keep now
    double plain[LOOP_WISHES] = {0, 0, 0, 120, 4, 0, 1, 1, 0, 0};
    fretty_loop_set(C, plain);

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
    int info[LOOP_INFO];
    fretty_loop_info(C, info);
    assert(info[0] == LOOP_PLAY && info[3] == 2 && !info[4]);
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
    if (cases[z].leak) goto pedal;  // rare enough without a hole on top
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
  pedal:
    fretty_loop_clear(C);
    pedal_like(z);
    fretty_loop_close(C);
    fretty_music_stop(C);
    reading = 0;
    pthread_join(th, 0);
    fretty_stop(C);
  }
  puts("looper all good");
  return 0;
}
