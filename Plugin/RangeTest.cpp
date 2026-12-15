#include <AudioToolbox/AudioToolbox.h>
#include <CoreMIDI/CoreMIDI.h>
#include <algorithm>
#include <cmath>
#include <compare>
#include <cstdio>
#include <cstring>
#include <memory>
#include <vector>
#include "Engine.hpp"

struct Out {int s,a,b,t;auto operator<=>(const Out&)const=default;};
using Outs=std::vector<Out>;
static Outs emitted;
static int failures=0;

static OSStatus receive(void*,const AudioTimeStamp*,UInt32,const MIDIPacketList* l){
 auto& p=l->packet[0];Out o{p.data[0],p.data[1],p.data[2],int(p.timeStamp)};
 // Generated note velocity under gain is not part of the contract: normalize pitches 48/50.
 if((o.s&240)==144&&(o.a==48||o.a==50)&&o.b)o.b=1;
 emitted.push_back(o);return 0;
}
#define CHECK(x) do{if(!(x)){++failures;printf("FAIL line %d: %s\n",__LINE__,#x);}}while(0)
// Order-independent exact match of everything emitted by the last render.
static void expect(int line,Outs want){
 std::ranges::sort(want);auto got=emitted;std::ranges::sort(got);
 if(got==want)return;
 ++failures;printf("FAIL line %d\n",line);
 for(auto& o:want)printf("  want %d %d %d @%d\n",o.s,o.a,o.b,o.t);
 for(auto& o:got)printf("  got  %d %d %d @%d\n",o.s,o.a,o.b,o.t);
}
#define EXPECT(...) expect(__LINE__,__VA_ARGS__)

// rate=1920 at 120 bpm makes one frame exactly one tick.
static void render(Engine& e,int tick,int frames,std::vector<Msg> in={},bool play=true){
 emitted.clear();e.n=0;
 for(auto m:in)e.input[e.n++]=m;
 AudioTimeStamp ts{};ts.mFlags=kAudioTimeStampSampleTimeValid;
 e.run(ts,frames,tick/960.,120,4,4,play,true);
}
static std::unique_ptr<Engine> engine(){
 auto e=std::make_unique<Engine>();e->rate=1920;e->callback={receive,nullptr};return e;
}
static constexpr int note(int pitch,int v,int channel=0){return (channel<<16)|(pitch<<8)|v;}
static constexpr int pedal(int v,int channel=0){return (1<<20)|(channel<<16)|(64<<8)|v;}
static void score(Engine& e,int mode,std::initializer_list<PDNote> notes){
 auto& s=e.session.score;s.first=3;s.last=4;s.count=0;
 for(auto x:notes)s.points[s.count++]=x;
 e.session.mode=mode;
}
// Bars 3..4 of 4/4: ticks [left,right).
static constexpr int left=7680,right=15360;

static void capacity(){
 CHECK(limit==65536);
 auto p=std::make_unique<PDPattern>();
 p->count=65536;CHECK(Engine::validPattern(*p));
 p->count=65537;CHECK(!Engine::validPattern(*p));
}

static void recording(){
 auto e=engine();e->begin(3,4);
 // One block from left-1 through right.
 render(*e,left-1,right-left+2,{
  {0,178,64,11},{0,146,59,80},
  {1,178,64,127},{1,146,60,90},
  {101,178,1,50},{101,178,64,0},
  {right-left,178,64,63},
  {right-left+1,178,64,22},{right-left+1,146,61,80}});
 const PDNote want[]={{0,pedal(127,2)},{0,note(60,90,2)},{100,pedal(0,2)},{right-left-1,pedal(63,2)}};
 auto& r=e->session.capture;
 CHECK(r.count==4);
 for(int i=0;i<std::min(r.count,4);i++){
  CHECK(r.points[i].tick==want[i].tick);
  CHECK(r.points[i].bits==want[i].bits);
 }
 CHECK(!e->arm);
}

static void replacement(){
 auto e=engine();e->gain=-8;
 score(*e,2,{{0,pedal(127)},{0,note(48,70)},{960,note(48,0)},{960,pedal(0)},
             {1920,pedal(100,3)},{right-left-1,note(50,70)}});

 // Left boundary: left-1 is original, left is replaced.
 render(*e,left-1,3,{{0,144,60,90},{0,176,64,33},{1,144,61,90},{1,176,64,44}});
 EXPECT({{144,60,90,0},{176,64,33,0},{176,64,127,1},{144,48,1,1}});

 // Contiguous: off of the outside note passes, off of the replaced note does not; other CCs pass.
 render(*e,left+2,3,{{0,128,60,0},{1,128,61,0},{2,176,1,9}});
 EXPECT({{128,60,0,0},{176,1,9,2}});

 // Jump releases the generated note and pedal, once.
 render(*e,0,3);
 EXPECT({{128,48,0,0},{176,64,0,0}});
 render(*e,3,3,{{0,144,62,90},{1,128,62,0},{2,176,64,44}});
 EXPECT({{144,62,90,0},{128,62,0,1},{176,64,44,2}});

 // Stop releases the generated pedal (score channel bits are sent on channel 0).
 render(*e,left+1920,1);
 EXPECT({{176,64,100,0}});
 render(*e,left+1921,1,{},false);
 EXPECT({{176,64,0,0}});
 render(*e,left+1921,1,{},false);
 EXPECT({});

 // Right boundary: right-1 is replaced, right is original.
 render(*e,right-1,3,{{0,144,63,90},{0,176,64,44},{1,144,65,90},{1,176,64,55}});
 EXPECT({{144,50,1,0},{144,65,90,1},{176,64,55,1}});
 render(*e,right+2,1,{},false);
 EXPECT({{128,50,0,0}});
}

static void crossing(){
 auto e=engine();
 score(*e,2,{{0,note(48,70)},{100,note(48,0)}});
 render(*e,left-1,right-left+4,{{0,176,64,120},{8,176,64,90},{right-left+2,144,60,85},{right-left+3,128,60,0}});
 EXPECT({{176,64,120,0},{176,64,0,1},{144,48,1,1},{128,48,0,101},
         {176,64,90,right-left+1},{144,60,85,right-left+2},{128,60,0,right-left+3}});
}
static void overlay(){
 auto e=engine();e->gain=-8;
 score(*e,1,{{0,note(48,70)},{960,note(48,0)}});
 render(*e,left,3,{{1,144,60,90},{2,176,64,44}});
 EXPECT({{145,48,1,0},{144,60,82,1},{176,64,44,2}});
 render(*e,left+3,958,{{0,128,60,0}});
 EXPECT({{128,60,0,0},{129,48,0,957}});
}

int main(){
 capacity();recording();replacement();crossing();overlay();
 if(failures){printf("%d failure(s)\n",failures);return 1;}
 puts("PASS limit, pedal capture, range replacement, release, overlay");
}
