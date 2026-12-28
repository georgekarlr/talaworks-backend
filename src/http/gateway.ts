import {createSupabaseHttp} from './supabase-http.ts';
export class ApiError extends Error {
  status: number;
  code: string;
  constructor(status: number, code: string) {
    super(code); this.status = status; this.code = code;
  }
}
export interface OnlineConfig { dashboardReadsEnabled?: boolean; approvalRulePublicationEnabled?: boolean; deviceSessionsEnabled?:boolean; organizationRoutesReviewed?: boolean; url: string; publishableKey: string; allowedOrigin?: string; credentialConfig?: import('./credentials.ts').CredentialConfig; registrationEnabled?: boolean; renewalEnabled?: boolean; recoveryEnabled?: boolean; groupDirectoryEnabled?: boolean; groupIntakeSettingsEnabled?: boolean; dataIntakeEnabled?: boolean; dataProcessingEnabled?: boolean; receivedPagesEnabled?: boolean; receivedClosureEnabled?: boolean; applicantPagesEnabled?: boolean; repeatStatusEnabled?: boolean; receiptLookupEnabled?: boolean; attachmentPlanningEnabled?: boolean; attachmentPagesEnabled?: boolean; draftAttachmentPagesEnabled?: boolean; multipartHttpEnabled?: boolean; staffMultipartHttpEnabled?: boolean }
export interface SessionUser { id: string; email: string }
type Fetch = typeof fetch;
const validRefreshToken = (token: unknown): token is string =>
  typeof token === 'string' && /^[!-~]{1,2048}$/.test(token);
type CanonicalBinding = { principalId: string; sessionId: string; identityId: string; issuer: string };
export function createGateway(config: OnlineConfig, fetcher: Fetch = fetch) {
  const transport = createSupabaseHttp(config, fetcher);
  async function request(path: string, token: string | undefined, body?: unknown, method: 'GET' | 'POST' | 'PUT' = body === undefined ? 'GET' : 'POST') {
    let response: Response;
    try {
      response = await transport(path, token, body, method);
    } catch { throw new ApiError(503, 'SERVICE_UNAVAILABLE'); }
    const value = await response.json().catch(() => null);
    if (!response.ok) {
      if ((path === '/auth/v1/signup' || path === '/auth/v1/resend') && ['user_already_exists','email_exists'].includes(value?.error_code ?? value?.code)) return { duplicate: true };
      if (path === '/auth/v1/recover' && ['user_not_found','email_not_confirmed'].includes(value?.error_code ?? value?.code)) return {};
      if (response.status === 429) throw new ApiError(429, 'TRY_AGAIN_LATER');
      if (response.status === 401) throw new ApiError(401, 'SIGN_IN_REQUIRED');
      if (response.status === 403 || value?.code === '42501') throw new ApiError(403, 'ACCESS_DENIED');
      if (value?.code === '23505' || value?.code === '40001' || response.status === 409) throw new ApiError(409, 'CONFLICT_REFRESH_AND_RETRY');
      if (value?.code === '22023' || value?.code === '23514') throw new ApiError(400, 'INVALID_REQUEST');
      throw new ApiError(response.status >= 500 || response.status === 404 ? 503 : 400, response.status >= 500 || response.status === 404 ? 'SERVICE_UNAVAILABLE' : 'REQUEST_FAILED');
    }
    return value;
  }
  async function verifiedProviderUser(token: string) {
    const u = await request('/auth/v1/user', token);
    if (!u?.id || u.is_anonymous || !u.email || !u.email_confirmed_at) throw new ApiError(403, 'VERIFIED_ACCOUNT_REQUIRED');
    return u;
  }
  async function verify(token: string): Promise<SessionUser> {
    const u = await verifiedProviderUser(token);
    return { id: u.id, email: u.email };
  }
  async function canonical(accessToken: string) {
    const user = await verify(accessToken);
    const details = await request('/rest/v1/rpc/tw_c2_session', accessToken, {});
    if (!details || details.principal?.principalId !== user.id ||
        details.session?.principalId !== user.id || !Array.isArray(details.identities) || !details.identities.length) {
      throw new ApiError(503,'SERVICE_UNAVAILABLE');
    }
    return {user, principal:details.principal, session:details.session, identities:details.identities};
  }
  function binding(details: Awaited<ReturnType<typeof canonical>>) {
    if (typeof details.session?.sessionId !== 'string' || !details.session.sessionId ||
        details.session.authMethod !== 'native_tala') throw new ApiError(503,'SERVICE_UNAVAILABLE');
    const {activeIdentityId, providerIssuer} = details.session;
    const matches = details.identities.filter((i: unknown) =>
      i && typeof i === 'object' && 'identityId' in i && i.identityId === activeIdentityId);
    const identity = matches[0];
    if (typeof activeIdentityId !== 'string' || !activeIdentityId ||
        typeof providerIssuer !== 'string' || !providerIssuer ||
        matches.length !== 1 || identity.principalId !== details.user.id ||
        identity.issuer !== providerIssuer || identity.providerKind !== 'native_tala' ||
        identity.status !== 'active' || details.principal.accountState !== 'active') {
      throw new ApiError(503,'SERVICE_UNAVAILABLE');
    }
    return {principalId:details.user.id, sessionId:details.session.sessionId,
      identityId:activeIdentityId, issuer:providerIssuer};
  }
  function renewalBinding(details: Awaited<ReturnType<typeof canonical>>): CanonicalBinding {
    const actor = binding(details);
    const {activeIdentityId, providerIssuer} = details.session;
    const matches = details.identities.filter((i: unknown) =>
      i && typeof i === 'object' && 'identityId' in i && i.identityId === activeIdentityId);
    const identity = matches[0];
    if (typeof activeIdentityId !== 'string' || !activeIdentityId ||
        typeof providerIssuer !== 'string' || !providerIssuer ||
        matches.length !== 1 || identity.principalId !== details.user.id ||
        identity.issuer !== providerIssuer || identity.providerKind !== 'native_tala' ||
        identity.status !== 'active' || details.principal.accountState !== 'active') {
      throw new ApiError(503,'SERVICE_UNAVAILABLE');
    }
    return {...actor,identityId:activeIdentityId,issuer:providerIssuer};
  }
  async function finishSession(value: any, renewal: boolean, expected?: CanonicalBinding, oldRefresh?: string) {
    const accessToken = value?.access_token;
    if (typeof accessToken !== 'string' || !accessToken) throw new ApiError(503,'SERVICE_UNAVAILABLE');
    try {
      const details = await canonical(accessToken);
      if (!Number.isFinite(value.expires_in) || value.expires_in <= 0) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      if (renewal) {
        const next = renewalBinding(details);
        if (expected && (next.principalId !== expected.principalId || next.sessionId !== expected.sessionId ||
            next.identityId !== expected.identityId || next.issuer !== expected.issuer)) {
          throw new ApiError(401,'SIGN_IN_REQUIRED');
        }
        if (!validRefreshToken(value.refresh_token) || value.refresh_token === oldRefresh) {
          throw new ApiError(401,'SIGN_IN_REQUIRED');
        }
      }
      return {accessToken,expiresIn:value.expires_in as number,...details,
        ...(renewal ? {refreshToken:value.refresh_token as string,renewalVersion:1 as const} : {})};
    } catch (error) {
      await request('/auth/v1/logout?scope=local', accessToken, {}).catch(() => {});
      throw error;
    }
  }
  // Local concurrency protection only; provider rotation and future distributed controls
  // remain necessary. Never store refresh tokens in this set.
  const renewing = new Set<string>();
  // Only canonical access-token bindings or authenticated device cookies reach this function.
  async function rotateBoundSession(expected:CanonicalBinding,refreshToken:string){
      if(config.renewalEnabled!==true||!validRefreshToken(refreshToken)) throw new ApiError(401,'SIGN_IN_REQUIRED');
      if (renewing.has(expected.sessionId)) throw new ApiError(409,'CONFLICT_REFRESH_AND_RETRY');
      if (renewing.size >= 1024) throw new ApiError(429,'TRY_AGAIN_LATER');
      renewing.add(expected.sessionId);
      try {
        let value: any;
        try {
          value = await request('/auth/v1/token?grant_type=refresh_token', undefined, {refresh_token:refreshToken});
        } catch (e) {
          if (e instanceof ApiError && e.status < 500 && e.status !== 429) throw new ApiError(401,'SIGN_IN_REQUIRED');
          throw e;
        }
        return await finishSession(value,true,expected,refreshToken);
      } finally { renewing.delete(expected.sessionId); }
  }
  return {
    rotateBoundSession,
    verify,
    async verifiedTransferActor(token:string){
      const {principalId,sessionId}=binding(await canonical(token));
      return {principalId,sessionId};
    },
    async signIn(email: string, password: string, requestRenewal = false) {
      let value: any;
      try { value = await request('/auth/v1/token?grant_type=password', undefined, { email, password }); }
      catch (e) { if (e instanceof ApiError && e.status < 500 && e.status !== 429) throw new ApiError(401, 'SIGN_IN_FAILED'); throw e; }
      if (!value?.access_token) throw new ApiError(401, 'SIGN_IN_FAILED');
      return finishSession(value, config.renewalEnabled === true && requestRenewal);
    },
    async refresh(accessToken: string, refreshToken: unknown) {
      if (config.renewalEnabled !== true) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      if (!validRefreshToken(refreshToken)) throw new ApiError(400,'INVALID_REQUEST');
      // Derive binding from the still-valid old access token and authoritative database
      // session, not from client-supplied principal/session IDs or unverified JWT claims.
      const expected = renewalBinding(await canonical(accessToken));
      return rotateBoundSession(expected,refreshToken);
    },
    async requestRecovery(email: string) {
      if (config.recoveryEnabled !== true) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      await request('/auth/v1/recover', undefined, {email});
      // No account-existence or provider metadata in the response.
      return {status:'recovery_requested' as const};
    },
    async resetPassword(email: string, code: string, password: string) {
      if (config.recoveryEnabled !== true) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      if (password.length < 12 || Buffer.byteLength(password,'utf8') > 72) throw new ApiError(400,'PASSWORD_POLICY');
      if (!/^\d{6,10}$/.test(code)) throw new ApiError(400,'RECOVERY_FAILED');
      let result: any;
      try { result = await request('/auth/v1/verify', undefined, {type:'recovery',email,token:code}); }
      catch(e) {
        if (e instanceof ApiError && e.status < 500 && e.status !== 429) throw new ApiError(400,'RECOVERY_FAILED');
        throw e;
      }
      const token=result?.access_token;
      if(typeof token!=='string'||!token)throw new ApiError(400,'RECOVERY_FAILED');
      try {
        const u=await verifiedProviderUser(token);
        // MFA recovery and external identity account recovery are separate, unsupported flows.
        if(typeof u.email!=='string'||u.email.toLowerCase()!==email.toLowerCase()||
           (u.factors!==undefined&&(!Array.isArray(u.factors)||u.factors.length>0)))throw new ApiError(400,'RECOVERY_FAILED');
        const details=await canonical(token);
        if(details.user.id!==u.id||details.session.authMethod!=='native_tala')throw new ApiError(400,'RECOVERY_FAILED');
        let updated:any;
        try { updated=await request('/auth/v1/user',token,{password},'PUT'); }
        catch(e) {
          // An interrupted update may have committed. Do not repeat the consumed OTP.
          if(e instanceof ApiError&&e.status>=500){
            await request('/auth/v1/logout?scope=global',token,{}).catch(()=>{});
            throw new ApiError(503,'RECOVERY_OUTCOME_UNKNOWN');
          }
          throw e;
        }
        if(updated?.id!==u.id){
          await request('/auth/v1/logout?scope=global',token,{}).catch(()=>{});
          throw new ApiError(503,'RECOVERY_OUTCOME_UNKNOWN');
        }
        const globalSignOutConfirmed=await request('/auth/v1/logout?scope=global',token,{}).then(()=>true,()=>false);
        // Password change may succeed even if global logout cannot be confirmed.
        return {status:'password_updated' as const,globalSignOutConfirmed};
      }finally{
        // Recovery sessions must never be delivered to the browser; local cleanup is best effort.
        await request('/auth/v1/logout?scope=local',token,{}).catch(()=>{});
      }
    },
    async register(email: string, password: string) {
      if (!config.registrationEnabled) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      if (password.length < 12 || Buffer.byteLength(password,'utf8') > 72) throw new ApiError(400,'PASSWORD_POLICY');
      const result = await request('/auth/v1/signup', undefined, { email, password });
      // Auto-confirm must be disabled: never expose a signup session or claim verification.
      if (result?.access_token || result?.session?.access_token) {
        const token = result?.access_token ?? result?.session?.access_token;
        await request('/auth/v1/logout?scope=local', token, {}).catch(() => {});
        throw new ApiError(503,'SERVICE_UNAVAILABLE');
      }
      if (!result || (!result.id && !result.user?.id && !result.duplicate)) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      return { status:'verification_required' as const };
    },
    async resendConfirmation(email: string) {
      if (!config.registrationEnabled) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      try { await request('/auth/v1/resend', undefined, { type:'signup', email }); }
      catch(e) {
        // Do not reveal account existence; provider rate limits and transport failures remain visible.
        if (!(e instanceof ApiError) || e.status !== 400) throw e;
      }
      return { status:'verification_required' as const };
    },
    async verifyEmail(email: string, code: string) {
      if (!config.registrationEnabled) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      let result: any;
      try { result = await request('/auth/v1/verify', undefined, { type:'email', email, token:code }); }
      catch(e) { if (e instanceof ApiError && e.status < 500 && e.status !== 429) throw new ApiError(400,'VERIFICATION_FAILED'); throw e; }
      if (!result?.access_token) throw new ApiError(400,'VERIFICATION_FAILED');
      try { await verify(result.access_token); }
      finally { await request('/auth/v1/logout?scope=local',result.access_token,{}).catch(()=>{}); }
      // Verification is not a TalaWorks sign-in. Require fresh encrypted password sign-in.
      return { status:'verified' as const };
    },
    async signOut(token: string) { await request('/auth/v1/logout?scope=local', token, {}); },
    async ready() { return await request('/rest/v1/rpc/tw_c2_version', undefined, {}) === 'c2.1'; },
    async publicRpc(name: 'tw_c2_annual_prices' | 'tw_c2_issue_challenge' | 'tw_c2_consume_challenge', input: Record<string, unknown>) {
      return request('/rest/v1/rpc/' + name, undefined, input);
    },
    async rpc(name: string, token: string, input: Record<string, unknown> = {}) {
      return request('/rest/v1/rpc/' + name, token, input);
    },
  };
}
export type OnlineGateway = ReturnType<typeof createGateway>;
