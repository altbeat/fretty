// ------------------------------------------------------------------------ loop

// A looper pedal. Every sound frame that comes in has a number, and so has
// every frame that goes out. One short test sound at the start tells how many
// frames lie between the two ([lag]); after that every place in the loop, every
// layer and every tick follows from the numbers alone, so nothing drifts.
// "Index" below always means the number of a frame that comes in; what goes
// out as frame o is heard together with index o + lag.
#include <stdlib.h>

#include "fretty_bass.h"

#define HIST 131072  // the last seconds, in and out, a power of two
#define PROBE 2048
#define LAYERS 8
#define BLOCK 512    // one step of the picture of a layer
#define LOOP_ROOM (200LL * 1024 * 1024)  // all layers together, in bytes

enum { LOOP_EMPTY, LOOP_REC, LOOP_PLAY, LOOP_DUB, LOOP_STOP, LOOP_COUNT, LOOP_WAIT };

typedef struct {
  float *d, *peak;
  float *low;       // the same as a bass, when it was wanted
  float lowMix;     // what is heard: 0 guitar, 1 bass
  int bass;
  int64_t room;
  int id, on, undone, dead;
  float gain, level;
} layer;

typedef struct {
  atomic_int open;
  int channels, sampleBytes, rate;
  int64_t in, out;  // frames so far
  double lastIn;    // when the latest came, in ms
  float *hist, *said, *noise;  // noise = all that went out
  layer *v[LAYERS];
  int n, nextId;
  int64_t max, start, len;
  int64_t stopAt;   // where the first recording ends, -1 while unknown
  int state;
  float playGain, volume, match, leak;
  int64_t lag, probeAt;
  float probe[PROBE];
  atomic_int slips;

  // the layer being played in
  layer *dub;
  int64_t dubAt, dubEnd;
  int dubTop;       // from the top of the loop, one turn, early notes included

  // what still rings when a recording ends goes on over the start of the loop
  layer *tail;
  int64_t tailAt;
  float tailGain, fast, slow;
  int tailCut;
  bass octave;      // turns what goes into a layer into its bass
  layer *octaveOf;
  float *preLow;
  float *pre;       // just before the first recording, for notes a bit early

  // wishes
  int asBass, fromTop, ring, metro, wantBeats, wantBars, keepClick, preview;
  double bpm;
  float clickLevel;

  // the metronome
  double beat;      // frames, fixed when a recording starts
  int64_t grid;     // index of its first tick
  int beats, bars;  // of this loop
  int toBeat;       // recorded with the metronome on
  int turnBeats;    // ticks in one turn of the loop
  int clickAge, clickHigh;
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

static int loop_tail_length(const looper *l) { return l->rate * 6 / 5; }
static int loop_pre_length(const looper *l) { return l->rate * 8 / 100; }

// whether the loop itself sounds at an index
static int loop_sounds(const looper *l, int64_t i) {
  switch (l->state) {
    case LOOP_PLAY: case LOOP_DUB: case LOOP_WAIT: return l->len > 0;
    case LOOP_REC: return l->len > 0 && l->stopAt >= 0 && i >= l->stopAt;
  }
  return 0;
}

// -------- the metronome: a soft wooden tock, not a click

static void loop_tick(looper *l, int64_t i) {
  int64_t k = -1;
  int beats = l->beats;
  if (l->state == LOOP_COUNT || l->state == LOOP_REC || l->state == LOOP_EMPTY) {
    if (l->state == LOOP_EMPTY ? !l->preview : !l->metro) return;
    if (l->state == LOOP_REC && loop_sounds(l, i)) goto turning;
    double at = (i - l->grid) / l->beat;
    if (at < -.5) return;
    k = llround(at);
    if (l->grid + llround(k * l->beat) != i) return;
  } else {
  turning:
    if (!l->metro || !l->keepClick || !loop_sounds(l, i) || l->turnBeats < 1) return;
    int64_t p = loop_place(l, i);
    double beat = (double)l->len / l->turnBeats;
    k = llround(p / beat);
    if (k >= l->turnBeats || llround(k * beat) != p) return;
  }
  l->clickAge = 0;
  l->clickHigh = k % beats == 0;
}

static float loop_click(looper *l) {
  if (l->clickAge < 0) return 0;
  const double t = (double)l->clickAge++ / l->rate;
  if (t > .32) {
    l->clickAge = -1;
    return 0;
  }
  const double f = l->clickHigh ? 587.33 : 440;
  const double rise = t < .003 ? .5 - .5 * cos(M_PI * t / .003) : 1;
  // the pitch settles in the first moments, as when wood is struck
  const double turn = 2 * M_PI * f * (t + .0004 * (1 - exp(-t / .008)));
  double v = sin(turn) * exp(-t / .055) + .22 * sin(2 * turn) * exp(-t / .022) +
             .05 * sin(2.76 * turn) * exp(-t / .009);
  return (float)(v * rise * (l->clickHigh ? .34 : .24) * l->clickLevel);
}

// -------- what goes out

static float loop_next(looper *l) {
  const int64_t o = l->out++, i = o + l->lag;
  float v = 0;
  const int sounding = loop_sounds(l, i);
  if (l->len > 0 && (sounding || l->playGain > 0)) {
    l->playGain = glide(l->playGain, sounding, sounding ? 1 / 96.f : 1 / 240.f);
    const int64_t p = loop_place(l, i);
    for (int k = 0; k < l->n; k++) {
      layer *y = l->v[k];
      y->gain = glide(y->gain, y->on && !y->undone && !y->dead ? y->level : 0, 1 / 240.f);
      y->lowMix = glide(y->lowMix, y->bass && y->low, 1 / 480.f);
      v += (y->lowMix > 0 ? y->d[p] * (1 - y->lowMix) + y->low[p] * y->lowMix : y->d[p]) * y->gain;
    }
    v *= l->playGain * l->volume;
  }
  loop_tick(l, i);
  const float tick = loop_click(l);
  l->said[o & (HIST - 1)] = v;
  v *= l->match;
  float a = fabsf(v);
  if (a > .8f) v = copysignf(.8f + .2f * tanhf((a - .8f) / .2f), v);
  v += tick;
  v = v > 1 ? 1 : v < -1 ? -1 : v;
  l->noise[o & (HIST - 1)] = v / l->match;
  if (l->probeAt >= 0 && o >= l->probeAt && o < l->probeAt + PROBE)
    v += l->probe[o - l->probeAt];
  return v;
}

// -------- what comes in

static void loop_add(looper *l, layer *y, int64_t p, float x) {
  y->d[p] += x;
  float a = fabsf(y->d[p]);
  if (a > y->peak[p / BLOCK]) y->peak[p / BLOCK] = a;
  if (y->low) {
    if (l->octaveOf != y) {
      bass_start(&l->octave, l->rate);
      l->octaveOf = y;
    }
    y->low[p] += bass_next(&l->octave, x);
  }
}

// how much of index i belongs to the layer being played in
static float loop_dub_weight(const looper *l, int64_t i) {
  if (i >= l->dubEnd) return 0;
  if (l->dubTop) {
    const int pre = loop_pre_length(l);
    if (i >= l->dubAt) return 1;
    float w = (float)(i - (l->dubAt - pre)) / pre;
    return w <= 0 ? 0 : w * w;
  }
  return i < l->dubAt ? 0 : i - l->dubAt < 240 ? (i - l->dubAt) / 240.f : 1;
}

static void loop_tail_begin(looper *l, layer *y, int64_t at) {
  l->tail = y;
  l->tailAt = at;
  l->tailGain = 1;
  l->tailCut = 0;
}

static void loop_tail(looper *l, int64_t i, float x) {
  const int64_t k = i - l->tailAt;
  // without ringing on, just long enough not to snap
  const int n = l->ring ? loop_tail_length(l) : 240;
  if (k < 0) return;
  if (k >= n) {
    l->tail = NULL;
    return;
  }
  // a newly struck note is not part of what rings
  if (k > 96 && l->fast > 1.5f * l->slow + .0015f) l->tailCut = 1;
  if (l->tailCut) l->tailGain -= 1 / 240.f;
  if (l->tailGain <= 0) {
    l->tail = NULL;
    return;
  }
  float w = 1 - (float)k / n;
  loop_add(l, l->tail, loop_place(l, i), x * w * w * l->tailGain);
}

// Frame k of the first recording. With the metronome what came just before
// leads into it, otherwise the start is softened so that it can't snap.
static void loop_first(looper *l, int64_t k, float x) {
  loop_add(l, l->v[0], k, k < 96 && !l->toBeat ? x * k / 96.f : x);
}

// the first recording is complete: notes that came early go before its end
static void loop_closed(looper *l) {
  layer *y = l->v[0];
  const int pre = loop_pre_length(l);
  if (l->toBeat && l->len > pre * 2)
    for (int k = 0; k < pre; k++) {
      const int64_t p = l->len - pre + k;
      const float w = (float)k / pre;
      y->d[p] += l->pre[k] * w * w;
      if (fabsf(y->d[p]) > y->peak[p / BLOCK]) y->peak[p / BLOCK] = fabsf(y->d[p]);
      if (y->low) y->low[p] += l->preLow[k];
    }
}

// the guitar's next frame; gives back guitar and loop together
static float loop_take(looper *l, float x) {
  const int64_t i = l->in++, o = i - l->lag;
  const int known = o >= 0 && l->out - o < HIST;
  const float with = known ? l->said[o & (HIST - 1)] : 0;
  if (known) x -= l->leak * l->noise[o & (HIST - 1)];
  l->hist[i & (HIST - 1)] = x;
  const float a = fabsf(x);
  l->fast += (a > l->fast ? .02f : .004f) * (a - l->fast);
  l->slow += .0007f * (l->fast - l->slow);

  if (l->state == LOOP_COUNT && i >= l->start) {
    l->state = LOOP_REC;
    const int pre = loop_pre_length(l);
    layer *y = l->v[0];
    if (y->low) {
      bass_start(&l->octave, l->rate);
      l->octaveOf = y;
    }
    for (int k = 0; k < pre; k++) {
      const float w = (float)k / pre;
      l->pre[k] = l->hist[(l->start - pre + k) & (HIST - 1)];
      if (y->low) l->preLow[k] = bass_next(&l->octave, l->pre[k] * w * w);
    }
  }
  if (l->state == LOOP_REC) {
    layer *y = l->v[0];
    const int64_t k = i - l->start;
    if (l->stopAt < 0 && k >= l->max) {  // full: play what is there
      l->len = l->max;
      l->stopAt = i;
      l->turnBeats = 0;
    }
    if (l->stopAt >= 0 && i >= l->stopAt) {
      loop_closed(l);
      loop_tail_begin(l, y, l->stopAt);
      l->state = LOOP_PLAY;
    } else if (k >= 0 && k < l->max) {
      loop_first(l, k, x);
    }
  }
  if (l->dub) {
    if (l->state == LOOP_WAIT && i >= l->dubAt) l->state = LOOP_DUB;
    if (i >= l->dubEnd) {
      loop_tail_begin(l, l->dub, l->dubEnd);
      l->dub = NULL;
      if (l->state == LOOP_DUB) l->state = LOOP_PLAY;
    } else {
      float w = loop_dub_weight(l, i);
      if (w > 0) loop_add(l, l->dub, loop_place(l, i), x * w);
    }
  }
  if (l->tail) loop_tail(l, i, x);
  return x + with;
}

// -------- its layers

static layer *layer_new(int64_t frames, int asBass) {
  layer *y = calloc(1, sizeof *y);
  if (!y) return NULL;
  y->d = calloc((size_t)frames, sizeof(float));
  y->peak = calloc((size_t)(frames / BLOCK + 1), sizeof(float));
  y->room = frames;
  y->on = 1;
  y->level = 1;
  y->bass = asBass;
  y->lowMix = asBass;
  if (asBass) y->low = calloc((size_t)frames, sizeof(float));
  if (y->d && y->peak && (y->low || !asBass)) return y;
  free(y->low);
  free(y->d);
  free(y->peak);
  free(y);
  return NULL;
}

static void layer_free(layer *y) {
  if (!y) return;
  free(y->low);
  free(y->d);
  free(y->peak);
  free(y);
}

static int64_t loop_used(const looper *l, int n) {
  int64_t used = 0;
  for (int k = 0; k < n; k++) used += l->len * (l->v[k]->low ? 2 : 1);
  return used * (int64_t)sizeof(float);
}

static int loop_can_add(const looper *l) {
  int n = l->n;
  if (n && l->v[n - 1]->undone) n--;
  return l->len > 0 && n < LAYERS &&
         loop_used(l, n) + l->len * (l->asBass ? 2 : 1) * (int64_t)sizeof(float) <= LOOP_ROOM;
}

// ticks for one turn, as whole bars at about the wished tempo
static int loop_turn_beats(const looper *l) {
  int bars = (int)llround(l->len / (l->beat * l->beats));
  return (bars < 1 ? 1 : bars) * l->beats;
}

static void loop_free(looper *l) {
  free(l->hist); free(l->said); free(l->noise); free(l->pre); free(l->preLow);
  l->hist = l->said = l->noise = l->pre = l->preLow = NULL;
  for (int k = 0; k < l->n; k++) layer_free(l->v[k]);
  l->n = 0;
  l->dub = l->tail = l->octaveOf = NULL;
}

