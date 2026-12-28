import {accountRequest} from './account-request.mjs';

const directory={
 path:'/api/v1/service-directory',rateKey:'directory:',maxBytes:16384,
 actions:['browse','favorite','manage','appearance','brand','profile','service'],publicAction:'browse',
 rpc:'tw_directory_v1',anonymousRpc:'tw_directory_public_v1',
 valid:(data,body)=>body.action!=='browse'||(Array.isArray(data.items)&&data.items.length<=12&&Array.isArray(data.categories))
};
export const directoryRequest=(request,env,http=fetch)=>accountRequest(directory,request,env,http);
