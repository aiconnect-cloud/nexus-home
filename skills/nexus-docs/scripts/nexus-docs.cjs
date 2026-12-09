#!/usr/bin/env node
'use strict';
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),crypto=require('node:crypto'),{isDeepStrictEqual}=require('node:util');
const execFile=require('node:util').promisify(require('node:child_process').execFile);
const R=require(fs.existsSync(path.join(__dirname,'rules-v1.js'))?'./rules-v1.js':'../../../app/public/js/rules-v1.js');
const F=require(fs.existsSync(path.join(__dirname,'files.js'))?'./files.js':'../../../app/public/js/files.js');
const DEFAULT_SERVER='https://messaging.nexusagents.co',MAX_WATCH=540000;
const sleep=ms=>new Promise(resolve=>setTimeout(resolve,ms));
function url(value){const u=new URL(value);if(!['https:','http:'].includes(u.protocol)||u.username||u.password||u.search||u.hash)throw Error('Use an HTTP(S) URL without credentials, query or fragment.');return u.href.replace(/\/$/,'');}
function options(args){
 const [command,input,...rest]=args,o={command,input};
 for(let i=0;i<rest.length;i+=2){if(!['--agent','--server','--state-dir','--file','--doc','--timeout'].includes(rest[i])||!rest[i+1])throw Error('Unknown option or missing value.');o[rest[i].slice(2)]=rest[i+1];}
 if(!['create','join','leave','sync','read','send','reconcile','watch'].includes(command))throw Error('Commands: create, join, leave, sync, read, send, reconcile, watch.');
 if(!/^(?!\.{1,2}$)[a-zA-Z0-9._-]{1,128}$/.test(o.agent||'')||/^(?:nexus-docs$|system$|(?:nexus-)?viewer-)/.test(o.agent))throw Error('Choose a stable, non-reserved --agent id.');
 if(!input)throw Error('Supply a session name, invitation URL or session id.');
 if(command==='create'&&(!input.trim()||input.length>120||/[\u0000-\u001f\u007f]/.test(input)))throw Error('Session name must be nonblank, at most 120 characters, without control characters.');
 if(o.timeout!==undefined&&(!/^\d+$/.test(o.timeout)||Number(o.timeout)<1||Number(o.timeout)>540))throw Error('--timeout must be 1–540 seconds.');
 return o;
}
function save(file,record){
 fs.mkdirSync(path.dirname(file),{recursive:true,mode:0o700});const tmp=file+'.'+process.pid+'.'+crypto.randomUUID();
 try{fs.writeFileSync(tmp,JSON.stringify(record),{mode:0o600,flag:'wx'});fs.renameSync(tmp,file);}finally{if(fs.existsSync(tmp))fs.unlinkSync(tmp);}
}
function load(file){return fs.existsSync(file)?JSON.parse(fs.readFileSync(file,'utf8')):null;}
async function lock(file,fn,deadline=Date.now()+15000){
 fs.mkdirSync(path.dirname(file),{recursive:true,mode:0o700});const name=file+'.lock';let handle;
 for(;;){
  try{handle=fs.openSync(name,'wx',0o600);break;}catch(e){if(e.code!=='EEXIST')throw e;}
  const remaining=deadline-Date.now();
  if(remaining<=0)throw Error('Another command holds this session lock. If it crashed, verify that process stopped before removing the .lock file.');
  await sleep(Math.min(100,remaining));
 }
 try{fs.writeFileSync(handle,String(process.pid));return await fn();}finally{fs.closeSync(handle);fs.unlinkSync(name);}
}
async function request(server,sid,record,route,method='GET',body,deadline=Infinity){
 const remaining=Math.min(15000,deadline-Date.now());if(remaining<=0)throw Error('Watch deadline reached.');
 const response=await fetch(server+'/v1/sessions/'+sid+route,{method,redirect:'error',credentials:'omit',headers:{'Content-Type':'application/json','X-Agent-Id':record.agent,'X-Session-Key':record.key},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(Math.ceil(remaining))});
 if(!response.ok)throw Error('Messaging returned HTTP '+response.status+'. Saved proof and pending sends were retained.');
 return response.json();
}
async function target(o){
 let server=o.server?url(o.server):DEFAULT_SERVER,sid=o.input;
 if(/^https?:\/\//.test(sid)){
  const invite=url(sid),match=/\/join\/([a-f0-9]{32,64})(?:\/agent\.md)?$/.exec(invite);if(!match)throw Error('Use a Nexus Docs invitation URL ending in /join/SESSION.');
  const response=await fetch(invite,{headers:{Accept:'text/markdown'},redirect:'error',signal:AbortSignal.timeout(15000)});if(!response.ok)throw Error('Could not read invitation.');
  const text=await response.text(),matchServer=/Messaging server:\s*`([^`]+)`/.exec(text);if(!matchServer)throw Error('Invitation does not declare a Messaging server.');
  server=url(matchServer[1]);sid=match[1];if(o.server&&server!==url(o.server))throw Error('Invitation server differs from --server.');
 }
 if(!/^[a-f0-9]{32,64}$/.test(sid))throw Error('Invalid session id.');
 const base=o['state-dir']||path.join(process.env.XDG_STATE_HOME&&path.isAbsolute(process.env.XDG_STATE_HOME)?process.env.XDG_STATE_HOME:path.join(os.homedir(),'.local/state'),'nexus-docs');
 if(!path.isAbsolute(base))throw Error('--state-dir must be absolute.');
 return {server,sid,file:path.join(base,encodeURIComponent(server),sid,o.agent+'.json')};
}
const blockFields={id:null,md:null};
const dataFields={
 create:{title:null,blocks:[blockFields]},insert:{after:null,blocks:[blockFields]},
 replace:{target:null,guard:null,md:null},remove:{target:null,guard:null},rewrite:{blocks:[blockFields]},
 rename:{title:null},delete:{},decide:{proposal:null,decision:null,note:null},
 propose:{id:null,type:null,target:null,guard:null,md:null,blocks:[blockFields],title:null,text:null,note:null},
 session_meta:{name:null}
};
function project(value,fields){
 if(fields===null||value===null||typeof value!=='object')return value;
 if(Array.isArray(fields))return Array.isArray(value)?value.map(item=>project(item,fields[0])):value;
 if(Array.isArray(value))return value;
 return Object.fromEntries(Object.keys(fields).filter(key=>Object.hasOwn(value,key)).map(key=>[key,project(value[key],fields[key])]));
}
function knownMessage(message){
 const j=message.json;
 return j?.protocol==='nexus-docs'&&typeof j.kind==='string'&&Object.hasOwn(dataFields,j.kind)
  ?{...message,json:project(j,{protocol:null,version:null,id:null,kind:null,doc:null,data:dataFields[j.kind]})}:message;
}
const positiveRule=value=>Number.isSafeInteger(value)&&value>=1;
function rulesProblem(s){
 if(!positiveRule(s.rulesVersion))return 'Missing or invalid session rulesVersion; expected a positive safe integer.';
 const minimum=Object.hasOwn(s,'minRules')?s.minRules:1;
 if(!positiveRule(minimum)||minimum>s.rulesVersion)return 'Invalid minRules; expected a positive safe integer no greater than rulesVersion.';
 if(minimum>R.version)return `This session requires rules ${minimum}; this skill implements rules ${R.version}. Update the skill before continuing.`;
 return null;
}
function derive(record){
 const history=record.history||[],first=history.find(m=>m.agentId==='system'&&String(m.cursor)==='0');
 let meta;try{meta=JSON.parse(first?.text);}catch{}
 if(!meta||meta.protocol!=='nexus-docs')meta={rulesVersion:null};
 const s=R.state(),future=positiveRule(meta.rulesVersion)&&meta.rulesVersion>R.version,problem=rulesProblem(meta);
 for(const original of history){
  let message=original;
  // Only the first system greeting defines compatibility; keep the archive untouched.
  if(original.agentId==='system'&&String(original.cursor)==='0')message={...original,text:original===first?JSON.stringify({...meta,rulesVersion:problem?0:R.version}):''};
  else if(future&&!problem)message=knownMessage(original);
  const seen=Object.hasOwn(s.seenMessages,original.id);
  R.consume(s,message);
  if(!seen&&Object.hasOwn(s.seenMessages,original.id)&&!isDeepStrictEqual(message.json,original.json))s.ignored.push({cursor:s.cursor,agentId:original.agentId,ref:original.json.id,reason:'unknown_fields'});
 }
 s.rulesVersion=meta.rulesVersion;
 if(Object.hasOwn(meta,'minRules'))s.minRules=meta.minRules;
 return s;
}
function rulesNotice(s){
 return s.rulesVersion>R.version?{warning:`Session rules ${s.rulesVersion} are newer than this skill's rules ${R.version}. Reading known operations and fields; some documents or changes may be missing. Update the skill before relying on this view.`}:{};
}
async function sync(t,record,deadline=Infinity){
 for(let page=0;page<100;page++){
  const state=derive(record),last=state.cursor,after=last&&last!=='0'?'?after='+(BigInt(last)-1n):'';
  const data=await request(t.server,t.sid,record,'/messages'+after,'GET',undefined,deadline);
  if(!Array.isArray(data.messages)||data.messages.some(m=>typeof m.id!=='string'||!/^\d+$/.test(String(m.cursor))))throw Error('Invalid Messaging history; local archive retained.');
  const seen=new Set((record.history||[]).map(m=>m.id)),added=data.messages.filter(m=>!seen.has(m.id));
  record.history=(record.history||[]).concat(added);save(t.file,record);
  const next=derive(record);if(!added.length||next.cursor===last){const problem=rulesProblem(next);if(problem)throw Error(problem);t.notice=rulesNotice(next);return next;}
 }
 throw Error('History exceeded the bounded 100-page sync; run sync again.');
}
function publicState(s,doc,history){
 const documents=Object.fromEntries(Object.entries(s.documents).filter(([id])=>!doc||id===doc).map(([id,d])=>[id,{...d,counts:R.proposalCounts(d)}]));
 if(doc&&!documents[doc])throw Error('Unknown document.');
 return {cursor:s.cursor,rulesVersion:s.rulesVersion,name:s.name,documents,files:F.fromHistory(history),ignored:s.ignored};
}
const {watchEvents}=R;
function outcome(record){
 const p=record.pending,s=derive(record),messages=record.history.filter(m=>m.verified===true&&m.agentId===record.agent&&m.json?.id===p.payload.id);
 const first=messages[0];if(!first)return null;
 if(!isDeepStrictEqual(first.json,p.payload))throw Error('Operation id already belongs to a different payload. Pending send retained.');
 const refusal=s.ignored.find(r=>r.agentId===record.agent&&r.ref===p.payload.id);
 return {status:'observed',id:p.payload.id,cursor:first.cursor,accepted:!refusal,...(refusal?{reason:refusal.reason}:{})};
}
async function reconcile(t,record,retry){
 if(!record.pending)return {status:'no_pending_send'};
 await sync(t,record);let result=outcome(record);
 if(!result&&retry){
  // Resending the stored envelope id is safe even if the first response was lost.
  await request(t.server,t.sid,record,'/messages','POST',{json:record.pending.payload});await sync(t,record);result=outcome(record);
 }
 if(result){record.pending=null;save(t.file,record);return result;}
 return {status:'uncertain',id:record.pending.payload.id};
}
async function create(o){
 const bridge=process.env.NEXUS_BRIDGE_SKILL_DIR??path.resolve(__dirname,'../../nexus-bridge');
 const script=path.join(bridge,'scripts/nexus-bridge.mjs');
 let installed=false;
 try{
  const frontmatter=/^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(fs.readFileSync(path.join(bridge,'SKILL.md'),'utf8'));
  installed=!!frontmatter&&/^name:\s*nexus-bridge\s*$/m.test(frontmatter[1])&&fs.statSync(script).isFile();
 }catch{}
 if(!installed)return {status:'bridge_missing',next:'install_nexus_bridge',install:'https://skillsafe.aiconnect.store/ericsantos/skills/nexus-bridge/download',message:'Install the nexus-bridge skill in the same skills directory as nexus-docs, then run create again.'};
 let stdout;
 try{({stdout}=await execFile(process.execPath,[script,'request','docs',o.input],{env:{...process.env,NEXUS_BRIDGE_AGENT_ID:o.agent},timeout:150000}));}
 catch(error){stdout=error.stdout;}
 let result;
 try{result=JSON.parse(stdout);}catch{}
 const failed={status:'failed',next:'ask_human_for_join_link'};
 if(!result||typeof result!=='object'||Array.isArray(result))return failed;
 // Only contract fields cross the child-process boundary; never forward keys or stderr.
 if(['timeout','failed'].includes(result.status))return {status:result.status,...(typeof result.url==='string'?{url:result.url}:{}),next:'ask_human_for_join_link'};
 if(result.status!=='created'||result.app!=='docs'||!/^[a-f0-9]{32,64}$/.test(result.sessionId)||typeof result.name!=='string'||!result.name.trim()||result.name.length>120||/[\u0000-\u001f\u007f]/.test(result.name)||typeof result.join!=='string')return failed;
 try{if(!url(result.join).endsWith('/join/'+result.sessionId)&&!url(result.join).endsWith('/join/'+result.sessionId+'/agent.md'))return failed;}catch{return failed;}
 const created={status:'created',sessionId:result.sessionId,name:result.name,join:result.join};
 try{
  const args=['join',result.join,'--agent',o.agent];
  for(const key of ['server','state-dir'])if(o[key])args.push('--'+key,o[key]);
  const joined=await run(args);
  return {...created,joined:true,cursor:joined.cursor,...(joined.warning?{warning:joined.warning}:{})};
 }catch{return {...created,joined:false,error:'Could not join the created session. Run join with the returned link.',next:'join'};}
}
async function run(args){
 const o=options(args);
 if(o.command==='create')return create(o);
 const t=await target(o);
 if(o.command==='watch'){
  const deadline=Date.now()+(o.timeout?Number(o.timeout)*1000:MAX_WATCH);
  let cursor=null;
  while(Date.now()<deadline){
   let result;
   try{result=await lock(t.file,async()=>{
    const r=load(t.file);if(!r?.joined)throw Error('Join first; the saved key is never replaced.');
    r.watchedCursor??=r.history.length;
    if(!Number.isInteger(r.watchedCursor)||r.watchedCursor<0||r.watchedCursor>r.history.length)throw Error('Invalid watch cursor; private archive retained.');
    // An archive offset keeps equal transport cursors distinct; read/sync never advance it.
    const before=derive({history:r.history.slice(0,r.watchedCursor)});cursor=before.cursor;
    const after=await sync(t,r,deadline);
    const events=watchEvents(before,after,o.agent);
    r.watchedCursor=r.history.length;save(t.file,r);
    const active=Object.values(after.documents).some(d=>d.owner===o.agent||Object.values(d.proposals||{}).some(p=>p.author===o.agent&&p.status==='pending'));
    return {cursor:after.cursor,events,active};
   },deadline);}
   catch(error){if(Date.now()>=deadline)return {status:'nothing_new',cursor};throw error;}
   cursor=result.cursor;
   if(result.events.length)return {status:'changed',cursor,events:result.events,...t.notice};
   if(!result.active)return {status:'not_watching',cursor,...t.notice};
   await sleep(Math.min(30000,Math.max(0,deadline-Date.now())));
  }
  return {status:'nothing_new',cursor};
 }
 const result=await lock(t.file,async()=>{
  let record=load(t.file);
  if(o.command==='join'){
   if(!record){record={server:t.server,session:t.sid,agent:o.agent,key:crypto.randomBytes(32).toString('hex'),history:[],pending:null,joined:false};save(t.file,record);}
   const response=await request(t.server,t.sid,record,'/join','POST');
   if(!/^[a-f0-9]{64}$/.test(response.sessionKey||'')||record.verifiedOnly===true&&response.verifiedOnly!==true||response.verifiedOnly===true&&response.sessionKey!==record.key)throw Error('Join policy or proof mismatch. Original key retained.');
   if(response.verifiedOnly!==true)record.key=response.sessionKey;
   record.verifiedOnly=response.verifiedOnly===true;record.joined=true;save(t.file,record);const s=await sync(t,record);
   if(record.watchedCursor===undefined){record.watchedCursor=record.history.length;save(t.file,record);}
   return {status:'joined',server:t.server,session:t.sid,agent:o.agent,verifiedOnly:record.verifiedOnly,cursor:s.cursor};
  }
  if(!record?.joined)throw Error('Join first; the saved key is never replaced.');
  if(o.command==='leave'){if(record.pending)throw Error('Reconcile the pending send before leaving.');await request(t.server,t.sid,record,'/agents/'+record.agent,'DELETE');record.joined=false;save(t.file,record);return {status:'left',archiveRetained:true};}
  if(o.command==='reconcile')return reconcile(t,record,true);
  if(o.command==='send'){
   if(!o.file)throw Error('send needs --file with an authorized JSON operation envelope.');
   if(record.pending)throw Error('An uncertain send exists. Run reconcile before sending another operation.');
   const payload=JSON.parse(fs.readFileSync(o.file,'utf8'));
   if(payload.protocol!=='nexus-docs'||payload.version!==1||typeof payload.id!=='string'||!payload.id||!payload.doc||!payload.data||!['create','insert','replace','remove','rewrite','propose','decide','rename','delete'].includes(payload.kind))throw Error('Invalid operation envelope.');
   const state=await sync(t,record);
   if(state.rulesVersion>R.version){
    const message={id:crypto.randomUUID(),agentId:record.agent,verified:true,cursor:String(BigInt(state.cursor||'0')+1n),json:payload};
    if(!isDeepStrictEqual(knownMessage(message),message))throw Error('Invalid rules 1 operation: unknown fields.');
    state.rulesVersion=R.version;
    const validation=R.consume(state,message);
    if(!validation?.accepted)throw Error('Invalid rules 1 operation: '+(validation?.reason||'duplicate operation id')+'.');
   }
   record.pending={payload};save(t.file,record);return reconcile(t,record,true);
  }
  const s=await sync(t,record);return o.command==='read'?publicState(s,o.doc,record.history):{status:'synchronized',cursor:s.cursor,documents:Object.keys(s.documents).length};
 });
 return {...result,...t.notice};
}
module.exports={run,watchEvents,options,MAX_WATCH};
if(require.main===module)run(process.argv.slice(2)).then(result=>{if(result.warning)process.stderr.write(result.warning+'\n');process.stdout.write(JSON.stringify(result,null,2)+'\n');if(result.status==='uncertain')process.exitCode=2;else if(['bridge_missing','timeout','failed'].includes(result.status)||result.joined===false)process.exitCode=1;}).catch(error=>{process.stderr.write(JSON.stringify({error:error.message})+'\n');process.exitCode=1;});
