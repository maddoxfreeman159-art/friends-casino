const url='https://yceyjuoxdsoetpiojreq.supabase.co',key='sb_publishable_xR1nthxq9CInCAdspFtpGg_DfAi1y3p';
const app=document.querySelector('#app'), notice=document.querySelector('#notice');
const invite=new URLSearchParams(location.hash.slice(1)).get('invite');
if(invite)sessionStorage.setItem('fcInvite',invite);
const client=window.supabase?.createClient(url,key,{auth:{persistSession:true,autoRefreshToken:true}});
let idleCheck=null;
let club={},extras={},lastClub=0,seatingRoomId=null,seatingSnapshot=null;let state,roomId=null,channel,mode='login',draft=[],denom=100,busy=false,refreshing=false,again=false,sentTick='',msgTimer,subscriptionId,chatOpen=false;
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const by=id=>document.getElementById(id), val=id=>by(id)?.value?.trim(),input=(id,label,type='text',value='')=>'<label>'+label+'<input id="'+id+'" type="'+type+'" value="'+esc(value)+'"></label>';
const btn=(cmd,label,extra='',cls='')=>'<button type="button" class="'+cls+'" data-cmd="'+cmd+'" data-value="'+esc(extra)+'">'+label+'</button>';
const denominations=[10,25,50,100,300,500];
const playMoneyFormat=new Intl.NumberFormat('en-US',{style:'currency',currency:'USD',minimumFractionDigits:2,maximumFractionDigits:3});
const playMoney=value=>playMoneyFormat.format(Number(value));
const chipLabel=cents=>cents<100?cents+'¢':'$'+cents/100;
let blackjackBetCents=0,blackjackBetWindow=null;

function chipTray(command, selected){
 return '<div class="row denomination-tray" aria-label="Play chip denominations">'+denominations.map(cents=>btn(command,chipLabel(cents),cents,'chip chip-'+cents+(selected===cents?' chosen':''))).join('')+'</div>';
}
const agreement='<details open><summary>Recreational-use agreement · Version 1</summary><p>Participation is free and strictly for entertainment. All virtual chips have absolutely no monetary value. Chips cannot be purchased, sold, redeemed or exchanged for anything of value. Real-money gambling and side bets are prohibited. No cash prizes or prizes of monetary value are permitted. Tournament winners receive bragging rights only. Violations may result in removal.</p></details><label class="check"><input id="agree" type="checkbox"> I accept this agreement.</label>';
function tell(s){notice.textContent=s;clearTimeout(msgTimer);msgTimer=setTimeout(()=>notice.textContent='',8500)}
async function rpc(name,args={}){const {data,error}=await client.rpc(name,args);if(error)throw Error(error.message);return data}
function entryScreen(title,content){
 return '<section class="member-entry"><div class="salon-photo" aria-hidden="true"></div><div class="entry-form"><img class="club-mark" src="./icons/ace-180.png" alt=""><h1>'+title+'</h1>'+content+'</div></section>';
}
const guestEmailSuffix='@friends-casino.invalid';
let entryMode, signedInHandle=null;

async function signIn(identifier,password){
 if(!identifier||!password)throw Error('Enter your name and password.');
 const normalized=identifier.toLowerCase();
 if(normalized.includes('@')||/^[a-f0-9]{24}$/.test(normalized)){
  const email=normalized.includes('@')?normalized:normalized+guestEmailSuffix;
  const {error}=await client.auth.signInWithPassword({email,password});
  if(error)throw Error(error.code==='invalid_credentials'?'Check your sign-in ID or email and password.':error.message);
  return;
 }
 const response=await fetch(url+'/functions/v1/fc-sign-in',{
  method:'POST',headers:{apikey:key,'Content-Type':'application/json'},
  body:JSON.stringify({name:identifier,password})
 });
 const data=await response.json();
 if(!response.ok)throw Error(data.error||'Could not sign in by name.');
 const {error}=await client.auth.setSession(data);
 if(error)throw Error(error.message);
}

function login(){
 const invited=!!sessionStorage.getItem('fcInvite');
 const currentMode=invited?'invite':'login';
 if(entryMode===currentMode&&by('password'))return;
 entryMode=currentMode;
 const identity=invited?input('name','Player name'):input('login','Player name, sign-in ID, or email','text',localStorage.fcHandle||'').replace('<input ','<input autocomplete="username" autocapitalize="none" spellcheck="false" ');
 const guidance=invited?'<p>Create your casino password (6–12 characters), then accept the invitation.</p>':'<p>Enter your player name and casino password. If you share a name with another member, use your player sign-in ID. New players need a personal invitation.</p>';
 app.innerHTML=entryScreen(invited?'Take your seat':'Member sign-in',guidance+identity+input('password','Password','password').replace('<input ','<input autocomplete="'+(invited?'new-password':'current-password')+'" ')+(invited?agreement:'')+btn(invited?'enroll':'signin',invited?'Accept invitation':'Enter clubhouse'));
}
const standaloneApp=window.matchMedia('(display-mode: standalone)');
let installPrompt;
let installShortcutSeen=localStorage.getItem('fcHomeScreenShortcutSeen')==='yes';

function hideInstallShortcut(){
 installShortcutSeen=true;
 localStorage.setItem('fcHomeScreenShortcutSeen','yes');
 by('home-screen-shortcut')?.remove();
}

window.addEventListener('beforeinstallprompt',event=>{
 if(installShortcutSeen||standaloneApp.matches||navigator.standalone)return;
 event.preventDefault();
 installPrompt=event;
});
window.addEventListener('appinstalled',()=>{
 installPrompt=null;
 hideInstallShortcut();
});

async function saveToHomeScreen(){
 const prompt=installPrompt;
 installPrompt=null;
 hideInstallShortcut();
 if(prompt){
  try{await prompt.prompt();return}catch{/* Fall back to the browser menu. */}
 }
 const appleMobile=/iPhone|iPad|iPod/i.test(navigator.userAgent)||
  (navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1);
 const android=/Android/i.test(navigator.userAgent);
 by('home-screen-instructions').textContent=appleMobile?
  'In Safari, open Share (sometimes under the page menu), then tap Add to Home Screen. Turn on Open as Web App if you see it, then tap Add.':
  android?'Open your browser menu (⋮), choose Add to Home screen or Install app, then confirm.':
  'Look for the Install app icon in the address bar or the install option in your browser menu.';
 by('home-screen-dialog').showModal();
}

function renderOnlineMembers(){
 const online=club.online||[];
 by('online-member-list').innerHTML=online.length?
  '<ul>'+online.map(member=>'<li>'+esc(member.name)+'</li>').join('')+'</ul>':
  '<p>No members are online right now.</p>';
}

function lobbyOverview(){
 const online=club.online||[], tables=state.tables.filter(t=>(t.visible??(club[t.game]!==false))&&t.status!=='finished');
 const balance=playMoney(state.chips);
 const cards=tables.map(t=>{
  const blackjack=t.game==='blackjack', friends=online.filter(p=>p.table===t.name).map(p=>esc(p.name));
  return '<article class="salon-table"><div class="table-photo '+(blackjack?'blackjack-photo':'roulette-photo')+'"></div><div class="table-info"><small>'+esc(t.game.toUpperCase())+' · '+(t.config.rounds?'TOURNAMENT':'CASUAL')+'</small><h3>'+esc(t.name)+'</h3><p>'+t.seated+' of '+t.config.capacity+' seats · '+playMoney(t.config.min)+'–'+playMoney(t.config.max)+' play</p>'+(friends.length?'<p class="seated-friends">'+friends.join(', ')+'</p>':'')+btn('choose-seat','Choose a seat',t.id)+'</div></article>';
 }).join('');
 return '<section class="lobby-showcase" aria-labelledby="clubhouse-heading"><div class="lobby-welcome">'+
  '<h1 id="clubhouse-heading">The Clubhouse</h1></div>'+
  '<div class="lobby-account"><p>'+esc(state.name)+'</p><div class="lobby-balance">'+
  '<small>Play balance</small><strong>'+balance+'</strong></div></div></section>'+
  (installShortcutSeen||standaloneApp.matches||navigator.standalone?'':'<div id="home-screen-shortcut">'+
   btn('save-home-screen','<span aria-hidden="true">＋</span> Save to Home Screen','','secondary')+'</div>')+
  '<div class="floor-title"><h2>Game tables</h2><button type="button" class="secondary online-count" data-cmd="online-members" aria-haspopup="dialog" aria-controls="online-dialog">'+online.length+' online</button></div><div class="salon-tables">'+(cards+goldLobby()+showdownLobby()+pokerLobby()+dropLobby()+diceLobby()+crapsLobby()||'<p>No tables are open.</p>')+'</div>';
}
async function refresh(){
 if(refreshing){again=true;return}refreshing=true;
 try{
 const {data:{session}}=await client.auth.getSession();if(!session){by('online-dialog').close();signedInHandle=null;login();return}
 const email=session.user?.email?.toLowerCase();
 signedInHandle=email?.endsWith(guestEmailSuffix)?email.slice(0,-guestEmailSuffix.length):null;
 if(signedInHandle)localStorage.fcHandle=signedInHandle;
 const previousRoom=roomId;
 try{state=await rpc('fc_view',{rid:roomId})}
 catch(error){
  if(!roomId||error.message!=='Join table first')throw error;
  state=await rpc('fc_view',{rid:null});
 }
 if(previousRoom&&state.member&&state.seat!==previousRoom){
  roomId=null;draft=[];seatingRoomId=null;state.room=null;
  tell('Your seat was released. Choose an open seat to rejoin.');
 }
 if(!state.member)by('online-dialog').close();
 if(state.inactive){app.innerHTML=entryScreen('Membership inactive','<p>Contact the club owner for access.</p>'+btn('logout','Sign out','','secondary'));return}
 if(!state.member){app.innerHTML=entryScreen('Claim your seat',input('name','Player name')+agreement+btn('claim','Accept and enter')+btn('logout','Sign out','','secondary'));return}
 if(!roomId&&state.seat){roomId=state.seat;again=true;return}
 if(Date.now()-lastClub>55000){
  await rpc('fc_heartbeat');
  [club,goldStatus,showdownStatus,pokerPreview]=await Promise.all([rpc('fc_club'),rpc('fc_gold_status'),rpc('fc_showdown_status'),rpc('fc_poker_preview')]);
  lastClub=Date.now();
  if(by('online-dialog').open)renderOnlineMembers();
 }
 if(crapsRound){await pollCraps();return}
 if(diceRound){await pollDice();return}
 if(dropRound){await pollDrop();return}
 if(pokerRound){await pollPoker();return}
 if(showdownMode!==null){await pollShowdown();return}
 if(goldMode!==null){
  if(!busy){
   try{goldRound=await rpc('fc_gold_state',{p_preview:goldMode})}
   catch(error){if(error.message!=='Room unavailable')throw error;goldMode=null;goldRound=null;}
  }
  render();return;
 }
 if(seatingRoomId){await refreshSeating();return}
 if(state.room?.server_time)roomClockOffset=Date.parse(state.room.server_time)-Date.now();
 if(roomId)extras=await rpc('fc_extras',{rid:roomId});render();subscribe();
 }catch(e){tell(e.message)}finally{refreshing=false;if(again){again=false;refresh()}}
}
function subscribe(){if(subscriptionId===roomId)return;if(channel)client.removeChannel(channel);subscriptionId=roomId;if(roomId)channel=client.channel('room-'+roomId).on('postgres_changes',{event:'*',schema:'public',table:'fc_updates',filter:'room_id=eq.'+roomId},()=>refresh()).subscribe()}
async function action(command,payload={},rid=roomId){let round=state.room?.round??state.tables.find(t=>t.id===rid)?.round_no??0;await rpc('fc_act',{rid,command,payload,request_id:crypto.randomUUID(),expected_round:round})}
const red=[1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36];
const wheelEU=[0,32,15,19,4,21,2,25,17,34,6,27,13,36,11,30,8,23,10,5,24,16,33,1,20,14,31,9,22,18,29,7,28,12,35,3,26];
const wheelUS=[0,28,9,26,30,11,7,20,32,17,5,22,34,15,3,24,36,13,1,'00',27,10,25,29,12,8,19,31,18,6,21,33,16,4,23,35,14,2];
const card=n=>'<span class="card '+([1,2].includes(Math.floor(n/13))?'red':'')+'">'+['A','2','3','4','5','6','7','8','9','10','J','Q','K'][n%13]+['♠','♥','♦','♣'][Math.floor(n/13)]+'</span>';
const rouletteSpinMs=10000;
let roomClockOffset=0, spinStartedFrame=null;
const pocketColor=number=>number===0||number==='00'?'green':red.includes(number)?'red':'black';

function rouletteElapsed(room){
 return Date.now()+roomClockOffset-Date.parse(room.spin_started_at);
}

function rouletteWheel(room){
 const order=room.config.american?wheelUS:wheelEU;
 const slice=360/order.length;
 const pockets=order.map((number,index)=>{
  const color=pocketColor(number);
  return '<span class="wheel-pocket pocket-'+color+'" style="--angle:'+((index+.5)*slice)+'deg">'+number+'</span>';
 }).join('');
 const colors=order.map((number,index)=>{
  const color={green:'#176748',red:'#982d2c',black:'#161b1a'}[pocketColor(number)];
  return color+' '+(index*slice)+'deg '+((index+1)*slice-.65)+'deg,#b69258 '+((index+1)*slice-.65)+'deg '+((index+1)*slice)+'deg';
 }).join(',');
 return '<div class="roulette-wheel" aria-label="Numbered roulette wheel"><div class="roulette-track" aria-hidden="true"><div id="roulette-rotor" style="--pockets:conic-gradient('+colors+')">'+pockets+'<div class="wheel-hub"><span>♠</span></div></div><div id="roulette-orbit"><span id="roulette-ball"></span></div></div></div>';
}

function animateRoulette(room){
 if(room?.game!=='roulette'||!room.result)return;
 const order=room.config.american?wheelUS:wheelEU;
 const index=order.map(String).indexOf(room.result);
 if(index<0)return;
 const pocket=(index+.5)*360/order.length;
 const elapsed=room.spin_started_at?Math.max(0,rouletteElapsed(room)):rouletteSpinMs;
 const rotor=by('roulette-rotor'),orbit=by('roulette-orbit'),ball=by('roulette-ball');
 rotor.style.transform='rotate(-720deg)';
 orbit.style.transform='rotate('+(2160+pocket)+'deg)';
 ball.style.top='17.5%';
 if(elapsed>=rouletteSpinMs||matchMedia('(prefers-reduced-motion: reduce)').matches)return;
 const animations=[
  rotor.animate([{transform:'rotate(0deg)'},{transform:'rotate(-720deg)'}],{duration:rouletteSpinMs,easing:'cubic-bezier(.12,.46,.24,1)'}),
  orbit.animate([{transform:'rotate(0deg)'},{transform:'rotate(1540deg)',offset:.46},{transform:'rotate(2030deg)',offset:.73},{transform:'rotate('+(2160+pocket)+'deg)'}],{duration:rouletteSpinMs,easing:'cubic-bezier(.18,.3,.3,1)'}),
  ball.animate([{top:'3%'},{top:'4%',offset:.63},{top:'10%',offset:.82},{top:'15%',offset:.91},{top:'17.5%'}],{duration:rouletteSpinMs})
 ];
 for(const animation of animations)animation.currentTime=elapsed;
}

function roulette(room){
 const spinning=!!room.spin_started_at&&rouletteElapsed(room)<rouletteSpinMs;
 const result=spinning?null:room.result;
 const canStart=!spinning&&room.status==='open'&&roomAllowsNextRound(room)&&['waiting','settled'].includes(room.phase);
 const status=spinning?'Ball in play':result?'Winning number':room.phase==='betting'?'Betting closes in':'Ready to spin';
 spinStartedFrame=spinning?room.spin_started_at:null;
 return '<section class="roulette-room"><div class="roulette-stage"><div class="roulette-status" aria-live="polite"><span>'+status+'</span> <span id="clock"></span>'+(result?'<strong class="result-pocket pocket-'+pocketColor(result==='00'?'00':Number(result))+'">'+esc(result)+'</strong>':'')+'</div>'+rouletteWheel(room)+(canStart?btn('start',result?'Open next spin':'Open betting'):'')+'</div><div class="roulette-felt">'+
 rouletteBets(room)+(!spinning&&result?rouletteOutcome(room):'')+(spinning?'':sessionWinLimit(room)+'<p class="roulette-history">Recent numbers · '+esc((extras.recent||[]).join(' · '))+'</p>'+tournament(room))+
 '<h2>Players at the table</h2>'+seatMap(room,false,'<div class="table-lettering"><strong>Roulette</strong><span>'+room.seats.length+' / '+room.config.capacity+' seated</span></div>')+'</div></section>';
}

const outsideWagers={
 red:'Red',black:'Black',odd:'Odd',even:'Even',low:'1–18',high:'19–36',
 'dozen-1':'1st dozen','dozen-2':'2nd dozen','dozen-3':'3rd dozen',
 'column-1':'Column 1','column-2':'Column 2','column-3':'Column 3'
};
function selectedWagers(){
 const bets={};
 for(const [spot,chips] of draft)bets[spot]=(bets[spot]||0)+chips;
 return Object.fromEntries(Object.entries(bets).map(([spot,cents])=>[spot,cents/100]));
}

function wagerMarker(amount){
 return amount?'<span class="wager-marker" aria-label="'+playMoney(amount)+' play money">'+playMoney(amount)+'</span>':'';
}

function rouletteBets(room){
 const american=room.config.american;
 const mine=room.seats.find(seat=>seat.id===state.id);
 const locked=mine?.wager||0;
 const betting=room.phase==='betting'&&room.status==='open'&&!locked;
 const bets=locked?(room.my_roulette_bets||{}):betting?selectedWagers():{};
 const total=locked||Object.values(bets).reduce((sum,chips)=>sum+Math.round(chips*100),0)/100;
 const numbers=[0,...(american?['00']:[]),...Array.from({length:36},(_,i)=>i+1)];
 const cell=(label,spot,color='')=>{
  const amount=bets[spot]||0;
  const content='<span class="wager-label">'+label+'</span>'+wagerMarker(amount);
  const classes='wager-cell '+color+(amount?' has-wager':'');
  return betting?btn('pick',content,spot,classes):'<div class="'+classes+'">'+content+'</div>';
 };
 const combinations=comboOptions(american).filter(spot=>bets[spot]);
 const totalLine='<div class="roulette-lock"><div><strong>Total bet · '+playMoney(total)+' play money</strong><small>'+
  (locked?'Wager locked':betting?'<span data-roulette-clock></span> · '+playMoney(room.config.min)+'–'+playMoney(room.config.max)+' per spin':'')+
  '</small></div>'+(betting?'<button type="button" data-cmd="bet" '+(total<room.config.min||total>room.config.max||total>(mine?.chips??0)?'disabled':'')+'>Lock wager</button>':'')+'</div>';
 const feeNote=room.phase==='betting'&&room.roulette_fee_enabled?
  '<p class="session-win-limit">'+(room.roulette_fee_percent??5)+'% play-chip fee on this spin’s total wager. Fractions of a cent carry forward.</p>':'';
 return totalLine+feeNote+
  (betting?chipTray('denom',denom):'')+
  '<div class="board">'+numbers.map(n=>cell(n,'straight-'+n,'pocket-'+pocketColor(n))).join('')+'</div>'+
  '<div class="roulette-outside">'+Object.entries(outsideWagers).map(([key,label])=>cell(label,key,key==='red'||key==='black'?'pocket-'+key:'')).join('')+'</div>'+
  (betting?'<label>Combination wager<select id="combo">'+comboOptions(american).map(key=>'<option>'+key+'</option>').join('')+'</select></label>'+btn('combo','Add combination'):'')+
  (combinations.length?'<ul class="roulette-combos">'+combinations.map(key=>'<li>'+key+' '+wagerMarker(bets[key])+'</li>').join('')+'</ul>':'')+
  (betting?'<div class="row">'+btn('undo','Undo','','secondary')+btn('clear','Clear','','secondary')+btn('repeat','Repeat previous','','secondary')+'</div>':'');
}

function blackjackFeeNote(room){
 if(!room.blackjack_fee_enabled)return '';
 const fee=room.my_blackjack_fee;
 return '<p class="session-win-limit">'+(room.phase==='settled'&&fee>0?'Blackjack fee charged · '+playMoney(fee)+' play money':(room.blackjack_fee_percent??3)+'% fee on the final wager, including doubles and splits. Fractions carry forward.')+'</p>';
}

function sessionWinLimit(room){
 if(!room.session_win_cap||typeof room.my_session_net!=='number')return '';
 return '<p class="session-win-limit">Session net '+(room.my_session_net>0?'+':'')+room.my_session_net+' chips · 30-chip win cap</p>';
}

function rouletteOutcome(room){
 const net=room.my_roulette_net;
 if(typeof net!=='number')return '';
 const wager=room.seats.find(seat=>seat.id===state.id)?.wager||0;
 const capped=room.seats.find(seat=>seat.id===state.id)?.action==='win capped';
 const title=net>0?'Congratulations!':net<0?'This spin was a loss':capped?'Session win limit reached':'You broke even';
 const summary=net===0?'$0.00 net':playMoney(Math.abs(net))+' ' +(net>0?'won':'lost');
 const key='fcRouletteResult:'+state.id+':'+room.id;
 const stamp=room.spin_started_at||String(room.round);
 const fee=room.my_roulette_fee||0;
 const detail='<strong>'+summary+'</strong><span>Total bet '+playMoney(wager)+' · Payout '+playMoney(wager+net)+' play money</span>'+
  (fee>0?'<span>Roulette fee · '+playMoney(fee)+' play money</span>':'');
 const popup=localStorage.getItem(key)===stamp?'':'<aside class="roulette-outcome-toast" role="status"><h2>'+title+'</h2>'+detail+btn('dismiss-roulette','Dismiss','','secondary')+'</aside>';
 return '<div class="roulette-outcome"><h2>'+title+'</h2>'+detail+'</div>'+popup;
}
function comboOptions(us){let a=[];for(let n=1;n<=36;n++){if(n%3)a.push('split-'+n+'-'+(n+1));if(n<=33)a.push('split-'+n+'-'+(n+3));if(n%3&&n<=33)a.push('corner-'+n);if(n%3===1){a.push('street-'+n);if(n<=31)a.push('line-'+n)}}return a.concat(us?['basket']:['split-0-1','split-0-2','split-0-3','trio-012','trio-023','first-four'])}
function admin(){return '<details><summary>Administrator dashboard</summary><div class="grid"><section><h2>Invite a friend</h2>'+input('initial','Starting play balance ($)','number',1000)+input('days','Expires in days','number',7)+btn('invite','Generate invitation')+'<p id="inviteOut"></p></section><section><h2>Create a table</h2>'+input('title','Table name')+'<select id="game"><option>blackjack</option><option>roulette</option></select>'+input('rounds','Tournament rounds (0 for casual)','number',0)+input('starting','Tournament starting balance ($)','number',1000)+input('capacity','Seats','number',15)+input('seconds','Blackjack decision time (seconds)','number',30)+input('min','Minimum play wager ($)','number',0.1)+input('max','Maximum play wager ($)','number',100)+input('decks','Decks','number',6)+'<label><input id="american" type="checkbox"> American roulette</label><label><input id="soft17" type="checkbox"> Dealer hits soft 17</label><label><input id="insurance" type="checkbox"> Offer insurance</label><label><input id="splitting" type="checkbox" checked> Allow splitting</label><label><input id="doubling" type="checkbox" checked> Allow doubling</label><label><input id="surrender" type="checkbox"> Allow surrender</label>'+btn('create','Create table')+'</section></div><section><h2>Players and chips</h2>'+btn('players','Load players')+'<div id="players"></div></section></details>'}
function render(){
 document.querySelector('header strong').textContent='♠ '+(club.name||'Friends Casino');document.title=club.name||'Friends Casino';if(club.logo){let img=document.createElement('img');img.src=club.logo;img.alt='';img.width=34;document.querySelector('header strong').prepend(img)}
 if(crapsRound){renderCraps();return}
 if(diceRound){app.innerHTML=diceRender();animateDice();updateDiceClock();return;}
 if(dropRound){app.innerHTML=dropRender();animateDrop();return;}
 if(pokerRound){app.innerHTML=pokerRender();animateCopperDeal(pokerRound.game);pokerClock();return;}
 if(showdownMode!==null&&showdownRound){app.innerHTML=showdownRender();animateCopperDeal('showdown');updateShowdownClock();return;}
 if(goldMode!==null&&goldRound){app.innerHTML=goldRender();return;}
 const r=state.room;
 if(r?.game==='roulette'&&r.phase!=='betting')draft=[];
 const canBuildBlackjackBet=r?.game==='blackjack'&&['betting','waiting','settled'].includes(r.phase);
 const blackjackWindow=canBuildBlackjackBet?r.id+':'+(r.phase==='betting'?r.round:r.round+1):null;
 if(blackjackWindow!==blackjackBetWindow){blackjackBetCents=0;blackjackBetWindow=blackjackWindow;}
 const insured=by('insure')?.checked;


 const chatText=by('message')?.value,focus=document.activeElement?.id;
 if(!r){animateBlackjackDeal(null);app.innerHTML=lobbyOverview()+'<div class="lobby-utilities">'+(state.chips>0?btn('cash-out','Cash out play chips','','secondary'):'')+(state.admin?admin()+roomVisibilityDashboard()+showdownDashboard()+goldDashboard()+chipActivityDashboard()+memberProfitLossDashboard()+management():'')+rules()+'<details><summary>Personal history</summary>'+state.history.map(h=>'<p>'+esc(h.name)+' · Round '+h.round_no+' · '+playMoney(h.net)+' play money</p>').join('')+'</details><details><summary>Tournament wins</summary>'+state.leaders.map(l=>'<p>'+esc(l.display_name)+' · '+l.wins+'</p>').join('')+'</details>'+(signedInHandle?'<p>Your player sign-in ID <code>'+esc(signedInHandle)+'</code> '+btn('copy-signin-id','Copy sign-in ID','','secondary')+'</p>':'')+btn('logout','Sign out','','secondary')+'</div>';return}
 const mine=r.seats.find(s=>s.id===state.id),turn=r.turn===state.id;
 if(turn&&localStorage.fcSound==='yes'&&window.fcSoundTurn!==r.deadline){window.fcSoundTurn=r.deadline;try{const a=new AudioContext(),o=a.createOscillator(),g=a.createGain();g.gain.value=.05;o.connect(g);g.connect(a.destination);o.start();o.stop(a.currentTime+.12);o.onended=()=>a.close()}catch{}}
 app.innerHTML='<div class="row">'+btn('leave','← Lobby','','secondary')+'<small>'+esc(r.game.toUpperCase())+' · ROUND '+r.round+(r.config.rounds?' OF '+r.config.rounds:'')+'</small></div><h1>'+esc(r.name)+'</h1>'+(r.visible===false?'<p>This room is hidden from the lobby.</p>':'')+'<div class="game">' + (r.game==='blackjack'?grandRoom(r,mine,turn,insured):roulette(r)) + '<details id="chat" '+(chatOpen||innerWidth>700?'open':'')+'><summary>Table chat</summary><div class="chatlog">'+r.chat.filter(m=>Date.parse(m.sent)>Date.now()-3600000).map(m=>'<p data-exp="'+(Date.parse(m.sent)+3600000)+'"><strong>'+esc(m.display_name)+'</strong> <small>'+new Date(m.sent).toLocaleTimeString([], {hour:'2-digit',minute:'2-digit'})+'</small><br>'+esc(m.body)+' '+esc(extras.reactions?.[m.id]||'')+' '+['👍','♥','🎉'].map(x=>btn('react',x,m.id+'|'+x,'secondary')).join('')+'</p>').join('')+'</div><textarea id="message" maxlength="500" placeholder="Message your table"></textarea><div class="row">'+btn('dictate','🎙 Dictate','','secondary')+btn('send','Send')+'</div></details></div>'+rules()+(club.host?hostControls():'');
 by('chat').ontoggle=()=>chatOpen=by('chat')?.open;by('message').value=chatText||'';if(focus)by(focus)?.focus();animateRoulette(r);animateBlackjackDeal(r);timer()
}
function blackjackCards(cards, owner, hidden=false){
 const visible=cards.map((value,index)=>card(value).replace('<span ','<span data-hand="'+esc(owner)+'" data-index="'+index+'" data-value="'+value+'" '));
 if(hidden)visible.push('<span class="card back" data-hand="dealer" data-index="'+cards.length+'" data-value="hidden" aria-label="Face-down card"></span>');
 return visible.join('');
}

let previousBlackjackHand=null;
let emeraldGesture=null;
const dealingCards=new Map();
const blackjackDealSpacing=900,blackjackCardTravel=1350,blackjackHandPass=840;
const dealerReach=(x,y)=>({x:Math.max(-62,Math.min(36,x*.2)),y:Math.max(-12,Math.min(42,y*.23))});
function animateBlackjackDeal(room){
 if(room?.game!=='blackjack'){
  previousBlackjackHand=null;dealingCards.clear();emeraldGesture=null;return;
 }
 const table=document.querySelector('.grand-room');
 const source=table?.querySelector('.deal-source');
 if(!source)return;
 const cards=Array.from(table.querySelectorAll('[data-hand]'));
 const slot=card=>card.dataset.hand+':'+card.dataset.index;
 const round=room.id+':'+room.round;

 const last=previousBlackjackHand;
 const previous=last?.round===round?last:null;
 if(!previous){dealingCards.clear();emeraldGesture=null;}
 previousBlackjackHand={round,phase:room.phase,turn:room.turn,motion:room.blackjack_motion?.id,cards:new Map(cards.map(card=>[slot(card),card.dataset.value]))};
 if(matchMedia('(prefers-reduced-motion: reduce)').matches)return;
 const now=performance.now();
 if(!previous){
  if(last?.round.startsWith(room.id+':')&&room.phase==='betting')animateEmeraldGesture(room,table,last,now,now);
  return;
 }
 const changed=cards.filter(card=>{
  const old=previous.cards.get(slot(card));
  return old!==card.dataset.value&&(old!==undefined||previous.phase==='betting'||previous.phase==='playing');
 });
 changed.sort((a,b)=>Number(a.dataset.index)-Number(b.dataset.index)||
  Number(a.dataset.hand==='dealer')-Number(b.dataset.hand==='dealer'));
 const justStood=room.blackjack_motion?.kind==='stand'&&room.blackjack_motion.id!==previous.motion;
 const afterQueuedPasses=Array.from(dealingCards.values()).reduce((start,event)=>
  event.flip?start:Math.max(start,event.starts+blackjackDealSpacing),now+(justStood?950:0));
 changed.forEach((card,index)=>{
  const flip=previous.cards.get(slot(card))==='hidden';
  dealingCards.set(slot(card),{starts:afterQueuedPasses+index*blackjackDealSpacing,value:card.dataset.value,flip});
 });

 table.querySelectorAll('.deal-carrier').forEach(carrier=>carrier.remove());
 const origin=source.getBoundingClientRect();
 const passes=[];
 const handArrivals=new Map();
 for(const card of cards){
  const event=dealingCards.get(slot(card));
  if(!event||event.value!==card.dataset.value)continue;
  const elapsed=now-event.starts;
  const duration=event.flip?620:blackjackCardTravel;
  if(elapsed>=duration){dealingCards.delete(slot(card));continue}
  const owner=card.dataset.hand;
  handArrivals.set(owner,Math.max(handArrivals.get(owner)||0,duration-elapsed));
  if(owner===state.id && card.dataset.value!=='hidden' && !event.flip){
   slideAndTurnCard(table,card,{x:origin.left,y:origin.top},'./images/dealer-hand.webp',elapsed,duration);
   continue;
  }
  const target=card.getBoundingClientRect();
  const dx=origin.left-target.left-target.width/2;
  const dy=origin.top-target.top-target.height/2;
  const reach=dealerReach(-dx,-dy);
  const from=dx+'px '+dy+'px';
  const held=(dx+reach.x)+'px '+(dy+reach.y)+'px';
  const frames=event.flip?[
   {scale:'0.04 1',opacity:0},{scale:'1 1',opacity:1}
  ]:[
   {translate:from,scale:'.79',rotate:'-13deg',opacity:0,offset:0},
   {translate:from,scale:'.79',rotate:'-13deg',opacity:0,offset:.22},
   {translate:from,scale:'.79',rotate:'-13deg',opacity:1,offset:.27,easing:'ease-in-out'},
   {translate:held,scale:'.86',rotate:'-7deg',opacity:1,offset:.43,easing:'ease-out'},
   {translate:'0 0',scale:'1',rotate:'0deg',opacity:1,offset:1}
  ];
  const animation=card.animate(frames,{duration,delay:Math.max(0,-elapsed),fill:'backwards'});
  if(elapsed>0)animation.currentTime=elapsed;
  if(!event.flip)passes.push({starts:event.starts,x:-dx,y:-dy});
 }
 for(const total of table.querySelectorAll('[data-score-for]')){
  const delay=handArrivals.get(total.dataset.scoreFor);
  if(delay)total.animate([{visibility:'hidden'},{visibility:'visible'}],{duration:1,delay,fill:'backwards'});
 }
 const hand=table.querySelector('.dealer-reaching-hand');
 if(hand&&passes.length){
  passes.sort((a,b)=>a.starts-b.starts);
  const first=passes[0].starts;
  const duration=passes.at(-1).starts-first+blackjackHandPass;
  const frames=[];
  for(const pass of passes){
   const offset=pass.starts-first;
   const reach=dealerReach(pass.x,pass.y);
   const resting='translate(14px,-12px) rotate(-5deg)';
   const touching='translate(0,0) rotate(0deg)';
   const extended='translate('+reach.x+'px,'+reach.y+'px) rotate(4deg)';
   frames.push(
    {opacity:0,transform:resting,offset:offset/duration},
    {opacity:1,transform:touching,offset:(offset+210)/duration,easing:'ease-in-out'},
    {opacity:1,transform:touching,offset:(offset+350)/duration,easing:'ease-in-out'},
    {opacity:1,transform:extended,offset:(offset+580)/duration,easing:'ease-in-out'},
    {opacity:.85,transform:extended,offset:(offset+665)/duration},
    {opacity:0,transform:resting,offset:(offset+blackjackHandPass)/duration}
   );
  }
  const gesture=hand.animate(frames,{duration,delay:Math.max(0,first-now)});
  if(now>first)gesture.currentTime=now-first;
 }
 animateEmeraldGesture(room,table,previous,now,
  Math.max(now,...Array.from(dealingCards.values(),event=>event.starts+(event.flip?620:blackjackCardTravel))));

}

function animateEmeraldGesture(room,table,previous,now,cardsDoneAt){
 const origin=table.querySelector('.dealer-motion-origin');
 if(!origin)return;
 const motion=room.blackjack_motion;
 const pending=[];
 if(motion?.id!==previous.motion&&(motion?.kind==='bet'||motion?.kind==='stand')){
  pending.push({kind:motion.kind,player:motion.player,start:now,length:motion.kind==='stand'?1200:1150});
 }
 const justHit=motion?.kind==='hit'&&motion.id!==previous.motion;
 if(room.phase==='playing'&&room.turn&&(room.turn!==previous.turn||previous.phase!=='playing'||justHit)){
  pending.push({kind:'offer',player:room.turn,start:cardsDoneAt+80,length:1400});
 }
 // A wager can open the next round while the previous hand is still on screen.
 if(pending.length){
  let availableAt=now;
  emeraldGesture=pending.map(event=>{
   const start=Math.max(event.start,availableAt);
   availableAt=start+event.length;
   return {...event,start};
  });
 }
 for(const event of emeraldGesture||[]){
  const elapsed=now-event.start;
  if(elapsed>=event.length)continue;
  const kind=event.kind;
  const art=table.querySelector(kind==='offer'?'.dealer-offer-hand':'.dealer-sweep-hand');
  const spot=Array.from(table.querySelectorAll('[data-emerald-player]')).find(el=>el.dataset.emeraldPlayer===event.player);
  const target=(kind==='bet'?spot?.querySelector('.emerald-wager'):spot?.querySelector('.emerald-cards'))||spot;
  if(!art||!target)continue;
  const anchor=origin.getBoundingClientRect();
  const end=target.getBoundingClientRect();
  const x=end.left+end.width/2-anchor.left;
  const y=end.top+end.height/2-anchor.top;
  const width=art.getBoundingClientRect().width;
  if(!width)continue;
  const angle=Math.atan2(y,x)-Math.atan2(.86,-.86);
  const extension=Math.max(.42,Math.hypot(x,y)/(width*1.216));
  const pose=(scale,turn=0)=>'rotate('+(angle+turn)+'rad) scale('+(extension*scale)+')';
  const frames=[
   {opacity:0,transform:pose(.45),offset:0},
   {opacity:1,transform:pose(1,kind==='stand'?-.18:0),offset:.4,easing:'ease-in-out'},
   {opacity:1,transform:pose(1,kind==='stand'?.25:0),offset:.66},
   {opacity:0,transform:pose(.5),offset:1}
  ];
  const options={duration:event.length,delay:Math.max(0,-elapsed),fill:'none',easing:'ease-in-out'};
  const gesture=art.animate(frames,options);
  if(elapsed>0)gesture.currentTime=elapsed;
  if(kind==='bet'){
   const chip=target.animate([{transform:'scale(1)'},{transform:'scale(.87)',offset:.5},{transform:'scale(1)'}],
    {duration:260,delay:Math.max(0,event.length*.4-elapsed),easing:'ease-out'});
   if(elapsed>event.length*.4)chip.currentTime=elapsed-event.length*.4;
  }
 }
}

function roomAllowsNextRound(room){
 return room.visible!==false||(room.config.rounds>0&&room.round>0);
}

function grandRoom(r,mine,turn,insured){
 const bet=mine?.wager||0;
 let controls='';
 if(r.status==='open'){
  const readyForNext=roomAllowsNextRound(r)&&['waiting','settled'].includes(r.phase);
  const hostStarts=r.config.rounds>0&&readyForNext;
  if(hostStarts&&club.host)controls=btn('start','Open tournament hand');
  if(mine&&((r.phase==='betting'&&!bet)||(readyForNext&&!hostStarts))){
   const total=blackjackBetCents/100;
   const {min,max,insurance}=r.config;
   const balance=mine.chips;
   const hasFunds=blackjackBetCents*(insurance&&insured?3:2)<=Math.round(balance*200);
   const valid=total>=min&&total<=max&&hasFunds;
   let hint='';
   if(balance<min)hint='Your balance is below the '+playMoney(min)+' table minimum.';
   else if(total===0)hint='Choose a chip or use the minimum to bet on the next hand.';
   else if(total<min)hint='Add '+playMoney((Math.round(min*100)-blackjackBetCents)/100)+' to reach the minimum.';
   else if(total>max)hint='The table maximum is '+playMoney(max)+'.';
   else if(!hasFunds)hint='Your balance is too low for this wager'+(insurance&&insured?' with insurance.':'.');
   const betSummary='<div class="blackjack-bet"><strong>Total bet · '+playMoney(total)+'</strong><small>Available '+playMoney(balance)+' · Minimum '+playMoney(min)+' play money</small>'+
    (hint?'<small role="status">'+hint+'</small>':'')+'</div>';
   controls=chipTray('blackjack-chip')+betSummary+
    (insurance?'<label><input id="insure" type="checkbox" '+(insured?'checked':'')+'> Insure against a dealer blackjack</label>':'')+
    '<button type="button" data-cmd="bet" '+(valid?'':'disabled')+'>'+(r.deadline?'Join hand':'Lock bet and start countdown')+'</button>'+
    (balance>=min?btn('blackjack-min','Use '+playMoney(min)+' minimum','','secondary'):'')+
    (total>0?btn('blackjack-clear','Clear','','secondary'):'');
  }
  if(turn)controls='<div class="blackjack-actions">'+['hit','stand',...(r.config.doubling!==false?['double']:[]),...(r.config.splitting!==false?['split']:[]),...(r.config.surrender?['surrender']:[])].map(a=>btn(a,a==='double'?'Double down':a[0].toUpperCase()+a.slice(1))).join('')+'</div>';
 }
 const active=r.seats.find(s=>s.id===r.turn);
 const status=r.status!=='open'?r.status:turn?'Your turn':active?active.name+' is playing':r.phase==='settled'?r.result:r.phase==='betting'?(bet?'Wager locked':r.deadline?'Join this hand':'First bet starts the 15-second countdown'):'First bet starts the 15-second countdown';
 if(r.config.capacity===5){
  return '<section class="grand-room emerald-room">'+emeraldTable(r,mine,false)+
   '<div class="grand-controls emerald-controls"><div class="emerald-status"><strong>'+esc(status)+'</strong> <span id="clock"></span></div>'+
   '<div class="grand-buttons">'+controls+'</div>'+sessionWinLimit(r)+blackjackFeeNote(r)+'</div>'+tournament(r)+'</section>';
 }
 return '<section class="grand-room"><div class="dealer-scene"><img class="host-scene" src="./images/grand-room.webp" alt="Your dealer at the Grand Room blackjack table"><img class="dealer-reaching-hand" src="./images/dealer-hand.webp" alt="" aria-hidden="true"><span class="deal-source" aria-hidden="true"></span></div><div class="grand-felt"><div class="grand-hand" aria-label="Dealer hand">'+blackjackCards(r.dealer,'dealer',r.phase==='playing')+'</div>'+seatMap(r,false,'<div class="table-lettering"><strong>Blackjack</strong><span>Pays 3 to 2</span><small>Dealer '+(r.config.soft17?'hits':'stands on')+' soft 17</small></div><div class="grand-hand" aria-label="Your hand">'+blackjackPlayerCards(mine)+(bet?'<span class="table-chip" title="Play wager">'+playMoney(bet)+'</span>':'')+'</div><div class="grand-seat">'+esc(mine?.name||state.name)+' · '+playMoney(mine?.chips??state.chips)+' play'+(r.phase==='settled'&&mine?' · '+esc(mine.action):'')+'</div>')+'</div><div class="grand-rail"></div><div class="grand-controls"><b>'+esc(status)+'</b> <span id="clock"></span><div class="grand-buttons">'+controls+'</div>'+sessionWinLimit(r)+blackjackFeeNote(r)+'</div>'+tournament(r)+'</section>';
}
function emeraldTable(room,mine,choosing){
 const players=new Map(room.seats.map(player=>[player.seat_no,player]));
 const seatNumbers=[1,2,3,4,5];
 const slots=mine?seatNumbers.map((_,index)=>(mine.seat_no+index+2)%5+1):seatNumbers;
 const spot=(number,index)=>{
  const player=players.get(number);
  const current=player?.id===mine?.id&&!!mine;
  const active=player?.id===room.turn&&!!room.turn;
  const style=' emerald-position-'+index;
  if(!player){
   const open=choosing&&room.available?btn('take-seat','Seat '+number+'<strong>Take seat</strong>',number,'emerald-take-seat'):'<span class="emerald-open">Seat '+number+' · Open</span>';
   return '<li class="emerald-spot'+style+'">'+open+'</li>';
  }
  const status={won:'Won',lost:'Lost',push:'Push','win capped':'Win capped',ready:'Bet locked'}[player.action];
  const label='<strong>'+esc(player.name)+(current?'<small> · You</small>':'')+'</strong>';
  const cards=blackjackPlayerCards(player);
  const wager=player.wager?'<span class="emerald-wager">'+playMoney(player.wager)+'</span>':'';
  return '<li class="emerald-spot'+style+(current?' emerald-you':'')+(active?' emerald-turn':'')+'" data-emerald-player="'+esc(player.id)+'">'+
   (cards?'<div class="emerald-cards">'+cards+'</div>':'')+
   '<div class="emerald-seat-label">'+label+(wager||status?'<div class="emerald-seat-meta">'+wager+
    (status?'<span class="emerald-result result-'+esc(player.action==='win capped'?'cap':player.action)+'">'+status+'</span>':'')+
    '</div>':'')+'</div></li>';
 };
 const dealer=choosing?'':blackjackCards(room.dealer,'dealer',room.phase==='playing');
 return '<div class="emerald-table"><div class="emerald-art"><img src="./images/emerald-dealer.webp" alt="Dealer, card shoe, and curved green blackjack table">'+
  '<span class="deal-source" aria-hidden="true"></span><img class="dealer-reaching-hand" src="./images/dealer-hand.webp" alt="" aria-hidden="true"><span class="dealer-motion-origin" aria-hidden="true"><img class="dealer-offer-hand" src="./images/dealer-invite.webp" alt=""><img class="dealer-sweep-hand" src="./images/dealer-stand.webp" alt=""></span></div>'+
  (dealer?'<div class="grand-hand emerald-dealer-cards" aria-label="Dealer hand">'+dealer+'</div>':'')+
  '<div class="emerald-felt-type" aria-hidden="true"><b>BLACKJACK</b><span>Pays 3 to 2</span></div>'+
  '<ol class="emerald-seats" aria-label="Blackjack seats">'+slots.map(spot).join('')+'</ol></div>';
}

function blackjackHandTotal(cards,owner){
 const ranks=cards.map(card=>card%13+1);
 const low=ranks.reduce((total,rank)=>total+Math.min(rank,10),0);
 const total=ranks.includes(1)&&low<=11?low+' or '+(low+10):String(low);
 return '<span class="blackjack-hand-total" data-score-for="'+esc(owner)+'" aria-label="Hand total '+total+'">'+
  total+(low>21?' · Bust':'')+'</span>';
}

function blackjackPlayerCards(player){
 if(!player?.cards?.length)return '';
 const split=player.split_cards||[];
 const finished=split.length?'<div class="split-hand"><small>Hand 1</small>'+blackjackCards(split,player.id+':finished')+blackjackHandTotal(split,player.id+':finished')+'</div>':'';
 const current=blackjackCards(player.cards,player.id)+blackjackHandTotal(player.cards,player.id);
 return finished+(split.length?'<div class="split-hand"><small>Hand 2</small>'+current+'</div>':current);
}
function seatMap(table, choosing, center){
 const players=new Map(table.seats.map(seat=>[seat.seat_no,seat]));
 const spots=[], capacity=table.config.capacity;
 const bottom=Math.min(5,capacity), sides=capacity-bottom, left=Math.ceil(sides/2), rows=Math.max(left,1);
 for(let number=1;number<=table.config.capacity;number++){
  const player=players.get(number);
  if(player){
   const current=player.id===state.id, active=table.turn===player.id && !!player.id;
   spots.push('<li class="table-spot occupied'+(active?' active-seat':'')+(current?' your-seat':'')+'"><span class="spot-number">Seat '+number+'</span><strong>'+esc(player.name)+(current?' (you)':'')+'</strong>'+(table.game==='blackjack'&&!current&&player.cards?.length?'<div class="seat-hand" aria-label="Hand of '+esc(player.name)+'">'+blackjackPlayerCards(player)+'</div>':'')+'</li>');
  }else if(choosing&&table.available){
   spots.push('<li>'+btn('take-seat','<span class="spot-number">Seat '+number+'</span><strong>Take seat</strong>',number,'table-spot open-spot')+'</li>');
  }else{
   spots.push('<li class="table-spot vacant"><span class="spot-number">Seat '+number+'</span><strong>Open</strong></li>');
  }
 }
 const spotAt=(markup,column,row)=>markup.replace('<li','<li style="grid-column:'+column+';grid-row:'+row+'"');
 const positioned=spots.map((spot,index)=>{
  if(index<left)return spotAt(spot,1,index+1);
  if(index<left+bottom)return spotAt(spot,index-left+1,rows+1);
  return spotAt(spot,5,sides-index+bottom);
 });
 return '<ol class="seat-map" aria-label="Table seats"><li class="seat-felt-center" style="grid-row:1 / '+(rows+1)+'">'+center+'</li>'+positioned.join('')+'</ol>';
}

async function refreshSeating(){
 const rid=seatingRoomId;
 if(!rid)return;
 let table;
 try{table=await rpc('fc_seating',{rid});}
 catch(error){
  if(rid!==seatingRoomId||error.message!=='Table unavailable')throw error;
  seatingRoomId=null;seatingSnapshot=null;
  const hidden=state.tables.find(item=>item.id===rid);
  if(hidden)hidden.visible=false;
  render();tell('This room is unavailable.');
  return;
 }
 if(rid!==seatingRoomId)return;
 const snapshot=JSON.stringify(table);
 if(snapshot===seatingSnapshot)return;
 seatingSnapshot=snapshot;
 if(table.game==='blackjack'&&table.config.capacity===5){
  app.innerHTML='<div class="row">'+btn('back-seats','← Lobby','','secondary')+'</div><h1>'+esc(table.name)+'</h1><section class="grand-room emerald-room seating-preview">'+emeraldTable(table,null,true)+
   '<div class="grand-controls"><h2>'+(table.available?'Choose your seat':'Seating is closed')+'</h2></div></section>';
  return;
 }
 app.innerHTML='<div class="row">'+btn('back-seats','← Lobby','','secondary')+'</div><h1>'+esc(table.name)+'</h1><section class="grand-room seating-preview">'+(table.game==='roulette'?'<div class="table-photo roulette-photo"></div>':'<img class="host-scene" src="./images/grand-room.webp" alt="Grand Room blackjack dealer">')+'<div class="grand-felt"><h2>'+ (table.available?'Choose your seat':'Seating is closed')+'</h2>'+seatMap(table,true,'<div class="table-lettering"><strong>'+(table.game==='roulette'?'Roulette':'Blackjack')+'</strong></div>')+'</div><div class="grand-rail"></div></section>';
}
setInterval(()=>{
 if(seatingRoomId&&!document.hidden&&!busy)refreshSeating().catch(()=>{});
},4000);

function timer(){const r=state?.room;
 const expiry=r?.my_seat_expires_at;
 if(expiry&&idleCheck!==expiry&&Date.now()+roomClockOffset>=Date.parse(expiry)+16000){
  idleCheck=expiry;if(!document.hidden)refresh();
 }
if(r?.game==='roulette'&&spinStartedFrame===r.spin_started_at&&r.spin_started_at&&rouletteElapsed(r)>=rouletteSpinMs&&by('roulette-rotor')){render();return}document.querySelectorAll('[data-exp]').forEach(e=>{if(+e.dataset.exp<=Date.now())e.remove()});if(r?.status!=='open'||!r?.deadline||!by('clock'))return;const sec=Math.ceil((Date.parse(r.deadline)-Date.now()-roomClockOffset)/1000);const display=Math.max(sec,0)+'s';by('clock').textContent=display;
 const wagerClock=document.querySelector('[data-roulette-clock]');if(wagerClock)wagerClock.textContent=display;const stamp=r.id+r.deadline;if(sec<=0&&!busy&&sentTick!==stamp){sentTick=stamp;action('tick').then(refresh).catch(()=>sentTick='')}}
setInterval(timer,500);window.addEventListener('online',refresh);window.addEventListener('pageshow',event=>{if(event.persisted)refresh()});document.addEventListener('visibilitychange',()=>{if(!document.hidden)refresh()});
app.addEventListener('click',async e=>{
 const b=e.target.closest('button[data-cmd]');if(!b||busy)return;const cmd=b.dataset.cmd,v=b.dataset.value;busy=true;b.disabled=true;
 try{
 if(cmd.startsWith('craps-')){await crapsClick(cmd,v);return}
 if(cmd.startsWith('dice-')){await diceClick(cmd,v);return}
 if(cmd.startsWith('drop-')){await dropClick(cmd,v);return}
 if(cmd.startsWith('poker-')){await pokerClick(cmd,v);return}
 if(cmd.startsWith('showdown-')){await showdownClick(cmd,v);return}
 if(cmd.startsWith('gold-')){await goldClick(cmd,v);return}
 if(cmd==='online-members'){
  renderOnlineMembers();
  by('online-dialog').showModal();
  return;
 }
 if(cmd==='save-home-screen'){await saveToHomeScreen();return}
 if(cmd==='signin'){
  await signIn(val('login'),by('password').value);
 }else if(cmd==='enroll'){
 const password=by('password').value,name=val('name'),accepted=by('agree').checked;
 if(password.length<6||password.length>12)throw Error('Choose a password of 6–12 characters.');
 if(!name||name.length>40)throw Error('Enter a player name of 1–40 characters.');
 if(!accepted)throw Error('Check the box to accept the recreational-use agreement.');
 const response=await fetch(url+'/functions/v1/fc-enroll',{
  method:'POST',
  headers:{apikey:key,'Content-Type':'application/json'},
  body:JSON.stringify({token:sessionStorage.getItem('fcInvite'),password,name,accepted,version:'1'})
 });
 const data=await response.json();
 if(!response.ok)throw Error(data.error||'Could not accept the invitation. Please try again.');
 localStorage.fcHandle=data.handle;const session=await client.auth.setSession(data);if(session.error)throw session.error;sessionStorage.removeItem('fcInvite');if(invite)history.replaceState(null,'',location.pathname);tell('Save your sign-in ID: '+data.handle)
 }else if(cmd==='claim'){await rpc('fc_accept_owner',{display_name:val('name'),accepted:by('agree').checked,agreement_version:'1'})}
 else if(cmd==='logout'){await client.auth.signOut();state=null;roomId=null;seatingRoomId=null;subscribe();login();return}
 else if(cmd==='choose-seat'){
  seatingRoomId=v;seatingSnapshot=null;
  try{await refreshSeating()}catch(error){seatingRoomId=null;throw error}
  return;
 }else if(cmd==='back-seats'){seatingRoomId=null;seatingSnapshot=null;render();return}
 else if(cmd==='take-seat'){
  const rid=seatingRoomId;
  try{await action('join',{seat:Number(v)},rid)}
  catch(error){await refreshSeating().catch(()=>{});throw error}
  seatingRoomId=null;seatingSnapshot=null;roomId=rid;draft=[];
 }
 else if(cmd==='join'){await action('join',{},v);roomId=v;draft=[]}
 else if(cmd==='leave'){await action('leave');roomId=null;draft=[]}
 else if(cmd==='invite'){const token=await rpc('fc_issue_invitation',{expires_at:new Date(Date.now()+Number(val('days'))*86400000).toISOString(),starting_chips:Number(val('initial'))});const link=location.origin+location.pathname+'#invite='+token;by('inviteOut').innerHTML='<label>Personal invitation<input readonly id="sharelink"></label>'+btn('copy','Copy link');by('sharelink').value=link;return}
 else if(cmd==='copy-signin-id'){if(signedInHandle){await navigator.clipboard.writeText(signedInHandle);tell('Player sign-in ID copied')}return}
 else if(cmd==='copy'){await navigator.clipboard.writeText(by('sharelink').value);tell('Invitation copied');return}
 else if(cmd==='room-visibility'){
  const table=state.tables.find(item=>item.id===v);
  if(!table)return;
  const visible=table.lobby_visible===false;
  await rpc('fc_set_room_visibility',{rid:table.id,visible});
  table.lobby_visible=visible;
  table.visible=visible&&table.game_visible!==false;
  render();
  by('room-visibility').open=true;
  tell(table.visible?'Room shown in the lobby.':'Room hidden from members.');
  return;
 }
 else if(cmd==='create'){let options={};for(const k of ['min','max','capacity','seconds','rounds','decks'])options[k]=Number(val(k));options.start=Number(val('starting'));for(const k of ['american','soft17','surrender','insurance','splitting','doubling'])options[k]=by(k).checked;await rpc('fc_room_create',{title:val('title'),game:val('game'),options})}
 else if(cmd==='players'){const rows=await rpc('fc_admin_players');by('players').innerHTML='<select id="target">'+rows.map(p=>'<option value="'+p.id+'" data-last-seen="'+esc(p.last_seen||'')+'">'+esc(p.name)+(p.name_released?' (name released)':p.active?'':' (inactive)')+' · '+playMoney(p.chips)+' play</option>').join('')+'</select>'+input('qty','Play amount ($)','number',100)+'<div class="row">'+['add','remove','reset'].map(c=>btn('adjust',c,c)).join('')+'</div><div class="row">'+['approve','suspend','mute','unmute','host','unhost','reset_all'].map(c=>btn('control',c.replace('_',' '),c,'secondary')).join('')+btn('release-player-name','Release player name','','secondary')+'</div>';return}
 else if(cmd==='release-player-name'){
  const player=by('target')?.selectedOptions[0];
  if(!player)return;
  const activity=player.dataset.lastSeen?' Last seen '+new Date(player.dataset.lastSeen).toLocaleString()+'.':'';
  if(!confirm('Deactivate this member and make their name available? Their chip balance and history will be kept.'+activity))return;
  await rpc('fc_release_player_name',{player_id:player.value});
  tell('Player name released.');
 }
 else if(cmd==='cash-out'){
  if(!confirm('Clear your current play-chip balance? Maddox can see the record in his dashboard. Play chips have no cash value.'))return;
  const cleared=await rpc('fc_cash_out_chips',{request_id:crypto.randomUUID()});
  tell(playMoney(cleared)+' in play chips cleared. Cash-out recorded in the dashboard.');
 }
 else if(cmd==='chip-activity'){await loadChipActivity(Number(v));return}
 else if(cmd==='member-profit-loss'){await loadMemberProfitLoss();return}
 else if(cmd==='blackjack-fee-totals'){await loadBlackjackFeeTotals();return}
 else if(cmd==='reset-blackjack-fee-report'){
  if(!confirm('Reset the club and player fee totals for the current period? Lifetime totals and chip balances are kept.'))return;
  await rpc('fc_reset_blackjack_fee_report');
  await loadBlackjackFeeTotals();
  tell('Fee reporting period reset.');
  return;
 }
 else if(cmd==='adjust'){
  const reason=v==='reset'?prompt('Reason for resetting this balance'):null;
  if(v==='reset'&&!reason?.trim())return;
  await rpc('fc_chip_adjust',{request_id:crypto.randomUUID(),player_id:val('target'),mode:v,amount:Number(val('qty')),reason});
  tell('Chip adjustment recorded');
 }
 else if(cmd==='blackjack-chip'||cmd==='blackjack-clear'||cmd==='blackjack-min'){
  if(cmd==='blackjack-min')blackjackBetCents=Math.round(state.room.config.min*100);
  else blackjackBetCents=cmd==='blackjack-clear'?0:blackjackBetCents+Number(v);
  render();return;
 }
 else if(cmd==='denom'||cmd==='pick'||cmd==='combo'||cmd==='undo'||cmd==='clear'||cmd==='repeat'){if(cmd==='denom')denom=Number(v);if(cmd==='pick'||cmd==='combo')draft.push([cmd==='combo'?val('combo'):v,denom]);if(cmd==='undo')draft.pop();if(cmd==='clear')draft=[];if(cmd==='repeat')draft=JSON.parse(localStorage.getItem('fcPreviousCents'+roomId)||'[]');render();return}
 else if(cmd==='dismiss-roulette'){
  const room=state.room;
  localStorage.setItem('fcRouletteResult:'+state.id+':'+room.id,room.spin_started_at||String(room.round));
  b.closest('.roulette-outcome-toast').remove();return;
 }
 else if(cmd==='bet'){if(state.room.game==='blackjack')await action('bet',{amount:blackjackBetCents/100,insurance:!!by('insure')?.checked});else{await action('bet',{bets:selectedWagers()});localStorage.setItem('fcPreviousCents'+roomId,JSON.stringify(draft));draft=[]}}
 else if(cmd==='send'){await action('chat',{body:val('message')});by('message').value=''}
 else if(cmd==='react'){let [mid,emoji]=v.split('|');await rpc('fc_react',{rid:roomId,mid:Number(mid),emoji})}
 else if(cmd==='control'){const target=roomId||val('target')||null;const blackjackFee=val('blackjack-fee-percent'),rouletteFee=val('roulette-fee-percent');const args={body:val('announcement'),amount:Number(val('qty')),name:val('brand'),logo:val('logo'),blackjack:by('enablebj')?.checked,roulette:by('enabler')?.checked,session_win_cap:by('session-win-cap')?.checked,blackjack_fee:blackjackFee===undefined?undefined:blackjackFee!=='0',roulette_fee:rouletteFee===undefined?undefined:rouletteFee!=='0',blackjack_fee_percent:blackjackFee==='0'?undefined:blackjackFee,roulette_fee_percent:rouletteFee==='0'?undefined:rouletteFee,id:val('revokeid')};if(v==='reset_all'){if(!confirm('Reset every persistent player balance to '+playMoney(args.amount)+' in play chips?'))return;args.reason=prompt('Reason for resetting every balance');if(!args.reason?.trim())return;}let out=await rpc('fc_manage',{cmd:v,target,args});if(v==='inspect'){by('inspected').innerHTML='<p>Database: '+(out.size/1048576).toFixed(1)+' MiB of 500 MB. '+(out.size>400000000?'Approaching limit.':'')+'</p><label>Outstanding invitations<select id="revokeid">'+(out.invites||[]).map(i=>'<option value="'+i.id+'">'+esc(i.expires)+' · '+i.chips+' chips</option>').join('')+'</select></label>'+btn('control','Revoke selected','revoke')+'<h3>Recent adjustments</h3>'+out.audit.map(a=>'<p>'+esc(a.display_name)+' · '+esc(a.mode)+' '+a.amount+' · '+esc(a.reason)+'</p>').join('');return}lastClub=0;tell('Saved')}
 else if(cmd==='dictate'){const Speech=window.SpeechRecognition||window.webkitSpeechRecognition;if(!Speech){by('message').focus();tell('Tap the microphone on your keyboard to dictate.');return}const recognition=new Speech();recognition.continuous=false;recognition.onresult=e=>{if(by('message'))by('message').value=(by('message').value+' '+e.results[0][0].transcript).trim().slice(0,500)};recognition.onerror=()=>tell('Use the microphone on your keyboard to dictate.');recognition.start();return}
 else {if(cmd==='start'&&state.room?.game==='roulette')draft=[];await action(cmd);}
 await refresh();
 }catch(err){tell(err.message||'Please reconnect and try again.')}finally{busy=false;b.disabled=false}
});
if(client){client.auth.onAuthStateChange(event=>{if(event==='SIGNED_OUT'){by('online-dialog').close();by('online-member-list').replaceChildren();club={};diceRound=null;dropRound=null;pokerRound=null;pokerPreview=false;showdownMode=null;showdownRound=null;showdownStatus={};goldMode=null;goldRound=null;goldStatus={};lastClub=0;crapsRound=null;roomId=null;seatingRoomId=null;state=null;signedInHandle=null;animateBlackjackDeal(null);login()}});refresh()}else app.textContent='The sign-in service could not load. Reconnect and reload.';
if('serviceWorker' in navigator)navigator.serviceWorker.register('./sw.js').catch(()=>{});

function chipActivityDashboard(){
 return '<details><summary>Chip activity · Last 7 days</summary><p>Review cash-outs, game payouts, and administrator adjustments.</p>'+btn('chip-activity','Load latest activity',0,'secondary')+'<div id="chip-activity" aria-live="polite"></div></details>';
}

async function loadChipActivity(page){
 const events=await rpc('fc_chip_activity',{page_no:page});
 const container=by('chip-activity');
 if(!container)return;
 container.innerHTML=(events.length?'<div class="chip-activity-list">'+events.slice(0,50).map(event=>{
  const time=esc(new Date(event.at).toLocaleString());
  const player=esc(event.player);
  let details;
  if(event.kind==='adjustment'){
   const label={add:'Added',remove:'Removed',reset:'Reset'}[event.mode];
   details=label+' by '+esc(event.actor)+' · '+playMoney(event.before_balance)+' → '+playMoney(event.after_balance)+
    (event.reason?' · '+esc(event.reason):'');
  }else details=event.kind==='cash_out'?'Cash-out · '+playMoney(event.chips)+' in play chips cleared':
   esc(event.game==='blackjack'?'Blackjack':'Roulette')+' · '+esc(event.table_name)+
   (event.chips===null?'': ' · Bet '+playMoney(event.wager)+' · Payout '+playMoney(event.chips))+
   (event.fee>0?' · Fee '+playMoney(event.fee):'')+' · Net '+(event.net>0?'+':'')+playMoney(event.net)+' play';
  return '<p><strong>'+player+'</strong> <small>'+time+'</small><br>'+details+'</p>';
 }).join('')+'</div>':'<p>No chip activity in the last seven days.</p>')+
 '<div class="row">'+(page>0?btn('chip-activity','Previous',page-1,'secondary'):'')+
 (events.length>50?btn('chip-activity','Next',page+1,'secondary'):'')+'</div>';
}

function memberProfitLossDashboard(){
 return '<details><summary>Member profit and loss · Last 7 days</summary><p>Net play chips from settled rounds. Chip grants, adjustments, and cash-outs are excluded.</p>'+btn('member-profit-loss','Load member totals','','secondary')+'<div id="member-profit-loss" aria-live="polite"></div></details>';
}

async function loadMemberProfitLoss(){
 const members=await rpc('fc_member_profit_loss');
 const container=by('member-profit-loss');
 if(!container)return;
 const signed=amount=>(amount>0?'+':'')+playMoney(amount);
 const chipCell=amount=>'<td class="'+(amount>0?'profit':amount<0?'loss':'')+'">'+signed(amount)+'</td>';
 container.innerHTML=members.length?'<div class="member-net-table"><table><thead><tr>'+
  ['Member','Rounds','Blackjack','Roulette','Net play money'].map(label=>'<th scope="col">'+label+'</th>').join('')+
  '</tr></thead><tbody>'+members.map(member=>'<tr><th scope="row">'+esc(member.name)+(member.active?'':' <small>(inactive)</small>')+'</th><td>'+member.rounds+'</td>'+
  chipCell(member.blackjack)+chipCell(member.roulette)+chipCell(member.total)+'</tr>').join('')+'</tbody></table></div>':
  '<p>No members to display.</p>';
}

async function loadBlackjackFeeTotals(){
 const totals=await rpc('fc_blackjack_fee_totals');
 const container=by('blackjack-fee-totals');
 if(!container)return;
 const resetAt=totals.reset_at?new Date(totals.reset_at).toLocaleString():null;
 const rows=totals.players.map(player=>'<tr><th scope="row">'+esc(player.name)+
  (player.active?'':' <small>(inactive)</small>')+'</th><td>'+playMoney(player.since_reset)+
  '</td><td>'+playMoney(player.total)+'</td></tr>').join('');
 container.innerHTML='<dl><dt>Current period</dt><dd>'+playMoney(totals.since_reset)+
  '</dd><dt>Last 7 days</dt><dd>'+playMoney(totals.last_seven_days)+
  '</dd><dt>Lifetime recorded</dt><dd>'+playMoney(totals.total)+'</dd></dl>'+
  (resetAt?'<p>Current period started '+esc(resetAt)+'.</p>':'')+
  (totals.unattributed>0?'<p>'+playMoney(totals.unattributed)+' in older fees is included in the lifetime total. The player details have expired.</p>':'')+
  (rows?'<div class="member-net-table"><table><thead><tr><th scope="col">Player</th>'+
   '<th scope="col">Current period</th><th scope="col">Lifetime recorded</th></tr></thead><tbody>'+
   rows+'</tbody></table></div>':'<p>No members to display.</p>')+
  btn('reset-blackjack-fee-report','Reset fee reporting period','','secondary');
}

function roomVisibilityDashboard(){
 const rooms=state.tables.filter(table=>table.status!=='finished');
 const list=rooms.map(table=>{
  const shown=table.lobby_visible!==false;
  const visibility=!shown?'Hidden':table.game_visible===false?'Hidden by game setting':'Visible';
  return '<div class="row"><strong>'+esc(table.name)+'</strong> <small>'+visibility+'</small> '+
   btn('room-visibility',shown?'Hide room':'Show room',table.id,'secondary')+'</div>';
 }).join('');
 return '<details id="room-visibility"><summary>Room visibility</summary>'+
  '<p>Hide individual rooms from the lobby. Members already playing can finish their hand, spin, or tournament.</p>'+
  (list||'<p>No rooms to manage.</p>')+'</details>';
}

function feeSetting(game,label,defaultPercent){
 const percent=club[game+'_fee']?(club[game+'_fee_percent']??defaultPercent):0;
 return '<label>'+label+' play-chip fee<select id="'+game+'-fee-percent">'+
  [0,2,3,5].map(rate=>'<option value="'+rate+'" '+(rate===percent?'selected':'')+'>'+
   (rate===0?'Off':rate+'%')+'</option>').join('')+'</select></label>';
}

function management(){return '<details><summary>Club settings and usage</summary>'+input('brand','Club name','text',club.name)+input('logo','Logo URL','url',club.logo)+'<label><input id="enablebj" type="checkbox" '+(club.blackjack?'checked':'')+'> Show blackjack rooms in member lobbies</label><label><input id="enabler" type="checkbox" '+(club.roulette?'checked':'')+'> Show roulette rooms in member lobbies</label><label><input id="session-win-cap" type="checkbox" '+(club.session_win_cap?'checked':'')+'> Limit net winnings to $30 in play winnings per table visit</label>'+feeSetting('blackjack','Blackjack',3)+feeSetting('roulette','Roulette',5)+btn('control','Save settings','settings')+
 '<h3>Blackjack fees collected</h3><p>Play chips only. A reset starts a new reporting period for the club and every player.</p>'+
 btn('blackjack-fee-totals','Load fee totals','','secondary')+'<div id="blackjack-fee-totals" aria-live="polite"></div>'+
 btn('control','Usage, invitations and audit','inspect','secondary')+'<div id="inspected"></div><p><a href="https://supabase.com/dashboard/org/fwpfpbwkdwnlsdhubdbk/usage" target="_blank" rel="noopener">Supabase organization usage</a></p></details>'}
function hostControls(){return '<details><summary>Host controls</summary><div class="row">'+['pause','resume','close'].map(v=>btn('control',v,v,'secondary')).join('')+'</div>'+input('announcement','Host announcement')+btn('control','Announce','announce')+'</details>'}
function tournament(r){if(!r.config.rounds)return '';let rows=extras.ranks?.length?extras.ranks:r.seats.map(s=>({name:s.name,units:(s.chips+s.wager*(r.phase==='betting'||r.phase==='playing'?1:0))*2})).sort((a,b)=>b.units-a.units);return '<h2>'+ (extras.ranks?.length?'Winners · '+esc(rows.filter(x=>x.place===1).map(x=>x.name).join(', ')):'Tournament standings')+'</h2><p>'+playMoney(r.config.start)+' starting play balance · tied final balances share rank.</p>'+rows.map(x=>'<div>'+esc(x.name)+' · '+playMoney(x.units/2)+' play · change '+playMoney(x.units/2-r.config.start)+'</div>').join('')}
function rules(){return '<details><summary>House rules and sound</summary><p>Blackjack pays 3:2. Wins pay even money. Pushes return your wager. Double on your first two cards, or split a pair once. Split aces receive one card each. A timeout stands. At roulette, straight bets pay 35:1 and even-money bets lose on zero and double zero. Lock your chips before the timer ends.</p><label><input type="checkbox" id="sound" '+(localStorage.fcSound==='yes'?'checked':'')+' > Turn sound</label></details>'}
setInterval(()=>{if(!document.hidden&&state?.member&&!busy){if(roomId)refresh();else if(!document.querySelector('details[open]')&&!document.activeElement?.matches('input,textarea,select'))refresh()}},60000);

document.addEventListener('change',e=>{if(e.target.id==='sound')localStorage.fcSound=e.target.checked?'yes':'no';if(e.target.id==='insure')render()});

