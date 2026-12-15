#import <AudioToolbox/AUCocoaUIView.h>
#import <AppKit/AppKit.h>
#import <AudioToolbox/AudioToolbox.h>
#include <AudioUnitSDK/AUBase.h>
#include <AudioUnitSDK/AUPlugInDispatch.h>
#include <algorithm>
#include <atomic>
#include <cmath>
using namespace ausdk;

#include "Engine.hpp"
extern "C" void* PDView(AudioUnit);
@interface PianoDeskV2PanelFactory:NSObject<AUCocoaUIBase>
@end
@implementation PianoDeskV2PanelFactory
-(unsigned)interfaceVersion{return 0;}
-(NSString*)description{return @"PianoDesk AI 2";}
-(NSView*)uiViewForAudioUnit:(AudioUnit)unit withSize:(NSSize)size{return (__bridge_transfer NSView*)PDView(unit);}
@end
class PianoDesk final:public AUBase,public Engine {
public:
 PianoDesk(AudioUnit au):AUBase(au,0,1){
   CreateElements();
   NSURL* url=[[NSBundle bundleForClass:PianoDeskV2PanelFactory.class] URLForResource:@"Velocity" withExtension:@"json"];
   NSData* data=url?[NSData dataWithContentsOfURL:url]:nil;
   NSArray* values=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
   if(values.count==1392)for(int i=0;i<1392;i++)table[i]=[values[i] intValue];
   Globals()->SetParameter(0,0);
   Globals()->SetParameter(1,0);
   Globals()->SetParameter(2,0);
 }
 bool CanScheduleParameters()const override{return false;}
 bool StreamFormatWritable(AudioUnitScope,AudioUnitElement)override{return !IsInitialized();}
 OSStatus GetParameterInfo(AudioUnitScope scope,UInt32 i,AudioUnitParameterInfo& p) override {
   if(scope||i>2)return kAudioUnitErr_InvalidParameter;
   p={};p.flags=kAudioUnitParameterFlag_IsReadable|kAudioUnitParameterFlag_IsWritable;
   const char* names[]={"Velocity","Piano Touch","Style"};
   strlcpy(p.name,names[i],sizeof(p.name));
   CFStringRef labels[]={CFSTR("Velocity"),CFSTR("Piano Touch"),CFSTR("Style")};
   FillInParameterName(p,labels[i],false);
   p.unit=i==0?kAudioUnitParameterUnit_Generic:i==1?kAudioUnitParameterUnit_Percent:kAudioUnitParameterUnit_Indexed;
   p.minValue=i==0?-32:0;p.maxValue=i==0?32:i==1?100:2;
   return noErr;
 }
 OSStatus GetPropertyInfo(UInt32 id,UInt32 sc,UInt32 el,UInt32& size,bool& w)override{
   if(!sc&&!el){
    w=false;
    switch(id){
     case kAudioUnitProperty_CocoaUI:size=sizeof(AudioUnitCocoaViewInfo);return 0;
     case 66000:size=12*sizeof(int);w=true;return 0;
     case 66003:size=sizeof(PDPattern);return 0;
     case 66001:case 66002:size=sizeof(PDPattern);w=true;return 0;
     case kAudioUnitProperty_MIDIOutputCallbackInfo:size=sizeof(CFArrayRef);return 0;
     case kAudioUnitProperty_MIDIOutputCallback:size=sizeof(callback);w=true;return 0;
    }
   }
   return AUBase::GetPropertyInfo(id,sc,el,size,w);
 }
 OSStatus GetProperty(UInt32 id,UInt32 sc,UInt32 el,void* ptr) override {
   if(!sc&&!el)switch(id){
    case kAudioUnitProperty_CocoaUI:{
     auto* view=static_cast<AudioUnitCocoaViewInfo*>(ptr);
     view->mCocoaAUViewBundleLocation=(__bridge_retained CFURLRef)[NSBundle bundleForClass:PianoDeskV2PanelFactory.class].bundleURL;
     view->mCocoaAUViewClass[0]=CFSTR("PianoDeskV2PanelFactory");return 0;
    }
    case 66000:{
      std::lock_guard lock(gate);auto& r=session.capture;
      int info[]={r.first,r.last,session.mode,arm,r.count,session.score.count,rolling,clockOK,int(beatNow*100),overflow,wrongMeter,r.span};
      memcpy(ptr,info,sizeof(info));return 0;
    }
    case 66003:{
      auto data=std::make_unique<PDPattern>();
      {std::lock_guard lock(gate);*data=session.score;}
      int g=std::clamp(int(GetParameterRT(0)),-32,32);
      int m=std::clamp(int(GetParameterRT(1)),0,100);
      int st=std::clamp(int(GetParameterRT(2)),0,2);
      for(int j=0;j<data->count;j++){
          auto& x=data->points[j];int v=x.bits&127;
          if(v && !(x.bits&pedalFlag)){
             double beat=(double(x.tick)+(data->first-1)*data->span)/960.;
             x.bits=(x.bits&~127)|touch(v,(x.bits>>8)&127,beat,g,m,st);
          }
      }
      memcpy(ptr,data.get(),sizeof(PDPattern));return 0;
    }
    case 66001:case 66002:{
      std::lock_guard lock(gate);memcpy(ptr,id==66001?&session.capture:&session.score,sizeof(PDPattern));return 0;
    }
    case kAudioUnitProperty_MIDIOutputCallbackInfo:{
     const void* item=CFSTR("PianoDesk");*static_cast<CFArrayRef*>(ptr)=CFArrayCreate(nullptr,&item,1,&kCFTypeArrayCallBacks);return 0;
    }
    case kAudioUnitProperty_MIDIOutputCallback:memcpy(ptr,&callback,sizeof(callback));return 0;
   }
   return AUBase::GetProperty(id,sc,el,ptr);
 }
 OSStatus SetProperty(UInt32 id,UInt32 sc,UInt32 el,const void* ptr,UInt32 len)override{
   if(!sc&&!el&&id==kAudioUnitProperty_MIDIOutputCallback&&len==sizeof(callback)){memcpy(&callback,ptr,len);return 0;}
   if(id==66000 && !sc && !el && len==48 && ptr){
     int args[12];memcpy(args,ptr,len);
     std::lock_guard lock(gate);
     if(args[0]==1&&args[1]>0&&args[2]>=args[1]&&args[2]<=9999&&args[2]-args[1]<256)begin(args[1],args[2]);
     else if(args[0]==2)arm=false;
     else if(args[0]==3&&args[1]>=0&&args[1]<=2)session.mode=args[1];
     else return kAudio_ParamError;
     return 0;
   }
   if((id==66002||id==66001) && !sc&&!el && len==sizeof(PDPattern)&&ptr){
     auto data=std::make_unique<PDPattern>();memcpy(data.get(),ptr,len);
     if(!validPattern(*data))return kAudio_ParamError;
     std::lock_guard lock(gate);
     if(id==66001){
       session.capture=*data;session.score.count=0;session.mode=0;
       started=wrongMeter=overflow=false;
     }else session.score=*data;
     refresh=true;arm=false;return 0;
   }
   return AUBase::SetProperty(id,sc,el,ptr,len);
 }
 OSStatus MIDIEvent(UInt32 s,UInt32 a,UInt32 b,UInt32 off)override{
    if(n==4096)return kAudioUnitErr_TooManyFramesToProcess;
    input[n++]={off,UInt8(s),UInt8(a&127),UInt8(b&127)};return 0;
 }
 OSStatus SaveState(CFPropertyListRef* out)override{
    auto err=AUBase::SaveState(out);if(err)return err;
    auto d=CFDictionaryCreateMutableCopy(nullptr,0,(CFDictionaryRef)*out);
    CFRelease(*out);
    {std::lock_guard lock(gate);
      if(session.capture.count||session.score.count){
       auto data=CFDataCreate(nullptr,(const UInt8*)&session,sizeof(session));
       CFDictionarySetValue(d,CFSTR("PDSession2"),data);CFRelease(data);
      }
    }
    *out=d;return 0;
 }
 OSStatus RestoreState(CFPropertyListRef in)override{
    auto err=AUBase::RestoreState(in);if(err)return err;
    auto data=(CFDataRef)CFDictionaryGetValue((CFDictionaryRef)in,CFSTR("PDSession2"));
    auto state=std::make_unique<Session>();
    if(data && CFGetTypeID(data)==CFDataGetTypeID() && CFDataGetLength(data)==sizeof(Session)){
       memcpy(state.get(),CFDataGetBytePtr(data),sizeof(Session));
       if(!validPattern(state->capture)||!validPattern(state->score)||state->mode<0||state->mode>2)return kAudio_ParamError;
    }
    std::lock_guard lock(gate);session=*state;arm=started=wrongMeter=overflow=false;refresh=true;
    return 0;
 }
 OSStatus Initialize()override{
   rate=GetStreamFormat(kAudioUnitScope_Output,0).mSampleRate;
   if(!std::isfinite(rate)||rate<8000)rate=44100;
   return AUBase::Initialize();
 }
 OSStatus Reset(UInt32 sc,UInt32 el)override{n=0;past=-1;memset(muted,0,sizeof(muted));return AUBase::Reset(sc,el);}
 OSStatus renderMIDI(const AudioTimeStamp& ts,UInt32 frames){
   double beat=0,bpm=120,down=0,sample=0,left=0,right=0;
   UInt32 next=0,den=4;float num=4;
   Boolean play=false,change=false,cycle=false;
   bool ok=!CallHostBeatAndTempo(&beat,&bpm)&&std::isfinite(beat)&&std::abs(beat)<2000000&&bpm>=4&&bpm<1000;
   if(!ok){beat=0;bpm=120;}
   if(CallHostMusicalTimeLocation(&next,&num,&den,&down)||!(num>=1&&num<=32)||den<1||den>128){num=4;den=4;}
   if(CallHostTransportState(&play,&change,&sample,&cycle,&left,&right))play=ok;
   gain=std::clamp(int(GetParameterRT(0)),-32,32);
   mix=std::clamp(int(GetParameterRT(1)),0,100);
   style=std::clamp(int(GetParameterRT(2)),0,2);
   run(ts,frames,beat,bpm,int(num),den,play,ok);
   return 0;
 }
};
static OSStatus pdRender(void* self,AudioUnitRenderActionFlags*,const AudioTimeStamp* ts,UInt32,UInt32 frames,AudioBufferList*){
 if(!ts)return kAudio_ParamError;
 auto* unit=reinterpret_cast<PianoDesk*>(&static_cast<AudioComponentPlugInInstance*>(self)->mInstanceStorage);
 if(!unit->IsInitialized())return kAudioUnitErr_Uninitialized;
 return unit->renderMIDI(*ts,frames);
}
struct LookupPD{
 static AudioComponentMethod Lookup(SInt16 s){
  if(s==kAudioUnitRenderSelect)return (AudioComponentMethod)pdRender;
  if(s==kMusicDeviceMIDIEventListSelect)return nullptr;
  return AUMIDILookup::Lookup(s);
 }
};
template<class T>using PDFab=APFactory<LookupPD,T>;
AUSDK_COMPONENT_ENTRY(PDFab,PianoDesk)
