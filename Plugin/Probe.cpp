#include <AudioToolbox/AudioToolbox.h>
#include <CoreMIDI/CoreMIDI.h>
#include <cstdio>
#include <cassert>
#include <vector>
static double beat=0;
static Boolean running=true;
struct Output {int s,n,v,t;};
static std::vector<Output> emitted;
static OSStatus timing(void*,double*b,double*t){*b=beat;*t=120;return 0;}
static OSStatus playing(void*,Boolean*p,Boolean*,double*,Boolean*,double*,double*){*p=running;return 0;}
static OSStatus receive(void*,const AudioTimeStamp*,UInt32,const MIDIPacketList *l){
 auto& p=l->packet[0];emitted.push_back({p.data[0],p.data[1],p.data[2],int(p.timeStamp)});return 0;
}
#define check(x) do {OSStatus r=(x);if(r){printf("error %d at line %d\n",int(r),__LINE__);return 1;}}while(0)
int main(){
 AudioComponentDescription d={'aumi','PdV2','PnDk',0,0};
 AudioComponent c=AudioComponentFindNext(nullptr,&d);assert(c);
 AudioUnit au;check(AudioComponentInstanceNew(c,&au));
 HostCallbackInfo host={nullptr,timing,nullptr,playing};
 AUMIDIOutputCallbackStruct cb={receive,nullptr};
 check(AudioUnitSetProperty(au,kAudioUnitProperty_HostCallbacks,0,0,&host,sizeof(host)));
 check(AudioUnitSetProperty(au,48,0,0,&cb,sizeof(cb)));
 check(AudioUnitInitialize(au));
 int cmd[12]={1,2,3};check(AudioUnitSetProperty(au,66000,0,0,cmd,sizeof(cmd)));
 AudioTimeStamp ts={};ts.mFlags=kAudioTimeStampSampleTimeValid;
 AudioBufferList list{};AudioUnitRenderActionFlags flags=0;
 auto render=[&](double tick){
   beat=tick/960.;ts.mSampleTime+=512; emitted.clear();
   return AudioUnitRender(au,&flags,&ts,0,512,&list);
 };
 check(MusicDeviceMIDIEvent(au,144,52,80,9));check(render(0));assert(emitted.size()==1&&emitted[0].t==9);
 check(MusicDeviceMIDIEvent(au,128,52,0,0));check(render(500));
 check(MusicDeviceMIDIEvent(au,144,72,88,0));check(render(3840));
 check(MusicDeviceMIDIEvent(au,128,72,0,0));check(render(4800));
 check(MusicDeviceMIDIEvent(au,144,76,91,0));check(render(7680));
 check(MusicDeviceMIDIEvent(au,128,76,0,0));check(render(10000));check(render(11510));
 static int a[8+2*65536]={};UInt32 len=sizeof(a);check(AudioUnitGetProperty(au,66001,0,0,a,&len));
 printf("Captured %d events, first %d last %d span %d\n",a[6],a[0],a[1],a[2]);assert(a[6]==4&&a[8]==0&&a[10]==960&&a[12]==3840);
 a[6]=2;a[8]=0;a[9]=48*256+60;a[10]=960;a[11]=48*256;
 check(AudioUnitSetProperty(au,66002,0,0,a,len));
 cmd[0]=3;cmd[1]=2;check(AudioUnitSetProperty(au,66000,0,0,cmd,sizeof(cmd)));
 check(MusicDeviceMIDIEvent(au,144,72,88,0));check(render(3840));
 assert(emitted.size()==1&&emitted[0].n==48&&emitted[0].v==60);
 running=false;check(render(3841));assert(emitted.size()==1&&emitted[0].s==128);
 running=true;check(render(3840));assert(emitted.size()==1);
 check(render(3840));assert(emitted.size()==2&&emitted[0].s==128&&emitted[1].s==144);
 check(render(100));assert(emitted.size()==1&&emitted[0].s==128);
 check(AudioUnitSetParameter(au,0,0,0,-8,0));check(MusicDeviceMIDIEvent(au,144,60,90,1));check(render(110));
 assert(emitted.size()==1 && emitted[0].v==90);
 cmd[1]=0;check(AudioUnitSetProperty(au,66000,0,0,cmd,sizeof(cmd)));
 check(AudioUnitSetParameter(au,1,0,0,100,0));check(MusicDeviceMIDIEvent(au,144,65,127,1));check(render(120));assert(emitted[0].v<119);
 static int touched[8+2*65536]={};len=sizeof(touched);
 check(AudioUnitGetProperty(au,66003,0,0,touched,&len));
 assert((touched[9]&127)>0 && (touched[9]&127)!=60 && touched[11]==48*256);
 CFPropertyListRef saved=nullptr;len=sizeof(saved);check(AudioUnitGetProperty(au,0,0,0,&saved,&len));
 cmd[0]=1;cmd[1]=2;check(AudioUnitSetProperty(au,66000,0,0,cmd,sizeof(cmd)));
 check(AudioUnitSetProperty(au,0,0,0,&saved,sizeof(saved)));CFRelease(saved);
 len=sizeof(cmd);check(AudioUnitGetProperty(au,66000,0,0,cmd,&len));
 assert(cmd[2]==0&&cmd[4]==4&&cmd[5]==2);
 check(AudioUnitUninitialize(au));
 Float64 sr=96000;
 check(AudioUnitSetProperty(au,kAudioUnitProperty_SampleRate,kAudioUnitScope_Output,0,&sr,sizeof(sr)));
 check(AudioUnitInitialize(au));
 cmd[0]=1;cmd[1]=1;cmd[2]=1;check(AudioUnitSetProperty(au,66000,0,0,cmd,sizeof(cmd)));
 check(MusicDeviceMIDIEvent(au,144,72,88,0));check(render(0));check(render(3832));
 len=sizeof(a);check(AudioUnitGetProperty(au,66001,0,0,a,&len));assert(a[6]==1);
 a[6]=2;a[8]=0;a[9]=60*256+70;a[10]=3840;a[11]=60*256;
 check(AudioUnitSetProperty(au,66002,0,0,a,len));
 cmd[0]=3;cmd[1]=1;check(AudioUnitSetProperty(au,66000,0,0,cmd,sizeof(cmd)));
 for(int i=0;i<=375;i++){
   check(render(i*512*0.02));
   if(i==0)assert(emitted.size()==1&&emitted[0].s==145);
   else if(i==375)assert(emitted.size()==1&&emitted[0].s==129&&emitted[0].t==0);
   else assert(emitted.empty());
 }
 puts("96 kHz PASS");
 check(AudioUnitUninitialize(au));check(AudioComponentInstanceDispose(au));
 puts("PASS capture, routing, touch, transport, AU state");
}
