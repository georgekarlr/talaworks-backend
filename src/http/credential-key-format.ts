// Both representations carry the same unencrypted PKCS#8 DER bytes.
// The explicit single-line encoding avoids dashboard multiline transformations.
export function decodeCredentialKey(input:string){
 const value=input.trim().replace(/\r\n/g,'\n');
 if(!value||value.length>16384)throw Error('Invalid PKCS8 encoding');
 const prefix='pkcs8-base64:';
 let encoded:string;
 if(value.startsWith(prefix)){
  encoded=value.slice(prefix.length);
 }else{
  const match=/^-----BEGIN PRIVATE KEY-----\n([A-Za-z0-9+/=\n]+)\n-----END PRIVATE KEY-----$/.exec(value);
  if(!match)throw Error('Invalid PKCS8 encoding');
  encoded=match[1].replace(/\n/g,'');
 }
 if(!encoded||!(/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(encoded)))throw Error('Invalid PKCS8 encoding');
 const der=Buffer.from(encoded,'base64');
 if(!der.length||der.toString('base64')!==encoded)throw Error('Invalid PKCS8 encoding');
 const pem='-----BEGIN PRIVATE KEY-----\n'+encoded.match(/.{1,64}/g)!.join('\n')+'\n-----END PRIVATE KEY-----';
 return {der,pem};
}
