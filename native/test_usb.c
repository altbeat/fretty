// A pretend USB port: full speed, one packet a millisecond, 48 kHz stereo.
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>
#include <linux/usbdevice_fs.h>
static int fake_ioctl(int fd, unsigned long req, void *arg);
static int fake_poll(struct pollfd *p, int n, int ms);
#define FR_IOCTL fake_ioctl
#define FR_POLL fake_poll
#include "fretty_usb.c"
#include <assert.h>

static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static struct usbdevfs_urb *q[256];
static int qn, cancelled[256], unplugged, badEvery, connects;
static uint32_t counter; static long pkt; static double t0;
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
static long done_ms; // packets already delivered

static int fake_ioctl(int fd, unsigned long req, void *arg) {
  int ret = 0; pthread_mutex_lock(&mu);
  if (req == USBDEVFS_IOCTL) connects++;
  else if (req == USBDEVFS_SUBMITURB) {
    if (unplugged) { errno = ENODEV; ret = -1; }
    else { if (!qn && !pkt) t0 = now(); cancelled[qn] = 0; q[qn++] = arg; }
  } else if (req == USBDEVFS_DISCARDURB) {
    for (int i = 0; i < qn; i++) if (q[i] == arg) cancelled[i] = 1;
  } else if (req == USBDEVFS_REAPURBNDELAY) {
    int pick = -1;
    for (int i = 0; i < qn; i++) if (cancelled[i]) { pick = i; break; }
    if (pick < 0 && qn && unplugged) { pick = 0; q[0]->status = -ESHUTDOWN; }
    else if (pick < 0 && qn && now() - t0 >= (done_ms + PACKETS)) {
      struct usbdevfs_urb *u = q[0]; pick = 0; done_ms += PACKETS;
      for (int k = 0; k < PACKETS; k++) {
        pkt++;
        int frames = 48; uint32_t *s = (uint32_t *)((uint8_t *)u->buffer + k * (u->buffer_length / PACKETS));
        if (badEvery && pkt % badEvery == 0) { u->iso_frame_desc[k].status = -EPROTO; counter += frames; continue; }
        for (int f = 0; f < frames; f++) s[f] = ++counter;
        u->iso_frame_desc[k].actual_length = frames * 4;
      }
    }
    if (pick < 0) { errno = unplugged ? ENODEV : EAGAIN; ret = -1; }
    else { *(struct usbdevfs_urb **)arg = q[pick];
      for (int i = pick; i < qn - 1; i++) { q[i] = q[i+1]; cancelled[i] = cancelled[i+1]; } qn--; }
  }
  pthread_mutex_unlock(&mu); return ret;
}
static int fake_poll(struct pollfd *p, int n, int ms) { usleep(3000); p->revents = unplugged ? POLLHUP|POLLERR : POLLOUT; return 1; }
static void reset(void){qn=0;unplugged=badEvery=0;counter=0;pkt=done_ms=0;}

static const uint8_t uac1[] = {
 18,1,0,2,0,0,0,64,1,2,3,4,0,1,1,2,3,1,
 9,2,0,0,3,1,0,0x80,50,
 9,4,0,0,0,1,1,0,0, 9,0x24,1,0,1,30,0,1,1,
 9,4,1,0,0,1,2,0,0, 9,4,1,1,1,1,2,0,0,  7,0x24,1,1,1,1,0, 11,0x24,2,1,2,2,16,1,0x80,0xbb,0, 9,5,0x01,9,0xc8,0,1,0,0, 7,0x25,1,1,0,0,0,
 9,4,2,0,0,1,2,0,0, 9,4,2,1,1,1,2,0,0,  7,0x24,1,3,1,1,0, 14,0x24,2,1,2,2,16,2,0x44,0xac,0,0x80,0xbb,0, 9,5,0x82,5,0xc8,0,1,0,0, 7,0x25,1,1,0,0,0,
 9,4,2,2,1,1,2,0,0,  7,0x24,1,3,1,1,0, 14,0x24,2,1,2,3,24,2,0x44,0xac,0,0x80,0xbb,0, 9,5,0x82,5,0x26,1,1,0,0, 7,0x25,1,1,0,0,0,
};
static const uint8_t uac2[] = {
 18,1,0,2,0xef,2,1,64,1,2,3,4,0,1,1,2,3,1,
 9,2,0,0,3,1,0,0x80,50, 8,0x0b,0,3,1,0,0x20,0,
 9,4,0,0,0,1,1,0x20,0, 9,0x24,1,0,2,8,60,0,0, 8,0x24,0x0a,0x29,1,7,0,0, 8,0x24,0x0b,0x28,1,0x29,3,0,
 17,0x24,2,1,1,2,0,0x28,2,3,0,0,0,0,0,0,0, 12,0x24,3,22,1,1,0,2,0x28,0,0,0,
 9,4,1,0,0,1,2,0x20,0, 9,4,1,1,2,1,2,0x20,0, 16,0x24,1,1,0,1,1,0,0,0,2,3,0,0,0,0, 6,0x24,2,1,4,24, 7,5,0x01,5,0x88,1,1, 8,0x25,1,0,0,0,0,0, 7,5,0x81,0x11,4,0,4,
 9,4,2,0,0,1,2,0x20,0, 9,4,2,1,1,1,2,0x20,0, 16,0x24,1,22,0,1,1,0,0,0,2,3,0,0,0,0, 6,0x24,2,1,4,24, 7,5,0x82,0x25,0x88,0x09,1, 8,0x25,1,0,0,0,0,0,
};
int main(void) {
  usb_format f;
  assert(fretty_find_format(uac1, sizeof uac1, &f));
  printf("uac1 if%d alt%d ep%x pkt%d ch%d %dbyte %dbit %d set%d\n", f.iface,f.alt,f.endpoint,f.packetSize,f.channels,f.sampleBytes,f.bits,f.rate,f.rateSettable);
  assert(f.iface==2&&f.alt==2&&f.endpoint==0x82&&f.packetSize==0x126&&f.bits==24&&f.rate==48000&&f.uac==1&&f.rateSettable);
  assert(fretty_find_format(uac2, sizeof uac2, &f));
  printf("uac2 if%d alt%d ep%x pkt%d ch%d %dbyte %dbit clock%x\n", f.iface,f.alt,f.endpoint,f.packetSize,f.channels,f.sampleBytes,f.bits,f.clock);
  assert(f.iface==2&&f.alt==1&&f.endpoint==0x82&&f.packetSize==0x188*2&&f.clock==0x29&&f.controlIface==0&&f.uac==2);
  assert(fretty_find_playback(uac1, sizeof uac1, &f) && f.endpoint == 0x01 && f.iface == 1 && f.bits == 16);
  assert(fretty_find_playback(uac2, sizeof uac2, &f) && f.endpoint == 0x01 && f.iface == 1 && f.clock == 0x29);
  // nonsense and cut-off data must never read outside
  for (unsigned s = 0; s < 200000; s++) { uint8_t b[sizeof uac2]; memcpy(b, s&1?uac2:uac1, s&1?sizeof uac2:(sizeof uac1<sizeof b?sizeof uac1:sizeof b)); srand(s);
    for (int k=0;k<4;k++) b[rand()%sizeof b]=rand(); int n=rand()%(sizeof b+1); uint8_t*h=malloc(n?n:1); memcpy(h,b,n); fretty_find_format(h,n,&f); fretty_find_playback(h,n,&f); free(h);}  

  uint8_t buf[16384]; uint32_t want = 0; long frames = 0, jumps = 0;
  reset(); capture *c = fretty_start(3, 0x82, 200, 4, 192000); assert(c);
  double a = now(); while (now() - a < 1500) { int n = fretty_read(c, buf, sizeof buf, 200); assert(n >= 0);
    for (int i = 0; i < n/4; i++) { uint32_t v = ((uint32_t*)buf)[i]; if (v != ++want) { jumps++; want = v; } frames++; } }
  printf("clean: %ld frames in 1.5 s, %ld jumps\n", frames, jumps); assert(!jumps && frames > 65000 && frames < 73000);
  // the reader stalls for two seconds, as when storage is busy
  usleep(2000000); a = now(); while (now() - a < 600) { int n = fretty_read(c, buf, sizeof buf, 200); for (int i = 0; i < n/4; i++) { uint32_t v = ((uint32_t*)buf)[i]; if (v != ++want) { jumps++; want = v; } } }
  printf("after a 2 s stall: %ld jumps\n", jumps); assert(!jumps); fretty_stop(c); assert(qn == 0);

  reset(); badEvery = 50; c = fretty_start(3, 0x82, 200, 4, 192000); frames = 0; long zero = 0, wrong = 0; want = 0; a = now();
  while (now() - a < 1000) { int n = fretty_read(c, buf, sizeof buf, 200); for (int i = 0; i < n/4; i++) { uint32_t v = ((uint32_t*)buf)[i]; ++want; if (!v) zero++; else if (v != want) wrong++; frames++; } }
  printf("bad packets: %ld silent, %ld out of place of %ld\n", zero, wrong, frames); assert(zero > 0 && !wrong); fretty_stop(c);

  reset(); c = fretty_start(3, 0x82, 200, 4, 192000); usleep(300000); unplugged = 1; long got = 0; int n; a = now();
  while ((n = fretty_read(c, buf, sizeof buf, 300)) >= 0) { got += n; assert(now() - a < 3000); }
  printf("unplugged: %ld bytes kept, noticed after %.0f ms\n", got, now() - a); assert(got > 30000); fretty_stop(c);
  reset(); unplugged = 1; c = fretty_start(3, 0x82, 200, 4, 192000); a = now(); while (fretty_read(c, buf, sizeof buf, 100) >= 0) assert(now()-a<2000); fretty_stop(c);
  for (int i = 0; i < 40; i++) { reset(); c = fretty_start(3, 0x82, 200, 4, 192000); usleep(rand()%20000); fretty_stop(c); assert(qn == 0); }
  assert(fretty_give_back(3, 1) == 0 && connects == 1);
  puts("all good"); return 0;
}
