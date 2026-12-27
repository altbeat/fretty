// An amp that plays what it gets by USB and sends it back with the guitar, as
// the Mighty Lite does on Loopback. Its clock and the phone's differ a little.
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
#include <assert.h>
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static struct usbdevfs_urb *q[2][128]; static int qn[2], cancel[2][128];
static int slotsPerMs = 1, wrongSize, starved, outSeen;
static double t0, clockError = 1.0, owe; static long slot;   // slots already played
static float heard[1 << 20][2]; static long heardN, sentN; static int phoneBytes = 4;
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
static struct usbdevfs_urb *done[256]; static int dn; static int pos[2];
static void drop(int d){ done[dn++]=q[d][0]; for(int i=0;i<qn[d]-1;i++){q[d][i]=q[d][i+1];cancel[d][i]=cancel[d][i+1];} qn[d]--; pos[d]=0; }
static void play(void){ // advance the pretend port to the present
  double due=(now()-t0)*slotsPerMs*clockError;
  while(slot<due){ slot++;
    if(qn[1]){ struct usbdevfs_urb*u=q[1][0]; int k=pos[1]; uint8_t*b=u->buffer; for(int i=0;i<k;i++)b+=u->iso_frame_desc[i].length;
      int n=u->iso_frame_desc[k].length/(2*phoneBytes); outSeen=1; int want=48/slotsPerMs; if(n<want-1||n>want+1)wrongSize++;
      for(int f=0;f<n;f++)for(int c=0;c<2;c++){int32_t v=0;for(int x=0;x<phoneBytes;x++)v|=(int32_t)((uint32_t)*b++<<(8*(4-phoneBytes+x)));if(heardN+f<(1<<20))heard[heardN+f][c]=v/2147483648.f;}
      heardN+=n; if(++pos[1]==u->number_of_packets)drop(1); } else if(outSeen)starved++;
    if(qn[0]){ struct usbdevfs_urb*u=q[0][0]; int k=pos[0]; int32_t*s=(int32_t*)((uint8_t*)u->buffer+k*(u->buffer_length/u->number_of_packets));
      owe+=48.0/slotsPerMs; int n=(int)owe; owe-=n;
      for(int f=0;f<n;f++,sentN++)for(int c=0;c<2;c++){ // the guitar is a quiet constant, the music comes from what was heard
        long m=heardN-n+f; s[f*2+c]=(int32_t)((qn[1]&&m>=0&&m<(1<<20)?heard[m][c]:0)*2147483000.f); }
      u->iso_frame_desc[k].actual_length=n*8; if(++pos[0]==u->number_of_packets)drop(0); } } }
static int fake_ioctl(int fd,unsigned long req,void*arg){int ret=0;pthread_mutex_lock(&mu);
  if(req==USBDEVFS_SUBMITURB){struct usbdevfs_urb*u=arg;int d=!(u->endpoint&0x80);if(!t0)t0=now();play();cancel[d][qn[d]]=0;q[d][qn[d]++]=u;}
  else if(req==USBDEVFS_DISCARDURB){for(int d=0;d<2;d++)for(int i=0;i<qn[d];i++)if(q[d][i]==arg){done[dn++]=q[d][i];if(!i)pos[d]=0;for(int j=i;j<qn[d]-1;j++)q[d][j]=q[d][j+1];qn[d]--;break;}}
  else if(req==USBDEVFS_REAPURBNDELAY){play();if(!dn){errno=EAGAIN;ret=-1;}else{*(struct usbdevfs_urb**)arg=done[0];for(int i=0;i<dn-1;i++)done[i]=done[i+1];dn--;}}
  pthread_mutex_unlock(&mu);return ret;}
static int fake_poll(struct pollfd*p,int n,int ms){usleep(2000);p->revents=POLLOUT;return 1;}
static capture*C; static atomic_int feeding; static double phoneClock=1.0;
static void*phone(void*x){int16_t b[960];long n=0;double a=now();while(feeding){ // 10 ms at a time, unevenly
    for(int i=0;i<480;i++,n++){double t=n/48000.0;b[i*2]=(int16_t)(9000*sin(2*M_PI*441*t));b[i*2+1]=(int16_t)(9000*sin(2*M_PI*3000*t));}
    double due=a+n/48.0/phoneClock+(rand()%9);double w=due-now();if(w>0)usleep((int)(w*1000));fretty_music_write(C,b,480,.5f);}return 0;}
static double purity(int ch,long from,long n,double freq,double*level){ // energy that is not the note, against the note
  double sr=0,si=0,e=0;/* fit in short pieces, since the clocks drift */double bad=0;long piece=480;/* a rate that drifts by a hair is fine, noise is not */
  for(long s=from;s+piece<=from+n;s+=piece){double a[3]={0},g[3][3]={{0}};for(long i=0;i<piece;i++){double w=2*M_PI*freq*(s+i)/48000,v=heard[s+i][ch],x[2]={sin(w),cos(w)};a[0]+=v*x[0];a[1]+=v*x[1];g[0][0]+=x[0]*x[0];g[0][1]+=x[0]*x[1];g[1][1]+=x[1]*x[1];}
    double det=g[0][0]*g[1][1]-g[0][1]*g[0][1],p=(a[0]*g[1][1]-a[1]*g[0][1])/det,r=(a[1]*g[0][0]-a[0]*g[0][1])/det;
    for(long i=0;i<piece;i++){double w=2*M_PI*freq*(s+i)/48000,v=heard[s+i][ch],m=p*sin(w)+r*cos(w);bad+=(v-m)*(v-m);e+=m*m;}}
  *level=sqrt(2*e/n);(void)sr;(void)si;return 10*log10(e/bad);}
int main(void){setvbuf(stdout,0,_IONBF,0);
  struct{int perMs,bytes;double amp,ph;}cases[]={{1,4,1,1},{1,3,1.0002,.9999},{8,4,.9998,1.0002},{1,2,1,1}};
  for(unsigned k=0;k<sizeof cases/sizeof*cases;k++){
    slotsPerMs=cases[k].perMs;phoneBytes=cases[k].bytes;clockError=cases[k].amp;phoneClock=cases[k].ph;
    t0=owe=0;slot=heardN=sentN=0;qn[0]=qn[1]=dn=pos[0]=pos[1]=0;wrongSize=starved=outSeen=0;memset(heard,0,sizeof heard);
    C=fretty_start(3,0x82,48/slotsPerMs*8+8,8,384000);assert(C);
    int iv=slotsPerMs==8?1:1;assert(fretty_music_start(C,1,48/slotsPerMs*2*phoneBytes+2*phoneBytes,2,phoneBytes,iv,iv,48000));
    pthread_t th;feeding=1;pthread_create(&th,0,phone,0);
    double a=now();uint8_t buf[16384];long got=0;double loud=0;while(now()-a<9000){int n=fretty_read(C,buf,sizeof buf,100);assert(n>=0);got+=n/8;for(int i=0;i<n/4;i++){double v=fabs(((int32_t*)buf)[i]/2147483648.0);if(v>loud)loud=v;}}
    long gaps=C->m.gaps;int hungry=starved,odd=wrongSize;double l1,l2,p1=purity(0,48000,48000*7,441,&l1),p2=purity(1,48000,48000*7,3000,&l2);
    feeding=0;pthread_join(th,0);fretty_music_stop(C);int still=C->m.running;long after=heardN;for(int i=0;i<20;i++)fretty_read(C,buf,sizeof buf,50);
    printf("%d packets/ms, %d byte, clocks %+.0f/%+.0f ppm: low %.0f dB high %.0f dB clean, level %.3f %.3f, back %.3f, gaps %ld, odd packets %d, starved %d, store %.0f\n",slotsPerMs,phoneBytes,(clockError-1)*1e6,(phoneClock-1)*1e6,p1,p2,l1,l2,loud,gaps,odd,hungry,(double)C->m.in-C->m.at);
    assert(!still&&heardN-after<400);assert(p1>50&&p2>45&&gaps==0&&odd==0&&hungry<20*slotsPerMs);assert(l1>.13&&l1<.142&&l2>.125);assert(loud>.12);
    assert(fretty_music_start(C,1,48/slotsPerMs*2*phoneBytes+2*phoneBytes,2,phoneBytes,iv,iv,48000));usleep(50000);fretty_stop(C);assert(!qn[0]&&!qn[1]);
  }
  puts("music all good");return 0;}
