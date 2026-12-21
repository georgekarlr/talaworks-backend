// Dedicated private authority host. No ordinary API, HTTP bootstrap,
// operator endpoint, scheduled handler, or automatic initialization.
// Deployment requires a separately approved private SQLite namespace.
// The existing production compatibility entrypoint remains untouched.
export {CanonicalRequestAdmissionObject} from './canonical-request-authority.ts';

export default Object.freeze({
 async fetch(_request:Request):Promise<Response>{
  return Response.json({error:'NOT_FOUND'},{status:404,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
 }
});
