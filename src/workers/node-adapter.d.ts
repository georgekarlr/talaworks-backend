// The server and Worker boundary share Node's Request and Response types.
// Limit declarations to the platform imports used by this Node build.
declare module 'cloudflare:node' {
 export function httpServerHandler(server:import('node:http').Server): {
  fetch(request:Request,bindings:unknown,context:unknown):Promise<Response>;
 };
}
declare module 'cloudflare:workers' {
 export const env:Record<string,unknown>;
 export class WorkerEntrypoint {
  protected readonly env:Record<string,unknown>;
 }
}
