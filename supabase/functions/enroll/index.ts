import { createClient } from "npm:@supabase/supabase-js@2.49.4";
const headers = {"Access-Control-Allow-Origin":"https://maddoxfreeman159-art.github.io","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Content-Type":"application/json"};
Deno.serve(async req=>{
 const reply=(status:number,value:unknown)=>new Response(JSON.stringify(value),{status,headers});
 if(req.method==="OPTIONS") return reply(200,{});
 if(req.method!=="POST") return reply(405,{error:"Use POST"});
 try {
 const {token,password,name,accepted,version}=await req.json();
 if(!/^[a-f0-9]{64}$/.test(token)||typeof password!=="string"||password.length<12||password.length>72||typeof name!=="string"||!name.trim()||name.trim().length>40||accepted!==true||version!=="1")return reply(400,{error:"Enter your name, a password of 12–72 characters, and accept the agreement."});
 const url=Deno.env.get("SUPABASE_URL")!;
 const admin=createClient(url,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data:valid,error}=await admin.rpc("fc_guest_invite_valid",{token});
 if(error||!valid)return reply(403,{error:"Invitation unavailable"});
 // One identity per unguessable invitation. Unique email prevents concurrent creation.
 const digest=new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(token)));
 const handle=Array.from(digest.slice(0,12),x=>x.toString(16).padStart(2,"0")).join("");
 const email=handle+"@friends-casino.invalid";
 const {data:created,error:createError}=await admin.auth.admin.createUser({email,password,email_confirm:true});
 if(createError||!created.user)return reply(409,{error:"Account already exists or invitation unavailable"});
 const guest=createClient(url,Deno.env.get("SUPABASE_ANON_KEY")!,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data,error:login}=await guest.auth.signInWithPassword({email,password});
 if(login||!data.session){await admin.auth.admin.deleteUser(created.user.id);return reply(400,{error:"Could not establish account"});}
 const {error:claim}=await guest.rpc("fc_redeem",{token,player_name:name.trim(),accepted,agreement_version:version});
 if(claim){await admin.auth.admin.deleteUser(created.user.id);return reply(409,{error:"Invitation unavailable"});}
 return reply(200,{handle,access_token:data.session.access_token,refresh_token:data.session.refresh_token});
 }catch{return reply(400,{error:"Unable to complete enrollment"});}
});
