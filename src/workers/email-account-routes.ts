export function emailAccountRoute(path:string,env:Record<string,unknown>){
 if(['/api/v1/auth/register','/api/v1/auth/verify-email','/api/v1/auth/resend-confirmation'].includes(path)){
  return env.TALAWORKS_WORKER_REGISTRATION_REVIEWED==='true';
 }
 return ['/api/v1/auth/request-recovery','/api/v1/auth/reset-password'].includes(path)
  && env.TALAWORKS_WORKER_RECOVERY_REVIEWED==='true';
}
