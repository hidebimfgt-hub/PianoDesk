#pragma once
#include <mutex>
static constexpr int limit=16384;
static constexpr int tickRate=960;
struct PDNote {int tick,bits;};
struct PDPattern {int first=1,last=8,span=3840,bpm=120000,num=4,den=4,count=0,division=1;PDNote points[limit]{};};
struct Session {PDPattern capture,score;int mode=0;};
struct Msg {UInt32 offset; UInt8 s,a,b;};
struct Engine {
 Session session;
 std::mutex gate;
 bool arm=false,started=false,refresh=false,overflow=false,wrongMeter=false;
 int active[128]{}, muted[16][128]{},head=0,priorMode=0;
 double past=-1,beatNow=0,rate=44100;
 bool rolling=false,clockOK=false;
 int table[1392]{};
 Msg input[4096];unsigned n=0;
 AUMIDIOutputCallbackStruct callback{};
 const AudioTimeStamp* stamp=nullptr;
 int gain=0,mix=0,style=0;
 int velocity(int v,int pitch,double beat){return touch(v,pitch,beat,gain,mix,style);}
 int touch(int v,int pitch,double beat,int gain,int mix,int style)const{
   int slot=int(std::llround(std::max(0.,beat)*4))%16;
   int target=table[std::clamp(style,0,2)*464+slot*29+std::clamp((pitch-23)/3,0,28)];
   return std::clamp(v+gain+int(std::round((target>0 ? target-v:0)*std::clamp(mix,0,100)/100.0)),1,127);
 }
 void send(int offset,int s,int a,int b){
   if(!callback.midiOutputCallback)return;
   MIDIPacketList list{};
   list.numPackets=1;auto& p=list.packet[0];p.timeStamp=offset;
   p.length=s>=248||s==246?1:((s&224)==192||s==241||s==243?2:3);
   p.data[0]=s;p.data[1]=a;p.data[2]=b;
   callback.midiOutputCallback(callback.userData,stamp,0,&list);
 }
 void release(int offset=0){
   for(int i=0;i<128;i++)if(active[i]){
    send(offset,active[i],i,0);active[i]=0;
   }
 }
 void forward(Msg m,bool replace,double beat){
   int cmd=m.s&240,channel=m.s&15;
   if(cmd==144 && m.b){
     if(replace){muted[channel][m.a]++;return;}
     m.b=velocity(m.b,m.a,beat);
   }else if(cmd==128||cmd==144){
     if(muted[channel][m.a]>0){muted[channel][m.a]--;return;}
   }else if(cmd==176 && (m.a==123||m.a==120))memset(muted[channel],0,sizeof(muted[channel]));
   send(m.offset,m.s,m.a,m.b);
 }
 // Called only in the audio callback. Never wait for the UI, allocate, or run inference.
 void run(const AudioTimeStamp& ts,UInt32 frames,double beat,double bpm,int num,int den,bool play,bool valid){
   if(den<1||den>128||num<1||num>32||!(bpm>=4&&bpm<1000)||!std::isfinite(beat)){
     valid=false;num=den=4;bpm=120;beat=0;
   }
   stamp=&ts;
   std::unique_lock lock(gate,std::try_to_lock);
   if(!lock){
    release();past=-1;
    for(unsigned j=0;j<n;j++)forward(input[j],false,beat);
    n=0;return;
   }
   auto& rec=session.capture;auto& score=session.score;
   int span=3840*num/den;
   rolling=play;clockOK=valid;beatNow=beat;
   double start=beat*tickRate,step=bpm*tickRate/(60*rate),stop=start+frames*step;
   bool playing=valid&&play;
   bool jump=past<0||std::abs(past-start)>std::max(2.,step*frames*0.05);
   if(arm && playing && !started){
     rec.num=num;rec.den=den;rec.span=span;rec.bpm=std::clamp(int(bpm*1000),4000,999000);
   }
   int low=(rec.first-1)*rec.span,hi=rec.last*rec.span;
   if(arm&&playing){
     if(started && rec.span!=span){arm=false;wrongMeter=true;}
     if(started && start<past-2)arm=false;
     if(stop>low&&start<hi)started=true;
   }
   int mode=playing && score.count && span==score.span ? session.mode:0;
   int left=(score.first-1)*score.span,right=score.last*score.span;
   if(jump || !playing)memset(muted,0,sizeof(muted));
   if(jump || refresh || priorMode!=mode || !playing){
      release();head=0;refresh=false;
      if(mode)while(head<score.count&&score.points[head].tick+left<start-0.51)head++;
   }
   priorMode=mode;
   auto inject=[&](int before){
     while(mode && head<score.count){
        auto x=score.points[head];
        double offset=(x.tick+left-start)/step;
        if(offset>=before)break;
        int off=int(std::llround(std::max(0.,offset)));
        if(off>=before)break;
        int note=(x.bits>>8)&127,v=x.bits&127;
        int channel=mode==1?1:0;
        if(v){send(off,144+channel,note,velocity(v,note,(x.tick+left)/960.));active[note]=128+channel;}
        else if(active[note]){send(off,active[note],note,0);active[note]=0;}
        head++;
     }
   };
   for(unsigned j=0;j<n;j++){
     const auto& m=input[j];int cmd=m.s&240;
     double tick=start+step*m.offset;
     if(arm&&playing&&(cmd==144||cmd==128)&&tick>=low-0.5&&tick<hi){
       if(rec.count<limit){
         int b=cmd==144 ? m.b:0;
         rec.points[rec.count++]={std::clamp(int(std::llround(tick))-low,0,hi-low-1),int(m.a)*256+b+((m.s&15)<<16)};
       }else{arm=false;overflow=true;}
     }
     inject(std::min((int)frames,(int)m.offset+1));
     forward(m,mode==2&&tick>=left-0.5&&tick<right-0.5,tick/960.);
   }
   inject(frames);
   if(arm&&playing&&started&&stop>=hi-0.01)arm=false;
   past=playing?stop:-1;n=0;
 }
 static bool validPattern(const PDPattern& p) {
   if(p.first<1||p.last<p.first||p.last>9999||p.count<0||p.count>limit||p.span<1||p.span>122880||
      p.bpm<4000||p.bpm>999000||p.num<1||p.num>32||p.den<1||p.den>128||p.span!=3840*p.num/p.den||
      (p.division!=1 && p.division!=2))return false;
   for(int i=0;i<p.count;i++)if(p.points[i].tick<0||p.points[i].tick>(p.last-p.first+1)*p.span)return false;
   return true;
 }
 void begin(int first,int last){
    arm=true;started=false;overflow=wrongMeter=false;session.mode=0;
    session.capture=PDPattern{};session.capture.first=first;session.capture.last=last;
    session.score=PDPattern{};refresh=true;
 }
};
