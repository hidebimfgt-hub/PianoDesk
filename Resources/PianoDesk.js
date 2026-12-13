// PianoDesk | MIDI FX for Logic Pro. All inference is local.
// User sliders trim the settings saved with this preset.
var NeedsTimingInfo = true;
var plan = __PLAN__;
var velocities = __TABLE__;
var PluginParameters = [
 {name:"Compare",type:"menu",valueStrings:["Edit","Original"],defaultValue:0},
 {name:"AI Mix Trim",type:"lin",minValue:-100,maxValue:100,numberOfSteps:200,defaultValue:0,unit:"%"},
 {name:"Velocity Trim",type:"lin",minValue:-24,maxValue:24,numberOfSteps:48,defaultValue:0},
 {name:"Bass Trim",type:"lin",minValue:-24,maxValue:24,numberOfSteps:48,defaultValue:0},
 {name:"Treble Trim",type:"lin",minValue:-24,maxValue:24,numberOfSteps:48,defaultValue:0},
 {name:"Offbeat Trim",type:"lin",minValue:-24,maxValue:24,numberOfSteps:48,defaultValue:0}
];
function clamp(x,a,b){return Math.min(b,Math.max(a,x));}
function HandleMIDI(event){
 if(event instanceof NoteOn && event.velocity>0 && GetParameter(0)<0.5){
  var info=GetTimingInfo(), meter=info.meterNumerator*4/info.meterDenominator;
  var beat=event.beatPos;
  if(!isFinite(beat)) beat=info.blockStartBeat;
  if(!isFinite(beat)||!(meter>0)){event.send();return;}
  var pos=Math.max(0,beat-1), bar=1+Math.floor((pos+0.000001)/meter);
  if(bar>=plan.first && (!plan.last||bar<=plan.last) && bar!==plan.keep){
   var p=event.pitch, v=event.velocity, slot=Math.round(pos*4)%16;
   var target=velocities[plan.style*464+slot*29+clamp(Math.round((p-24)/3),0,28)];
   var mix=clamp(plan.mix+GetParameter(1),0,100)/100;
   var gain=plan.gain+GetParameter(2);
   if(p<53)gain+=plan.bass+GetParameter(3);
   if(p>=72)gain+=plan.high+GetParameter(4);
   if(slot%4!==0)gain+=plan.off+GetParameter(5);
   if(plan.last)gain+=plan.ramp*clamp((pos/meter+1-plan.first)/(plan.last-plan.first+1),0,1);
   event.velocity=clamp(Math.round(v+(target-v)*mix+gain),1,127);
  }
 }
 event.send();
}
