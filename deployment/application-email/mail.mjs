import {createHmac,randomUUID} from 'node:crypto';
import {mailbox,mailConfig} from '../../src/workers/notification-config.ts';

const productionOrigin='https://talaworks.ceintelly.com';
const titles={
 appointment_needed:'Appointment scheduling is open',appointment_booked:'Appointment confirmed',
 appointment_reminder:'Appointment within 24 hours',appointment_proposed:'Appointment proposed',
 appointment_cancelled:'Appointment cancelled',appointment_changed:'Appointment status updated',
 appointment_done:'Appointment completed',
 delegated:'Temporary task coverage assigned',
 due_soon:'Stage deadline approaching',overdue:'Stage processing is overdue',escalated:'Overdue stage escalated for review',
 received:'Application received',new:'New application',resubmitted:'Application resubmitted',
 in_review:'Review started',approved:'Stage approved',rejected:'Stage rejected',
 assigned:'Application assigned to you',correction:'Corrections requested',corrected:'Corrections submitted',
 update:'Updated form required',released:'Documents ready for download',next:'Next stage available',
 upload:'Additional file uploaded',answer:'New answer shared',expiry:'Unused files approaching deletion',message:'New message'
};
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(x);
const base64=value=>Buffer.from(value,'utf8').toString('base64');

const staffLabels={from:'From',assigned_by:'Assigned by',delegated_by:'Delegated by',assigned_to:'Assigned to',covering:'Covering this stage'};
function staffLines(identity,internal){
 const person=identity?.person;
 if(person?.kind!=='staff'||!Object.hasOwn(staffLabels,identity.relation))return [];
 // Profiles are plain text in the body only. Never copy contact fields into email.
 const line=value=>typeof value==='string'?value.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]+/g,' ').trim().slice(0,80):'';
 const name=line(person.name);
 if(!name)return [];
 const title=[line(person.details?.position),line(person.details?.department)].filter(Boolean).join(' · ');
 return [staffLabels[identity.relation]+' '+name+(internal&&person.mine?' (you)':''),...(title?[title]:[])];
}

export function formatNotice({job,kind,to,audience,organizationId,groupId,submissionId,deadline,staff:identity,applicant},from,origin=productionOrigin){
 if(!mailbox(from)||!mailbox(to)||!Object.hasOwn(titles,kind)||!['staff','applicant'].includes(audience)||
    ![job,organizationId,groupId,submissionId].every(uuid))return;
 const staff=audience==='staff';
 const path=staff?'/app/o/'+organizationId+'/received/'+groupId+'/'+submissionId:'/app/data-submissions/'+submissionId;
 const reminder=kind==='expiry'?'\r\nUnused files may be deleted from '+new Date(deadline).toUTCString()+'. Files still in use are protected.\r\n':'';
 const visit=kind.startsWith('appointment_')&&deadline?
  '\r\nVisit: '+new Date(deadline).toLocaleString('en-US',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Manila'})+' Manila time.':'';
 const applicantLines=staff&&typeof applicant==='string'&&applicant.length<=260&&/^[^\u0000-\u001f\u007f-\u009f\u2028\u2029]+$/.test(applicant)
  ?['Applicant · '+applicant]:[];
 const body=[staff?'Staff update':'Applicant update',titles[kind]+'.'+reminder+visit,...applicantLines,...staffLines(identity,staff),'',
  'Sign in to view the submission and any next steps:',origin+path,'',
  'You chose to receive these updates in TalaWorks.',
  'Change your email preferences in the Action Center:',origin+(staff?'/app/o/'+organizationId+'/action-center':'/app/action-center')].join('\r\n');
 return ['From: TalaWorks <'+from+'>','To: <'+to+'>','Subject: TalaWorks - '+titles[kind],
  'Date: '+new Date().toUTCString().replace('GMT','+0000'),'Message-ID: <'+job+'@'+from.split('@')[1]+'>',
  'MIME-Version: 1.0','Content-Type: text/plain; charset=UTF-8','Content-Transfer-Encoding: base64','',
  base64(body).match(/.{1,76}/g).join('\r\n'),'.'].join('\r\n');
}

// Every reply is consumed in full, including multi-line EHLO capabilities.
// Never expose protocol lines, addresses or credentials in errors or logs.
function channel(socket){
 const reader=socket.readable.getReader(),writer=socket.writable.getWriter();
 const decoder=new TextDecoder(),encoder=new TextEncoder();
 let buffer='';
 async function exchange(expected,command){
  if(command!==undefined)await writer.write(encoder.encode(command+'\r\n'));
  const lines=[];
  let code;
  for(;;){
   while(!buffer.includes('\r\n')){
    const chunk=await reader.read();
    if(chunk.done)throw Error();
    buffer+=decoder.decode(chunk.value,{stream:true});
    if(buffer.length>16384)throw Error();
   }
   const end=buffer.indexOf('\r\n'),line=buffer.slice(0,end);
   buffer=buffer.slice(end+2);
   if(!/^[2-5]\d\d(?:[ -][^\r\n]*)?$/.test(line)||lines.length>=100)throw Error();
   const status=Number(line.slice(0,3));
   if(code!==undefined&&code!==status)throw Error();
   code=status;
   lines.push(line.slice(4).toUpperCase());
   if(line[3]!=='-')break;
  }
  if(buffer.length)throw Error();
  if(!expected.includes(code))throw Object.assign(Error(),{code});
  return lines;
 }
 return {exchange,release(){reader.releaseLock();writer.releaseLock();}};
}

export async function deliver(config,notice,connect,timeout=18000,render=formatNotice){
 const {hostname,port,user,password,from}=config;
 const probe=notice===null;
 const data=probe?'verify':render(notice,from);
 if(!data)return 'failed';
 let socket,stream,timer,submitted=false,expired=false,phase='connect';
 async function session(){
  const implicit=port===465;
  socket=connect({hostname,port},{secureTransport:implicit?'on':'starttls'});
  await socket.opened;
  if(expired)throw Error();
  phase='greeting';
  stream=channel(socket);
  await stream.exchange([220]);
  const hello='EHLO talaworks.ceintelly.com';
  phase='ehlo';
  let capabilities=await stream.exchange([250],hello);
  if(!implicit){
   phase='starttls';
   if(!capabilities.includes('STARTTLS'))return probe?'starttls_unavailable':'failed';
   await stream.exchange([220],'STARTTLS');
   if(expired)throw Error();
   stream.release();
   phase='tls';
   socket=socket.startTls();
   await socket.opened;
   if(expired)throw Error();
   stream=channel(socket);
   phase='secure_hello';
   capabilities=await stream.exchange([250],hello);
  }
  phase='auth';
  const auth=capabilities.filter(x=>/^AUTH[ =]/.test(x)).flatMap(x=>x.slice(5).split(/\s+/));
  if(auth.includes('PLAIN')){
   await stream.exchange([235],'AUTH PLAIN '+base64('\0'+user+'\0'+password));
  }else if(auth.includes('LOGIN')){
   await stream.exchange([334],'AUTH LOGIN');
   await stream.exchange([334],base64(user));
   await stream.exchange([235],base64(password));
  }else return probe?'auth_unavailable':'failed';
  if(probe)return 'verified';
  await stream.exchange([250],'MAIL FROM:<'+from+'>');
  await stream.exchange([250,251],'RCPT TO:<'+notice.to+'>');
  await stream.exchange([354],'DATA');
  if(expired)throw Error();
  submitted=true;
  await stream.exchange([250],data);
  return 'accepted';
 }
 try{
  return await Promise.race([session(),new Promise((_,reject)=>{
   timer=setTimeout(()=>{expired=true;reject(Error());},timeout);
  })]);
 }catch(e){
  if(probe)return phase+(Number.isInteger(e.code)&&e.code>=200&&e.code<=599?'_'+e.code:expired?'_timeout':'_error');
  if(e.code>=500&&e.code<600)return 'failed';
  if(e.code>=400&&e.code<500)return 'retry';
  return submitted?'uncertain':'retry';
 }finally{
  clearTimeout(timer);
  try{stream?.release();}catch{}
  try{socket?.close().catch(()=>{});}catch{}
 }
}

// Only called by scheduled(). The signed command contains no user input.
export async function runMail(env,connect,http=fetch){
 if(env.FRONTEND_ORIGIN!==productionOrigin||
    ['API','PUBLIC_API','DATA_INTAKE','DATA_PROCESSING'].some(k=>env['TALAWORKS_WORKER_'+k+'_REVIEWED']!=='true'))return;
 return runQueue(env,connect,http,productionOrigin,false);
}

// Independent scheduled process. No HTTP trigger or Worker bindings.
export async function runStandaloneMail(env,connect,http=fetch){
 if(env.TALAWORKS_MAIL_DISPATCH_ENABLED!=='true')return;
 const site=new URL(env.FRONTEND_ORIGIN);
 if(site.protocol!=='https:'||site.origin!==env.FRONTEND_ORIGIN||env.TALAWORKS_MAIL_DISPATCH_REVIEWED!=='true')
  throw Error('Notification configuration invalid');
 return runQueue(env,connect,http,site.origin,true);
}

async function runQueue(env,connect,http,origin,strict){
 const config=mailConfig(env);
 if(!config||
    !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(env.SUPABASE_URL)||
    !env.SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_')||!/^[0-9a-f]{64}$/.test(env.TALAWORKS_OWNER_FILE_PROOF)){
  if(strict)throw Error('Notification configuration invalid');
  return;
 }
 async function rpc(command){
  const p_body=JSON.stringify({...command,nonce:randomUUID(),expires:Math.floor(Date.now()/1000)+40});
  const p_mac=createHmac('sha256',Buffer.from(env.TALAWORKS_OWNER_FILE_PROOF,'hex'))
    .update('talaworks-mail-v1\n'+p_body).digest('hex');
  const r=await http(env.SUPABASE_URL+'/rest/v1/rpc/tw_notice_mail_v1',{
   method:'POST',redirect:'manual',cache:'no-store',signal:AbortSignal.timeout(10000),
   headers:{apikey:env.SUPABASE_PUBLISHABLE_KEY,'content-type':'application/json'},body:JSON.stringify({p_body,p_mac})
  });
  if(r.status!==200)throw Error('Mail service unavailable');
  return r.json();
 }
 let scan=await rpc({action:'scan'});
 if(scan.status==='paused')return;
 if(scan.status==='verify'){
  // Authenticate without an envelope or message before enabling delivery.
  const outcome=await deliver(config,null,connect);
  if(outcome!=='verified'){
   await rpc({action:'verify_failed',outcome});
   throw Error('SMTP verification failed');
  }
  if((await rpc({action:'verified'})).status!=='ready')throw Error();
  scan=await rpc({action:'scan'});
 }
 if(scan.status!=='scanned')throw Error();
 for(let i=0;i<8;i++){
  const item=await rpc({action:'claim'});
  if(item.status==='idle')return;
  if(item.status!=='sending'||!uuid(item.job)||!uuid(item.token))throw Error();
  const result=await deliver(config,item,connect,18000,(notice,from)=>formatNotice(notice,from,origin));
  if((await rpc({action:'finish',job:item.job,token:item.token,result})).status!=='recorded')throw Error();
  if(strict&&result!=='accepted')throw Error('Notification delivery '+result);
  if(result!=='accepted')console.warn('Notification delivery',result);
  if(result==='retry'||result==='uncertain')return;
 }
}

export {mailConfig,mailbox};
