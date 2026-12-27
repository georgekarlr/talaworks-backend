export type MailSettings={
 SMTP_HOST?:string;SMTP_PORT?:string;SMTP_USER?:string;SMTP_PASSWORD?:string;SMTP_FROM?:string;
};

export function mailbox(value:unknown):value is string{
 return typeof value==='string'&&value.length<=254&&
  /^[a-z0-9_+'%-]+(?:\.[a-z0-9_+'%-]+)*@[a-z0-9-]+(?:\.[a-z0-9-]+)+$/i.test(value);
}

export function mailConfig(env:MailSettings){
 const {SMTP_HOST:hostname,SMTP_PORT,SMTP_USER:user,SMTP_PASSWORD:password,SMTP_FROM:from}=env;
 if(!hostname||!/^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/i.test(hostname)||!['465','587'].includes(SMTP_PORT??'')||
    !mailbox(from)||!user||!password||user.includes('\0')||password.includes('\0'))return;
 return {hostname,port:Number(SMTP_PORT),user,password,from};
}
