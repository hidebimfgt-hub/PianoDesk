const assert=require("node:assert/strict"), fs=require("node:fs"),vm=require("node:vm");
class NoteOn {constructor(beatPos,pitch,velocity=80){Object.assign(this,{beatPos,pitch,velocity,sent:0})}send(){this.sent++}}
let controls=[0,0,0,0,0,0];
const host={NoteOn,GetTimingInfo:()=>({meterNumerator:4,meterDenominator:4}),GetParameter:i=>controls[i]};
vm.runInNewContext(fs.readFileSync(process.argv[2],"utf8"),host);
function run(e,expected){host.HandleMIDI(e);assert.equal(e.sent,1);assert.equal(e.velocity,expected)}
run(new NoteOn(1,60),80);run(new NoteOn(145,60),80);run(new NoteOn(160,60),85);
run(new NoteOn(160,60,126),127);run(new NoteOn(160,60,0),0);run({sent:0,send(){this.sent++}},undefined);
controls[0]=1;run(new NoteOn(160,60),80);console.log("Scripter OK")
