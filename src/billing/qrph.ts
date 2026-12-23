// Annual checkout supports one hosted method. Never silently substitute a
// default when the operator has omitted or changed the reviewed setting.
const methods=Object.freeze(['qrph'] as const);
export const qrPhMinimumCentavos=100;

export function annualMethods(setting:unknown){
 if(setting!==methods[0])throw Error('ANNUAL_BILLING_UNAVAILABLE');
 return methods;
}

export function isQrPhOnly(value:unknown){
 return Array.isArray(value)&&value.length===1&&value[0]===methods[0];
}

export function isQrPhSource(source:unknown){
 return !!source&&typeof source==='object'&&!Array.isArray(source)&&
  'type' in source&&source.type===methods[0];
}
