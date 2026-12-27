async function submit(call,transport,scope,job){
 if(!job.id)return job.result||'idle';
 let outcome='uncertain';
 try{outcome=await transport.send(job)}catch{/* A lost acknowledgement cannot safely be retried. */}
 const result=await call({scope,op:'finish',id:job.id,lease:job.lease,outcome});
 return result.result;
}

export async function settings(call,transport,scope,actor,policy,input){
 const {command,channel,endpoint}=input;
 if(!['status','on','off','clear','test'].includes(String(command))||
    (command!=='status'&&channel!=='email'&&channel!=='push'))throw Error('Unknown channel');
 const action=(op)=>call({scope,actor,policy,op,channel,endpoint:typeof endpoint==='string'?endpoint:null});
 if(command==='off'||command==='clear')await action(command);
 const config=await transport.capabilities();
 const emailEnabled=policy.email_enabled===true&&config.email;
 const pushEnabled=policy.push_enabled===true&&!!config.key;
 let outcome;
 if(command==='on'||command==='test'){
  if(channel==='email'?!emailEnabled:!pushEnabled||typeof endpoint!=='string'||!await transport.valid(endpoint))throw Error('Channel unavailable');
  const result=await action(command);
  if(command==='test')outcome=await submit(call,transport,scope,result);
 }
 const status=await action('status');
 return {...status,outcome,emailEnabled,pushEnabled,key:config.key};
}

export async function dispatch(call,transport,observe){
 const due=await call({op:'due'});
 for(const scope of due){
  try{
   for(let n=0;n<3;n++){
    const policy=await observe(scope);
    if(!policy?.scan)break;
    const job=await call({op:'claim',scope,policy});
    if(!job.id)break;
    await submit(call,transport,scope,job);
   }
  }catch{console.warn('Subscription delivery deferred')}
 }
}
