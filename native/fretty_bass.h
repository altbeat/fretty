// A guitar one octave down, made to sound like a bass. Short pieces of the
// sound are played at half speed, each piece starting where it fits the one
// before, so that the tune keeps its pace. Uses only what has been heard, so
// it adds no delay of its own.
#include <math.h>
#include <stdint.h>
#include <string.h>

#define BASS_RING 8192  // a power of two

typedef struct { double b0, b1, b2, a1, a2, x1, x2, y1, y2; } filter;

typedef struct {
  int rate, hop, seek, same;
  int64_t n;
  float in[BASS_RING];
  struct { int64_t from, at; int on; } piece[2];
  int turn;
  float cut, cutStep;  // the piece before a struck note leaves quickly
  float fast, slow;
  int rest;
  filter before, low, floor, after;
} bass;

static void filter_set(filter *f, int rate, double hz, int high) {
  const double w = 2 * M_PI * hz / rate, a = sin(w) / 2 / .7071, c = cos(w), k = 1 + a;
  memset(f, 0, sizeof *f);
  f->b0 = f->b2 = (high ? 1 + c : 1 - c) / 2 / k;
  f->b1 = (high ? -(1 + c) : 1 - c) / k;
  f->a1 = -2 * c / k;
  f->a2 = (1 - a) / k;
}
static double filter_next(filter *f, double x) {
  double y = f->b0 * x + f->b1 * f->x1 + f->b2 * f->x2 - f->a1 * f->y1 - f->a2 * f->y2;
  f->x2 = f->x1; f->x1 = x;
  f->y2 = f->y1; f->y1 = y + 1e-20;
  return y;
}

static void bass_start(bass *b, int rate) {
  memset(b, 0, sizeof *b);
  b->rate = rate;
  b->hop = rate / 40;        // 25 ms
  b->seek = rate / 76;       // one turn of the low E string and a little
  b->same = rate / 100;
  filter_set(&b->before, rate, 2200, 0);
  filter_set(&b->low, rate, 850, 0);
  filter_set(&b->floor, rate, 36, 1);
  filter_set(&b->after, rate, 1500, 0);
}

static float bass_at(const bass *b, int64_t i) {
  return i < 0 ? 0 : b->in[i & (BASS_RING - 1)];
}

// where the next piece should begin, so that it goes on like the last one
static int64_t bass_fit(const bass *b, int64_t now, int64_t was) {
  double best = -1e9;
  int64_t where = now;
  // coarsely first, then the few places around the best one
  for (int q = 0, close = 0; q <= b->seek / 4 + 7; q++) {
    int d = q * 4;
    if (d > b->seek) {
      if (!close) close = (int)(now - where);
      d = close + q - b->seek / 4 - 4;
      if (d < 0) continue;
    }
    double xy = 0, xx = 1e-9;
    for (int k = 1; k <= b->same; k += 6) {
      const double x = bass_at(b, now - d - k);
      xy += x * bass_at(b, was - k);
      xx += x * x;
    }
    xy /= sqrt(xx);
    if (xy > best) best = xy, where = now - d;
  }
  return where;
}

static float bass_next(bass *b, float x) {
  const int64_t t = b->n++;
  b->in[t & (BASS_RING - 1)] = (float)filter_next(&b->before, x);
  const float a = fabsf(x);
  b->fast += (a > b->fast ? .02f : .004f) * (a - b->fast);
  b->slow += .0007f * (b->fast - b->slow);

  int now = b->turn, last = 1 - now;
  const int struck = b->rest <= 0 && b->fast > 1.6f * b->slow + .003f;
  if (b->rest > 0) b->rest--;
  if (!b->piece[now].on || struck || t - b->piece[now].at >= b->hop) {
    const int64_t was = b->piece[now].from + (t - b->piece[now].at) / 2;
    b->turn = last;
    last = now;
    now = b->turn;
    b->piece[now].on = 1;
    b->piece[now].at = t;
    if (struck) {
      b->piece[now].from = t - b->rate / 250;  // from the pick itself
      b->rest = b->rate / 16;
      b->cut = 1;
      b->cutStep = 250.f / b->rate;            // the old note goes in 4 ms
    } else {
      b->piece[now].from = b->piece[last].on ? bass_fit(b, t, was) : t;
      b->cutStep = 0;
      b->cut = 1;
    }
  }
  double y = 0;
  for (int k = 0; k < 2; k++) {
    if (!b->piece[k].on) continue;
    const int64_t age = t - b->piece[k].at;
    if (age >= 2 * b->hop) continue;
    const double at = b->piece[k].from + age / 2.0;
    const int64_t i = (int64_t)floor(at);
    const double part = at - i;
    const double v = bass_at(b, i) * (1 - part) + bass_at(b, i + 1) * part;
    double w = .5 - .5 * cos(M_PI * (age + .5) / b->hop);
    if (b->cutStep > 0) w = k == now ? 1 - b->cut : age < b->hop ? b->cut : w * b->cut;
    y += v * w;
  }
  if (b->cutStep > 0) {
    b->cut -= b->cutStep;
    if (b->cut < 0) b->cut = 0;
  }
  // round, with a few overtones so that a small speaker carries it
  y = filter_next(&b->floor, filter_next(&b->low, y));
  y = tanh(3.2 * y) / 1.9;
  return (float)filter_next(&b->after, y);
}
