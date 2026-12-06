// Pair-level integrated experimental kernel, not a full-mesh collision authority.
'use strict';
const fs=require('node:fs'),path=require('node:path'),{spawnSync}=require('node:child_process');
const {prove,strictWitness,readMotion,fixtures}=require('./historical_chord.cjs');
const LIMIT=2e-6,LEAF=1e-7,BUDGET=65536;
function req(x,m){if(!x)throw Error(m)}
function solve(m,h,hint){
 // A native proposal changes only subdivision order/boundaries; never authorizes exclusion or contact.
 const stack=hint>0&&hint<h?[[hint,h],[0,hint]]:[[0,h]];
 let earliest=null,nodes=0,excluded=0,leafs=0;
 while(stack.length){
  const [l,u]=stack.pop();
  if(++nodes>BUDGET)return {status:'UNRESOLVED',reason:'BUDGET',nodes,excluded,leafs};
  if(earliest!==null&&l-earliest>=LIMIT)return {status:'UNRESOLVED',reason:'BRACKET_BUDGET',nodes,excluded,leafs};
  const p=prove(m,u,1,l);
  if(p.status==='CERTIFIED_SEPARATED'){excluded++;continue}
  const mid=(l+u)*.5;
  if(u-l<=LEAF||mid<=l||mid>=u){
   leafs++;if(earliest===null)earliest=l;
   for(const t of [l,mid,u]){
    if(t-earliest<LIMIT&&strictWitness(m,t))return {status:'CONTACT_BRACKET',lower_s:earliest,upper_s:t,nodes,excluded,leafs,witness:'STRICT_INTERVAL_SEGMENT_FACE'};
   }
   continue;
  }
  stack.push([mid,u],[l,mid]);
 }
 return earliest===null?{status:'NO_CONTACT',nodes,excluded,leafs}:{status:'UNRESOLVED',reason:'NO_STRICT_WITNESS',nodes,excluded,leafs};
}
function main(){
 fixtures();
 const p=process.argv[2],exe=process.argv[3],d=process.env.APEX_TEMPORAL_EXPORT_DIR;req(p&&exe&&d,'arguments');
 const rows=[],z=[0,0,0],a=[[0,0,0],[2,0,0],[0,2,0]],b=[[.25,.25,-1],[.25,.25,1],[.5,.25,1]];
 const add=(kind,m,h,expected,meta={})=>rows.push({kind,m,h,expected,...meta});
 add('fixture',{a,b,offset:[0,0,0],velocity:z,wa:z,wb:z},.2,'CONTACT_BRACKET');
 add('fixture',{a,b:a,offset:[0,0,1],velocity:z,wa:z,wb:z},.2,'NO_CONTACT');
 add('fixture',{a,b:a,offset:z,velocity:z,wa:z,wb:z},0,'UNRESOLVED');
 add('fixture',{a,b:a,offset:[0,0,1],velocity:[0,0,-10],wa:z,wb:z},.2,'UNRESOLVED');
 add('fixture',{a,b:a.map(x=>[x[0],x[1]+5,x[2]]),offset:z,velocity:z,wa:[0,.2,0],wb:[0,-.4,0]},.2,'NO_CONTACT');
 for(const line of fs.readFileSync(path.join(p,'run.log'),'utf8').split('\n')){
  for(const [mark,scope] of [['HYPER30651_FULL_INTERVAL_PROBE ','full'],['HYPER30651_SHORT_UNCERTAINTY ','short']]){
   if(!line.startsWith(mark))continue;const q=JSON.parse(line.slice(mark.length));
   for(const u of scope==='full'?q.report.uncertain_pairs:q.pairs)add('historical',u.motion,u.upper_s,'NO_CONTACT',{scope,weather:q.weather,index:scope==='full'?q.report.index:q.index,pair:u.pair});
  }
 }
 const c=JSON.parse(fs.readFileSync(path.join(p,'temporal-component-result.json'),'utf8'));
 req(c.status==='PASS'&&c.rows.length===37&&c.independent_witnesses===37,'historical reference');
 for(const x of c.rows){
  const f=path.join(d,x.weather+'_'+String(x.index).padStart(2,'0')+'.bin');
  add('witness',readMotion(f,x.witness_pair),.2,'CONTACT_BRACKET',{weather:x.weather,index:x.index,pair:x.witness_pair,reference:[x.lower_s,x.upper_s]});
  for(const u of x.uncertain_pairs)add('refinement',readMotion(f,u.pair),u.end_s,'NO_CONTACT',{weather:x.weather,index:x.index,pair:u.pair});
 }
 req(rows.length===58&&rows.filter(x=>x.kind==='historical').length===9&&rows.filter(x=>x.kind==='witness').length===37&&rows.filter(x=>x.kind==='refinement').length===7,'inventory');
 const input=rows.map((x,i)=>[i,x.h,...x.m.a.flat(),...x.m.b.flat(),...x.m.offset,...x.m.velocity,...x.m.wa,...x.m.wb].join(' ')).join('\n')+'\n';
 fs.writeFileSync(path.join(p,'hybrid-input.txt'),input);
 const start=Date.now(),proc=spawnSync(exe,[],{input,encoding:'utf8',timeout:180000,maxBuffer:2**20});
 fs.writeFileSync(path.join(p,'hybrid-proposal.log'),(proc.stdout||'')+(proc.stderr||''));
 req(proc.status===0&&!proc.error,'proposal subprocess: '+(proc.error||proc.stderr));
 const proposals=proc.stdout.trim().split('\n').map(l=>l.trim().split(/\s+/).map(Number));
 req(proposals.length===rows.length,'proposal accounting');
 const results=rows.map((x,i)=>{
  const [id,hint,raw,refined,proposal_unresolved]=proposals[i];
  req(id===i&&Number.isFinite(hint)&&hint>=-1&&hint<=x.h&&Number.isInteger(raw)&&raw>0&&refined>=0&&proposal_unresolved>=0,'proposal format');
  const hit=solve(x.m,x.h,hint);
  const compatible=hit.status===x.expected&&(!x.reference||(hit.lower_s<=x.reference[1]&&x.reference[0]<=hit.upper_s&&Math.abs(hit.upper_s-x.reference[1])<LIMIT));
  const {m,...meta}=x;
  const result={id,...meta,hint,raw,refined,proposal_unresolved,...hit,compatible};
  console.log('APEX_HYBRID_PAIR '+JSON.stringify(result));return result;
 });
 const count=(k)=>results.filter(x=>x.kind===k&&x.compatible).length;
 const report={status:results.every(x=>x.compatible)?'PASS':'INCONCLUSIVE',scope:'pair-level hybrid; selected historical witnesses, not full mesh authority',cases:results.length,passed:results.filter(x=>x.compatible).length,fixtures:count('fixture'),historical:count('historical'),witnesses:count('witness'),refinements:count('refinement'),raw_calls:results.reduce((s,x)=>s+x.raw,0),proposal_unresolved:results.reduce((s,x)=>s+x.proposal_unresolved,0),nodes:results.reduce((s,x)=>s+x.nodes,0),elapsed_ms:Date.now()-start,rows:results};
 fs.writeFileSync(path.join(p,'hybrid-kernel-result.json'),JSON.stringify(report,null,2)+'\n');
 console.log('APEX_HYBRID_KERNEL '+JSON.stringify({...report,rows:undefined}));
 req(report.status==='PASS','hybrid pair gate failed');
}
if(require.main===module){try{main()}catch(e){console.error(e);process.exitCode=1}}
module.exports={solve};
