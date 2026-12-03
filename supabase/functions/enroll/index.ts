import { createClient } from "npm:@supabase/supabase-js@2.49.4";
const headers = {"Access-Control-Allow-Origin":"https://maddoxfreeman159-art.github.io","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Content-Type":"application/json"};
Deno.serve(async req=>{
 const reply=(status:number,value:unknown)=>new Response(JSON.stringify(value),{status,headers});
 if(req.method==="OPTIONS") return reply(200,{});
 if(req.method!=="POST") return reply(405,{error:"Use POST"});
 try {
 const {token,password,name,accepted,version}=await req.json();
 if(typeof token!=="string"||!/^[a-f0-9]{64}$/.test(token))return reply(400,{error:"Open the full invitation link from your host."});
 if(typeof password!=="string"||password.length<6||password.length>12)return reply(400,{error:"Choose a password of 6–12 characters."});
 if(typeof name!=="string"||!name.trim()||name.trim().length>40)return reply(400,{error:"Enter a player name of 1–40 characters."});
 if(accepted!==true||version!=="1")return reply(400,{error:"Check the box to accept the recreational-use agreement."});
 const url=Deno.env.get("SUPABASE_URL")!;
 const admin=createClient(url,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data:valid,error}=await admin.rpc("fc_guest_invite_valid",{token});
 if(error){console.error("Invitation validation failed",error.code);return reply(503,{error:"Could not check the invitation. Please try again."});}
 if(!valid)return reply(403,{error:"This invitation has expired, was revoked, or has already been used. Ask the host for a new link."});
 const {data:taken,error:nameError}=await admin.rpc("fc_guest_name_taken",{player_name:name});
 if(nameError)return reply(503,{error:"Could not check the player name. Please try again."});
 if(taken)return reply(409,{error:"That name is already taken. Choose another player name."});
 // One identity per unguessable invitation. Unique email prevents concurrent creation.
 const digest=new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(token)));
 const handle=Array.from(digest.slice(0,12),x=>x.toString(16).padStart(2,"0")).join("");
 const email=handle+"@friends-casino.invalid";
 const {data:created,error:createError}=await admin.auth.admin.createUser({email,password,email_confirm:true});
 if(createError||!created.user){
  console.error("Account creation failed",createError?.code);
  return reply(409,{error:"Could not create an account with this link. Ask the host for a fresh invitation."});
 }
 const guest=createClient(url,Deno.env.get("SUPABASE_ANON_KEY")!,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data,error:login}=await guest.auth.signInWithPassword({email,password});
 if(login||!data.session){await admin.auth.admin.deleteUser(created.user.id);return reply(400,{error:"Could not establish account"});}
 const {error:claim}=await guest.rpc("fc_redeem",{token,player_name:name.trim(),accepted,agreement_version:version});
 if(claim){
  await admin.auth.admin.deleteUser(created.user.id);
  if(claim.code==="FC001")return reply(409,{error:"That name is already taken. Choose another player name."});
  return reply(409,{error:"Invitation unavailable"});
 }
 return reply(200,{handle,access_token:data.session.access_token,refresh_token:data.session.refresh_token});
 }catch(error){console.error("Enrollment request failed",error instanceof Error?error.name:"unknown");return reply(400,{error:"Could not read the enrollment request. Reload your invitation and try again."});}
});
