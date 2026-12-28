// The same SMTP conversation runs over Node sockets and Worker sockets.
// Supply the system trust store by default. Tests use a temporary loopback CA.
import {connect as tcp} from 'node:net';
import {connect as tls} from 'node:tls';
import {runStandaloneMail} from '../../deployment/application-email/mail.mjs';

export function nodeMailConnect({hostname,port},{secureTransport},ca){
 const secure={servername:hostname,minVersion:'TLSv1.2',rejectUnauthorized:true,...(ca?{ca}:{})};
 const wrap=(socket,encrypted)=>{
  let reader,detached=false;
  const opened=new Promise((resolve,reject)=>{
   socket.once(encrypted?'secureConnect':'connect',resolve);
   socket.once('error',reject);
   socket.once('close',()=>reject(Error('Connection closed')));
  });
  const data=chunk=>{reader.enqueue(chunk);socket.pause()};
  const end=()=>{if(!detached){detached=true;reader.close()}};
  const failure=()=>{if(!detached){detached=true;reader.error(Error('Connection lost'))}};
  socket.pause();
  const readable=new ReadableStream({
   start(c){reader=c;socket.on('data',data);socket.on('end',end);socket.on('close',end);socket.on('error',failure)},
   pull(){socket.resume()},
   cancel(){socket.destroy()}
  },{highWaterMark:0});
  const writable=new WritableStream({
   write(bytes){
    if(detached||socket.destroyed)throw Error('Connection closed');
    return new Promise((resolve,reject)=>socket.write(bytes,e=>e?reject(e):resolve()));
   }
  });
  return {
   opened,readable,writable,
   startTls(){
    if(detached||encrypted||readable.locked||writable.locked||socket.readableLength)throw Error('Unexpected TLS transition');
    detached=true;
    socket.off('data',data);socket.off('end',end);socket.off('close',end);socket.off('error',failure);
    return wrap(tls({...secure,socket}),true);
   },
   async close(){socket.destroy()}
  };
 };
 if(secureTransport==='on')return wrap(tls({...secure,host:hostname,port}),true);
 if(secureTransport==='starttls')return wrap(tcp({host:hostname,port}),false);
 throw Error('Encrypted SMTP required');
}

export async function dispatchMail(env,connect=nodeMailConnect,http=fetch,emit=row=>console.error(JSON.stringify(row))){
 if(env.TALAWORKS_MAIL_DISPATCH_ENABLED!=='true')return;
 try{
  await runStandaloneMail(env,connect,http);
  emit({service:'talaworks-mail',event:'tick',alerts:[]});
 }catch{
  emit({service:'talaworks-mail',event:'tick',alerts:['dispatch_failure']});
  throw Error('Notification cycle unavailable');
 }
}
