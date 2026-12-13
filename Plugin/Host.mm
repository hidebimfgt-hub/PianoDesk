#import <AppKit/AppKit.h>
#import <AudioToolbox/AUCocoaUIView.h>
#import <AudioToolbox/AudioToolbox.h>
#include <cassert>
int main(){
 @autoreleasepool{
  [NSApplication sharedApplication];
  [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
  AudioComponentDescription d={'aumi','PdFx','PnDk',0,0};
  AudioComponent c=AudioComponentFindNext(nullptr,&d);assert(c);
  AudioUnit au;assert(!AudioComponentInstanceNew(c,&au));assert(!AudioUnitInitialize(au));
  AudioUnitCocoaViewInfo info{};UInt32 size=sizeof(info);
  assert(!AudioUnitGetProperty(au,kAudioUnitProperty_CocoaUI,0,0,&info,&size));
  id<AUCocoaUIBase> factory=[[NSClassFromString((__bridge NSString*)info.mCocoaAUViewClass[0]) alloc]init];
  NSView* view=[factory uiViewForAudioUnit:au withSize:NSZeroSize];assert(view);
  NSWindow* w=[[NSWindow alloc]initWithContentRect:view.frame styleMask:(NSWindowStyleMaskTitled|NSWindowStyleMaskClosable) backing:NSBackingStoreBuffered defer:NO];
  [w setTitle:@"PianoDesk FX Test"];[w setContentView:view];[w center];[w makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];
  [NSApp run];
 }
}
