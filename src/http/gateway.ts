export class ApiError extends Error {
  status: number;
  code: string;
  constructor(status: number, code: string) {
    super(code); this.status = status; this.code = code;
  }
}
export interface OnlineConfig { url: string; publishableKey: string; allowedOrigin?: string; credentialConfig?: import('./credentials.ts').CredentialConfig; registrationEnabled?: boolean }
export interface SessionUser { id: string; email: string }
type Fetch = typeof fetch;
export function createGateway(config: OnlineConfig, fetcher: Fetch = fetch) {
  const url = new URL(config.url);
  if (url.protocol !== 'https:' && !(url.protocol === 'http:' && ['127.0.0.1','localhost'].includes(url.hostname))) throw new Error('Invalid auth service URL');
  if (url.username || url.password || url.search || url.hash) throw new Error('Invalid auth service URL');
  const base = url.href.replace(/\/$/, '');
  if (!config.publishableKey || config.publishableKey.startsWith('sb_secret_')) throw new Error('Use a publishable or legacy anonymous key, not a privileged key');
  // Legacy JWT keys must be anonymous, never service_role.
  if (config.publishableKey.split('.').length === 3) {
    try {
      const claims = JSON.parse(Buffer.from(config.publishableKey.split('.')[1], 'base64url').toString());
      if (claims.role !== 'anon') throw new Error();
    } catch { throw new Error('Use an anonymous legacy key'); }
  }
  async function request(path: string, token: string | undefined, body?: unknown) {
    let response: Response;
    try {
      response = await fetcher(base + path, {
        method: body === undefined ? 'GET' : 'POST',
        headers: { apikey: config.publishableKey, ...(token ? { authorization: 'Bearer ' + token } : {}), 'content-type': 'application/json' },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
        signal: AbortSignal.timeout(10000), redirect: 'error',
      });
    } catch { throw new ApiError(503, 'SERVICE_UNAVAILABLE'); }
    const value = await response.json().catch(() => null);
    if (!response.ok) {
      if ((path === '/auth/v1/signup' || path === '/auth/v1/resend') && ['user_already_exists','email_exists'].includes(value?.error_code ?? value?.code)) return { duplicate: true };
      if (response.status === 429) throw new ApiError(429, 'TRY_AGAIN_LATER');
      if (response.status === 401) throw new ApiError(401, 'SIGN_IN_REQUIRED');
      if (response.status === 403 || value?.code === '42501') throw new ApiError(403, 'ACCESS_DENIED');
      if (value?.code === '23505' || value?.code === '40001' || response.status === 409) throw new ApiError(409, 'CONFLICT_REFRESH_AND_RETRY');
      if (value?.code === '22023' || value?.code === '23514') throw new ApiError(400, 'INVALID_REQUEST');
      throw new ApiError(response.status >= 500 || response.status === 404 ? 503 : 400, response.status >= 500 || response.status === 404 ? 'SERVICE_UNAVAILABLE' : 'REQUEST_FAILED');
    }
    return value;
  }
  async function verify(token: string): Promise<SessionUser> {
    const u = await request('/auth/v1/user', token);
    if (!u?.id || u.is_anonymous || !u.email || !u.email_confirmed_at) throw new ApiError(403, 'VERIFIED_ACCOUNT_REQUIRED');
    return { id: u.id, email: u.email };
  }
  return {
    verify,
    async signIn(email: string, password: string) {
      let value: any;
      try { value = await request('/auth/v1/token?grant_type=password', undefined, { email, password }); }
      catch (e) { if (e instanceof ApiError && e.status < 500 && e.status !== 429) throw new ApiError(401, 'SIGN_IN_FAILED'); throw e; }
      if (!value?.access_token) throw new ApiError(401, 'SIGN_IN_FAILED');
      // Never return a provider session unless the canonical TalaWorks bootstrap succeeds.
      const accessToken = value.access_token;
      if (typeof accessToken !== 'string' || !accessToken) throw new ApiError(503,'SERVICE_UNAVAILABLE');
      try {
        const user = await verify(accessToken);
        const details = await request('/rest/v1/rpc/tw_c2_session', accessToken, {});
        if (!details || details.principal?.principalId !== user.id ||
            details.session?.principalId !== user.id || !Array.isArray(details.identities) || !details.identities.length ||
            !Number.isFinite(value.expires_in) || value.expires_in <= 0) throw new ApiError(503,'SERVICE_UNAVAILABLE');
        // No refresh token, no persistence in browser, no private provider metadata.
        return { accessToken, expiresIn: value.expires_in as number, user, principal: details.principal, session: details.session, identities: details.identities };
      } catch (error) {
        // Best-effort provider cleanup must not mask the original failure or expose tokens.
        await request('/auth/v1/logout?scope=local', accessToken, {}).catch(() => {});
        throw error;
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
    async publicRpc(name: 'tw_c2_issue_challenge' | 'tw_c2_consume_challenge', input: Record<string, unknown>) {
      return request('/rest/v1/rpc/' + name, undefined, input);
    },
    async rpc(name: string, token: string, input: Record<string, unknown> = {}) {
      return request('/rest/v1/rpc/' + name, token, input);
    },
  };
}
export type OnlineGateway = ReturnType<typeof createGateway>;
