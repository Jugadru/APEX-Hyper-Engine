// Independent fixed-point interval chord certificate for constant world-Y yaw and linear relative translation.
// No live authority. All interval endpoints are integer multiples of 2^-80.
'use strict';
const fs=require('node:fs');
const path=require('node:path');
const S=1n<<80n,zero=[0n,0n],one=[S,S];
const floor=(x,d)=>x>=0n?x/d:-((-x+d-1n)/d),ceil=(x,d)=>-floor(-x,d);
const min=a=>a.reduce((x,y)=>x<y?x:y),max=a=>a.reduce((x,y)=>x>y?x:y);
function I(x){
 if(!Number.isFinite(x))throw Error("nonfinite");
 const b=new DataView(new ArrayBuffer(8));b.setFloat64(0,x);
 const bits=b.getBigUint64(0),e=Number((bits>>52n)&2047n);
 let n=(bits&((1n<<52n)-1n))+(e?1n<<52n:0n);
 if(bits>>63n)n=-n;
 const k=(e?e-1023:-1022)-52+80;
 return k>=0?[n<<BigInt(k),n<<BigInt(k)]:[floor(n,1n<<BigInt(-k)),ceil(n,1n<<BigInt(-k))];
}
const add=(a,b)=>[a[0]+b[0],a[1]+b[1]],neg=a=>[-a[1],-a[0]],sub=(a,b)=>add(a,neg(b));
const mul=(a,b)=>{const p=[a[0]*b[0],a[0]*b[1],a[1]*b[0],a[1]*b[1]];return[floor(min(p),S),ceil(max(p),S)]};
const div=(a,n)=>[floor(a[0],BigInt(n)),ceil(a[1],BigInt(n))];
const abs=a=>[a[0]>0n?a[0]:a[1]<0n?-a[1]:0n,max([-a[0],a[1]])];
const sum=a=>a.reduce(add,zero),dot=(a,b)=>sum(a.map((x,i)=>mul(x,b[i]))),iv=v=>v.map(I);
function trig(x){
 if(abs(x)[1]>=S)throw Error("yaw outside Taylor domain");
 let s=x,c=one,st=x,ct=one;const xx=neg(mul(x,x));
 for(let k=1;k<=12;k++){st=div(mul(st,xx),(2*k)*(2*k+1));ct=div(mul(ct,xx),(2*k-1)*(2*k));s=add(s,st);c=add(c,ct)}
 // On |x|<1, alternating Taylor remainders are below 1/26! (cos)
 // and 1/27! (sin). 1024 * 2^-80 exceeds both.
 const err=1n<<10n;return[add(s,[-err,err]),add(c,[-err,err])];
}
function prove(m,h,limit=65536,begin=0){
 if(!Number.isFinite(begin)||begin<0||begin>h)throw Error('invalid begin');
 if(!Number.isFinite(h)||h<0||h>.2+1e-15)throw Error("unsupported interval");
 if(m.wa[0]||m.wa[2]||m.wb[0]||m.wb[2])throw Error("not yaw");
 if(m.a.length!==3||m.b.length!==3||[...m.a,...m.b,m.offset,m.velocity,m.wa,m.wb].some(v=>v.length!==3||!v.every(Number.isFinite)))throw Error("invalid motion");
 const A=m.a.map(iv),B=m.b.map(iv),o=iv(m.offset),v=iv(m.velocity),wa=I(m.wa[1]),wb=I(m.wb[1]);
 const radius=a=>[0n,max(a.map(p=>add(abs(p[0]),abs(p[2]))[1]))];
 // Bound the absolute acceleration of each horizontal coordinate.
 const accel=add(mul(mul(abs(wa),abs(wa)),radius(A)),mul(mul(abs(wb),abs(wb)),radius(B)));
 function pose(t){
  const tt=I(t);
  function mesh(a,w){const [s,c]=trig(mul(w,tt));return a.map(([x,y,z])=>[add(mul(c,x),mul(s,z)),y,sub(mul(c,z),mul(s,x))])}
  const off=o.map((x,i)=>add(x,mul(v[i],tt)));
  return[mesh(A,wa),mesh(B,wb).map(p=>p.map((x,i)=>add(x,off[i])))];
 }
 const minus=(a,b)=>a.map((x,i)=>x-b[i]),cross=(a,b)=>[a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]],midval=x=>Number(x[0]+x[1])/Number(2n*S);
 const stack=[[begin,h]];let nodes=0,leaves=0,margin=null;
 while(stack.length){
  if(nodes>=limit)return{status:"UNRESOLVED",nodes,reason:"BUDGET"};nodes++;
  const [l,r]=stack.pop(),mid=(l+r)/2,L=pose(l),R=pose(r),[a,b]=pose(mid).map(t=>t.map(p=>p.map(midval)));
  const e=t=>t.map((p,i)=>minus(t[(i+1)%3],p)),ea=e(a),eb=e(b),na=cross(ea[0],ea[1]),nb=cross(eb[0],eb[1]);
  // Approximate axes are only proposals: any fixed nonzero projection
  // is valid if the enclosing integer interval proves separation.
  const axes=[[1,0,0],[0,1,0],[0,0,1],na,nb,...ea.map(x=>cross(na,x)),...eb.map(x=>cross(nb,x)),...ea.flatMap(x=>eb.map(y=>cross(x,y)))];
  const dt=sub(I(r),I(l)),err=div(mul(accel,mul(dt,dt)),8);let best=0n;
  for(const ax of axes){
   const scale=ax.reduce((s,x)=>s+Math.abs(x),0);if(!scale||!Number.isFinite(scale))continue;
   const n=iv(ax.map(x=>x/scale)),pa=[...L[0],...R[0]].map(p=>dot(p,n)),pb=[...L[1],...R[1]].map(p=>dot(p,n));
   const gap=max([min(pb.map(x=>x[0]))-max(pa.map(x=>x[1])),min(pa.map(x=>x[0]))-max(pb.map(x=>x[1]))]);
   const bound=mul(err,add(abs(n[0]),abs(n[2])))[1];best=max([best,gap-bound]);
  }
  if(best>0n){leaves++;margin=margin===null?best:min([margin,best]);continue}
  if(mid===l||mid===r||r-l<1e-14)return{status:"UNRESOLVED",nodes,reason:"TIME_RESOLUTION"};
  stack.push([mid,r],[l,mid]);
 }
 return{status:"CERTIFIED_SEPARATED",nodes,leaves,margin_units:margin.toString(),margin_m:Number(margin)/Number(S)};
}
function req(x,m){if(!x)throw Error(m)}
function fixtures(){
 const t=[[0,0,0],[2,0,0],[0,2,0]],z=[0,0,0],m={a:t,b:t,offset:[0,0,1],velocity:z,wa:z,wb:z};
 req(prove(m,.2).status==="CERTIFIED_SEPARATED","static separation");
 req(prove({...m,offset:z},0).status==="UNRESOLVED","initial contact");
 req(prove({...m,velocity:[0,0,-10]},.2).status==="UNRESOLVED","crossing must not certify");
 req(prove(m,.2,0).reason==="BUDGET","budget");
 req(prove({...m,offset:[0,0,0],b:t.map(p=>[p[0],p[1],p[2]+3]),wa:[0,.1,0],wb:[0,-.1,0]},.2).status==="CERTIFIED_SEPARATED","yaw separation");
}
function readMotion(file,pair){
 const b=fs.readFileSync(file),d=i=>b.readDoubleLE(i*8),v=i=>[d(i),d(i+1),d(i+2)];
 req(d(0)===3065103&&d(3)===.2&&d(10)===0&&d(11)===0&&d(12)===0,"motion schema");
 const n=d(21),startA=22,startB=startA+n*9+1;
 req(n===28928&&d(startB-1)===28928&&pair.every(x=>Number.isInteger(x)&&x>=0&&x<n),"mesh inventory");
 const tri=(s,k)=>[v(s+k*9),v(s+k*9+3),v(s+k*9+6)];
 return {a:tri(startA,pair[0]),b:tri(startB,pair[1]),offset:v(4),velocity:v(7),wa:v(13),wb:v(16)};
}
function main(){
 fixtures();
 const p=process.argv[2],d=process.env.APEX_TEMPORAL_EXPORT_DIR;req(p&&d,"arguments");
 const lines=fs.readFileSync(path.join(p,"run.log"),"utf8").split("\n"),rows=[];
 for(const line of lines){
  for(const [mark,scope] of [["HYPER30651_FULL_INTERVAL_PROBE ","full"],["HYPER30651_SHORT_UNCERTAINTY ","short"]]){
   if(!line.startsWith(mark))continue;const q=JSON.parse(line.slice(mark.length));
   for(const u of scope==="full"?q.report.uncertain_pairs:q.pairs)rows.push({scope,weather:q.weather,index:scope==="full"?q.report.index:q.index,pair:u.pair,upper_s:u.upper_s,...prove(u.motion,u.upper_s)});
  }
 }
 const old=JSON.parse(fs.readFileSync(path.join(p,"rational-forensics.json"),"utf8")),key=x=>[x.scope,x.weather,x.index,...x.pair].join(":");
 req(rows.length===9&&new Set(rows.map(key)).size===9&&old.rows.every(x=>rows.some(y=>key(x)===key(y)&&x.upper_s===y.upper_s)),"historical nine identity");
 const component=JSON.parse(fs.readFileSync(path.join(p,"temporal-component-result.json"),"utf8"));
 req(component.status==="PASS"&&component.rows.length===37&&component.independent_witnesses===37,"frozen component oracle");
 const prefixes=[],refinements=[];
 for(const x of component.rows){
  const file=path.join(d,x.weather+"_"+String(x.index).padStart(2,"0")+".bin"),m=readMotion(file,x.witness_pair);
  // The original independently checked upper remains the witness; this new
  // certificate tests only its prefix, never asserts global mesh separation.
  prefixes.push({weather:x.weather,index:x.index,pair:x.witness_pair,lower_s:x.lower_s,upper_s:x.upper_s,...prove(m,x.lower_s)});
  for(const u of x.uncertain_pairs)refinements.push({weather:x.weather,index:x.index,pair:u.pair,upper_s:u.end_s,...prove(readMotion(file,u.pair),u.end_s)});
 }
 const certified=a=>a.filter(x=>x.status==="CERTIFIED_SEPARATED").length;
 const report={scope:"historical pair-level shadow certificate; original full-mesh replay remains unchanged",historical_cases:rows.length,historical_certified:certified(rows),historical_nodes:rows.reduce((s,x)=>s+x.nodes,0),old_nodes:old.rows.reduce((s,x)=>s+x.nodes,0),prefix_cases:prefixes.length,prefix_certified:certified(prefixes),component_cases:refinements.length,component_certified:certified(refinements),rows,prefixes,refinements};
 report.status=report.historical_certified===9&&report.prefix_cases===37&&report.prefix_certified===37&&report.component_cases===7&&report.component_certified===7?"PASS":"INCONCLUSIVE";
 fs.writeFileSync(path.join(p,"historical-chord-result.json"),JSON.stringify(report,null,2)+"\n");
 console.log("APEX_HISTORICAL_CHORD "+JSON.stringify(report));
 req(report.status==="PASS","historical chord certificate not complete");
}
if(require.main===module){try{main()}catch(e){console.error(e);process.exitCode=1}}
// Strict transverse segment/face witness evaluated with outward-rounded intervals.
// No division by an uncertain determinant; coplanar or boundary-only contact
// is deliberately not certified by this witness.
function strictWitness(m,t){
 const tt=I(t),o=iv(m.offset),v=iv(m.velocity);
 const mesh=(tri,w)=>{const [s,c]=trig(mul(I(w[1]),tt));return tri.map(iv).map(([x,y,z])=>[add(mul(c,x),mul(s,z)),y,sub(mul(c,z),mul(s,x))])};
 const a=mesh(m.a,m.wa),b=mesh(m.b,m.wb).map(p=>p.map((x,i)=>add(x,add(o[i],mul(v[i],tt)))));
 const minus=(a,b)=>a.map((x,i)=>sub(x,b[i])),times=(a,k)=>a.map(x=>mul(x,k));
 const cross=(a,b)=>[sub(mul(a[1],b[2]),mul(a[2],b[1])),sub(mul(a[2],b[0]),mul(a[0],b[2])),sub(mul(a[0],b[1]),mul(a[1],b[0]))];
 function segment(p,q,f){
  const n=cross(minus(f[1],f[0]),minus(f[2],f[0]));
  let dp=dot(n,minus(p,f[0])),dq=dot(n,minus(q,f[0]));
  if(dp[1]<0n&&dq[0]>0n){[p,q]=[q,p];[dp,dq]=[dq,dp]}
  if(!(dp[0]>0n&&dq[1]<0n))return false;
  const den=sub(dp,dq),num=times(p,neg(dq)).map((x,i)=>add(x,mul(q[i],dp)));
  return f.every((x,i)=>dot(cross(minus(f[(i+1)%3],x),minus(num,times(x,den))),n)[0]>0n);
 }
 return [ [a,b],[b,a] ].some(([x,y])=>x.some((p,i)=>segment(p,x[(i+1)%3],y)));
}
module.exports={prove,fixtures,strictWitness,readMotion};
