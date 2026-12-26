// Input must match the original guided group deployment manifest.
export function manualModules(source){
 const files={};
 function patch(name, edits=[]){
   let code=source[name];
   if(!code)throw Error('Missing '+name);
   for(const [match,replacement] of edits){
     const found=code.match(match);
     if(!found||found.length!==1)throw Error('Unexpected module structure in '+name+' '+match);
     code=code.replace(match,replacement);
   }
   if(/paymongo|annual-checkout|AnnualCheckoutReader|TALAWORKS_ANNUAL|owner-edge|annual-reader/i.test(code))
     throw Error('Unexpected provider code in '+name);
   files[name]=code;
 }
 patch('annual-base.mjs',[
  [/^import \{paymongoPath,receivePaymongo\} from "\.\/paymongo-webhook\.mjs";\n/gm,''],
  [/^    if \(path === paymongoPath\) return receivePaymongo\(request, bindings\);\n/gm,''],
  [/^export \{AnnualCheckoutReader\} from "\.\/annual-reader\.mjs";\n/gm,'']
 ]);
 patch('storage-adapter.mjs',[
  [/\|annual-checkout\)\(\?:/g,')(?:'],
  [/\|annual-checkout\)\$"/g,')$"'],
  [/if\(s\)return B\(_,200,\{\.\.\.N,checkoutAvailable:!N.paymentReview\}\);/g,''],
  [/if\(ce\[2\]==="annual-checkout"[^\n]{1,700}?\}(?=if\(ce\[2\]==="annual-review")/g,''],
  [/\|\|f&&a.endsWith\("\/annual-checkout"\)&&\(!l\|\|c!==r\|\|t.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED!=="true"\)/g,'']
 ]);
 patch('storage-entry.mjs',[
   [/AnnualCheckoutReader as ae,/g,''],[/ae as AnnualCheckoutReader,/g,''],
   [/import ot,\{compatibilityBaseDispatch as _t\}from"\.\/worker\.mjs"/g,'import ot,{compatibilityBaseDispatch as _t}from"./annual-base.mjs"'],
   [/import\{compatibilityBaseDispatch as se\}from"\.\/worker\.mjs"/g,'import{compatibilityBaseDispatch as se}from"./annual-base.mjs"']
 ]);
 patch('subscriptions-entry.mjs',[[/AnnualCheckoutReader,/g,'']]);
 patch('subscription-handler.mjs');
 patch('device-session.mjs');
 return files;
}
