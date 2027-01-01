import {createServer} from 'node:http';
import {once} from 'node:events';
import {randomUUID,createHash} from 'node:crypto';
import {generateKeyPair,SignJWT,exportJWK} from 'jose';
import {openProvider} from '../src/bridge/provider.ts';
import {connectPartner} from '../src/bridge/partner.ts';

// Isolated authorization server. The injected transport maps only this exact
// test origin to loopback. Production clients use normal HTTPS and pinned URLs.
export async function providerFixture(registry,scope,role,permissions,subject,partnerTransport=registry.api,managed=false){
  const clientId=randomUUID(),password=randomUUID(),integrationId=randomUUID();
  const issuer='https://issuer.invalid/'+integrationId;
  const redirectUri='https://portal.invalid/complete';
  const endpoints={authorization:issuer+'/authorize',token:issuer+'/token',jwks:issuer+'/keys'};
  const broker=await generateKeyPair('ES256',{extractable:managed}),client=await generateKeyPair('ES256');
  const tenant='office';
  const authority={keys:await generateKeyPair('ES256'),kid:randomUUID(),claims:{},metadata:{},exchanges:0};
  const {db,access,now,seconds}=registry;
  const codes=new Map();
  const server=createServer(async(req,res)=>{
    function reply(body,status=200){res.writeHead(status,{'content-type':'application/json'});res.end(JSON.stringify(body));}
    try{
      const url=new URL(req.url,issuer);
      const endpoint=url.origin+url.pathname;
      if(endpoint===issuer+'/.well-known/openid-configuration')return reply({issuer,
        authorization_endpoint:endpoints.authorization,token_endpoint:endpoints.token,jwks_uri:endpoints.jwks,
        response_types_supported:['code'],id_token_signing_alg_values_supported:['ES256'],
        code_challenge_methods_supported:['S256'],token_endpoint_auth_methods_supported:['client_secret_basic'],
        ...authority.metadata});
      if(endpoint===endpoints.jwks)return reply({keys:[{...await exportJWK(authority.keys.publicKey),kid:authority.kid,alg:'ES256',use:'sig'}]});
      if(endpoint===endpoints.authorization){
        const p=url.searchParams;
        if(p.get('client_id')!==clientId||p.get('redirect_uri')!==redirectUri||p.get('response_type')!=='code'||
          p.get('scope')!=='openid'||p.get('code_challenge_method')!=='S256'||!p.get('nonce')||!p.get('state'))
          return reply({},400);
        const code=randomUUID();
        codes.set(code,{nonce:p.get('nonce'),challenge:p.get('code_challenge')});
        res.writeHead(302,{location:redirectUri+'?'+new URLSearchParams({code,iss:issuer,state:p.get('state')})});
        return res.end();
      }
      if(endpoint===endpoints.token&&req.method==='POST'){
        let input='';
        for await(const chunk of req)input+=chunk;
        const p=new URLSearchParams(input),code=p.get('code'),entry=codes.get(code);
        codes.delete(code);
        if(!entry||req.headers.authorization!=='Basic '+Buffer.from(clientId+':'+password).toString('base64')||
          p.get('redirect_uri')!==redirectUri||p.get('grant_type')!=='authorization_code'||
          createHash('sha256').update(p.get('code_verifier')??'').digest('base64url')!==entry.challenge)return reply({},401);
        authority.exchanges++;
        const at=seconds();
        const token=await new SignJWT({iss:issuer,sub:subject,tid:tenant,aud:clientId,iat:at,exp:at+120,
          auth_time:at,nonce:entry.nonce,email:'same@example.invalid',...authority.claims})
          .setProtectedHeader({alg:'ES256',kid:authority.kid}).sign(authority.keys.privateKey);
        return reply({id_token:token});
      }
      reply({},404);
    }catch{reply({},500);}
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const origin='http://127.0.0.1:'+server.address().port;
  async function send(req){
    if(!req.url.startsWith(issuer+'/'))throw Error('Unexpected provider destination');
    return fetch(origin+new URL(req.url).pathname+new URL(req.url).search,{method:req.method,
      headers:req.headers,body:req.body?await req.text():undefined,redirect:req.redirect,signal:req.signal});
  }
  /** @type {import('../src/bridge/provider.ts').ProviderOptions} */
  const config={access,db,broker,clientId,algorithm:'ES256',tenantClaim:'tid',secret:async()=>password,endpoints,send,
    client:{...scope,role,issuer,tenant,integrationId,redirectUri,audience:access.base,
      permissions,clientKey:await exportJWK(client.publicKey),
      ...(permissions.includes('events')?{webhook:'https://partner.invalid/events'}:{})}};
  const provider=await openProvider(config);
  if(!managed)await provider.register();
  const callback=async(binding,principalId)=>{
    const url=await provider.begin(binding,principalId);
    const response=await send(new Request(url,{redirect:'manual'}));
    if(response.status!==302)throw Error('Authorization failed');
    const location=response.headers.get('location');
    if(!location)throw Error('Missing provider redirect');
    return location;
  };
  async function finish(principalId){
    const binding=randomUUID();
    return provider.finish(binding,await callback(binding,principalId));
  }
  async function enroll(principalId){
    const linked=await finish(principalId);
    if(linked.kind!=='linked')throw Error('Link required');
    return access.admin.grant(integrationId,linked.identityId,permissions,now()+3600000);
  }
  async function connect(){
    const proof=await finish();
    if(proof.kind!=='handoff')throw Error('Handoff required');
    return connectPartner({base:access.base,integrationId,redirectUri,signingKey:client.privateKey,
      ...proof,now,send:partnerTransport});
  }
  return {authority,provider,config,callback,finish,enroll,connect,
    ...(managed?{send,exchange:proof=>connectPartner({base:access.base,integrationId,redirectUri,
      handoff:proof.handoff,nonce:proof.nonce,signingKey:client.privateKey,now,send:partnerTransport})}:{}),
    close(){
    server.closeAllConnections();
    return new Promise(resolve=>server.close(resolve));
  }};
}
