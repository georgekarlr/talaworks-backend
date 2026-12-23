// A synthetic verified account for HTTP tests that require a bound transfer actor.
export function nativeSession(principalId:string,sessionId:string){
 const identityId='fixture-native',issuer='talaworks://auth';
 return {
  principal:{principalId,accountState:'active'},
  session:{principalId,sessionId,authMethod:'native_tala',activeIdentityId:identityId,providerIssuer:issuer},
  identities:[{principalId,identityId,issuer,providerKind:'native_tala',status:'active'}]
 };
}
