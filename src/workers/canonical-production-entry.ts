// Production source boundary after the user-session architecture decision.
// The old machine-password candidate is retained as historical implementation
// only. Never compose or activate it from this entrypoint. A new explicitly
// integrated user-session storage runtime must replace this export later.
export {default} from './compatibility-entry.ts';
