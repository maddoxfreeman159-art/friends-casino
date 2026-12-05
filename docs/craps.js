let crapsRound=null;
let crapsLoading=false;
let crapsOffset=0;
let crapsSpot='pass';
const crapsSpots={
 pass:{label:'Pass Line',chips:[50,100,200,500],detail:'Pays 1:1'},
 dont:{label:'Don’t Pass',chips:[50,100,200,500],detail:'Pays 1:1 · Bar 12'},
 six:{label:'Place 6',chips:[60,120,300,600],detail:'Pays 7:6'},
 eight:{label:'Place 8',chips:[60,120,300,600],detail:'Pays 7:6'}
};
const crapsMoney=cents=>playMoney(cents/100);

function crapsLobby(){
 if(!pokerPreview)return '';
 return '<article class="salon-table craps-lobby"><div class="table-photo craps-photo"></div>'+
  '<div class="table-info"><small>PRIVATE PRACTICE</small><h3>The Craps Room</h3>'+
  '<p>One shooter · Shared table · Play chips only</p>'+btn('craps-open','Test Craps')+'</div></article>';
}

function crapsSeconds(round,now=Date.now()+crapsOffset){
 return round.phase==='betting'?Math.max(0,Math.ceil((Date.parse(round.deadline)-now)/1000)):0;
}

function crapsRender(){
 const r=crapsRound, shooter=r.seats.find(seat=>seat.seat===r.shooter), mine=r.seats.find(seat=>seat.mine);
 const rolling=r.phase==='rolling';
 const canPick=r.phase==='open'||(r.phase==='betting'&&!r.point&&!r.has_bets);
 const selected=crapsSpots[crapsSpot];
 const staked=Object.values(r.bets).reduce((sum,amount)=>sum+amount,0);
 const marked=[4,5,6,8,9,10].map(n=>'<span class="'+(r.point===n?'craps-point':'')+'">'+n+
  (r.point===n?'<b>ON</b>':'')+'</span>').join('');
 const bettingBoard='<div class="craps-felt"><div class="craps-box-numbers" aria-label="Point numbers">'+marked+
  '</div><div class="craps-targets">'+Object.entries(crapsSpots).map(([kind,spot])=>
  '<button type="button" data-cmd="craps-spot" data-value="'+kind+'" aria-pressed="'+(crapsSpot===kind)+'">'+
  '<strong>'+spot.label+'</strong><small>'+spot.detail+'</small>'+
  (r.bets[kind]?'<span class="craps-stake">'+crapsMoney(r.bets[kind])+'</span>':'')+'</button>').join('')+'</div></div>';
 const view=rolling?'<div class="dice-felt craps-shot"><div class="dice-camera"><div class="dice-track"></div></div>'+
  '<div class="dice-hand-layer" aria-hidden="true"></div></div>':bettingBoard;
 let controls='';
 if(!mine)controls+=btn('craps-action','Join table','join');
 else if(!rolling){
  if(r.phase==='open')controls+=btn('craps-action','Take the dice','take');
  controls+=btn('craps-action','Leave seat','leave','secondary');
 }
 if(r.owner&&canPick&&r.seats.length){
  controls+='<label>Shooter<select id="craps-picker">'+r.seats.filter(seat=>seat.eligible).map(seat=>
   '<option value="'+seat.seat+'"'+(seat.seat===r.shooter?' selected':'')+'>'+esc(seat.name)+'</option>').join('')+
   '</select></label>'+btn('craps-action',r.phase==='open'?'Pick shooter and open bets':'Change shooter','pick');
 }
 if(r.phase==='betting'&&mine?.seat===r.shooter){
  controls+='<button type="button" id="craps-roll" data-cmd="craps-action" data-value="roll"'+
   (crapsSeconds(r)?' disabled':'')+'>Roll the dice</button>';
 }
 const canBet=Boolean(mine&&r.phase==='betting'&&crapsSeconds(r)&&(!r.point||['six','eight'].includes(crapsSpot)));
 const chips=r.phase==='betting'&&mine?'<div class="craps-chip-rack"><p><strong>'+selected.label+'</strong> · '+
  (r.point&&['pass','dont'].includes(crapsSpot)?'Line bets are set on the come-out roll':selected.detail)+'</p><div>'+
  selected.chips.map(chip=>'<button class="craps-chip" data-craps-bet type="button" data-cmd="craps-bet" data-value="'+chip+'"'+
   (canBet?'':' disabled')+'>'+crapsMoney(chip)+'</button>').join('')+
  '<button class="secondary" data-craps-bet type="button" data-cmd="craps-action" data-value="clear"'+
   (canBet&&r.bets[crapsSpot]?'':' disabled')+'>Clear spot</button></div></div>':'';
 const roster=r.seats.map(seat=>'<li class="'+(seat.seat===r.shooter?'craps-shooting':'')+'">'+esc(seat.name)+
  (seat.mine?' · You':'')+(seat.seat===r.shooter?' · Shooter':'')+'</li>').join('');
 const last=!rolling&&r.last_one!=null?'<p class="craps-result"><strong>'+r.last_one+' + '+r.last_two+' = '+(r.last_one+r.last_two)+
  '</strong> · '+esc(r.last_call)+(r.last_net?'<span>'+(r.last_net>0?'You won ':'You lost ')+crapsMoney(Math.abs(r.last_net))+'</span>':'')+'</p>':'';
 const settings=r.owner?'<details id="craps-settings"><summary>Host timers</summary><div class="craps-host-fields">'+
  input('craps-comeout','Come-out (seconds)','number',r.comeout_seconds)+
  input('craps-point-time','Point (seconds)','number',r.point_seconds)+btn('craps-action','Save timers','settings','secondary')+'</div></details>':'';
 return '<section class="craps-room"><div class="dice-nav">'+btn('craps-exit','← Lobby','','secondary')+
  '<span>Play Money Only — No Cash Value</span></div><h1>The Craps Room</h1>'+
  '<div class="dice-meters craps-meters"><div><small>Point</small><strong>'+(r.point||'OFF')+
  '</strong></div><div><small>On the table</small><strong>'+crapsMoney(staked)+'</strong></div>'+
  '<div><small>Test balance</small><strong>'+crapsMoney(r.balance)+'</strong></div></div>'+
  '<p class="craps-status" id="craps-status">'+(shooter?esc(shooter.name)+' · Shooter':(mine?'Dice are open · Take the dice to start':'Join the table to take the dice'))+'</p>'+
  '<p class="craps-clock" id="craps-clock" aria-live="off"></p>'+
  (roster?'<ul class="craps-roster" aria-label="Seated players">'+roster+'</ul>':'')+
  (controls?'<div class="craps-actions">'+controls+'</div>':'')+view+last+chips+settings+
  '<details><summary>Table rules</summary><p>Pass Line wins on 7 or 11 on the come-out roll and loses on 2, 3 or 12. '+
  'Don’t Pass wins on 2 or 3, loses on 7 or 11, and pushes on 12. Once a point is on, making it wins Pass Line. '+
  'A 7 before the point wins Don’t Pass and triggers a new shooter selection.</p>'+
  '<p>Place 6 and Place 8 pay 7:6 when their number rolls with the point on. Place bets stay on the table after a win, sit out the come-out roll, and lose on a seven-out. '+
  'If the shooter is away, the table rolls 20 seconds after betting closes when chips are on the table.</p></details></section>';
}

function animateCraps(){
 const r=crapsRound;
 const track=document.querySelector('.craps-shot .dice-track');
 if(!track||r.phase!=='rolling')return;
 const hand=document.querySelector('.craps-shot .dice-hand-layer');
 const camera=track.parentElement;
 const motionAllowed=!matchMedia('(prefers-reduced-motion: reduce)').matches;
 const elapsed=Date.now()+crapsOffset-Date.parse(r.began_at);
 const duration=Date.parse(r.deadline)-Date.parse(r.began_at);
 const animate=(element,frames)=>{
  const motion=element.animate(frames,{duration,delay:Math.max(0,-elapsed),fill:'both'});
  motion.currentTime=Math.min(duration,Math.max(0,elapsed));
 };
 [r.one,r.two].forEach((value,index)=>{
  const die=document.createElement('div');
  die.className='dice-flight'+(index?' dice-flight-right':'');
  die.innerHTML=diceCube(value,true);
  track.append(die);
  if(motionAllowed){
   animate(die,diceThrowFrames(index));
   animate(die.querySelector('.dice-cube'),diceTumbleFrames(value,index));
  }
 });
 if(!motionAllowed)return;
 animate(hand,[
  {offset:0,opacity:0,transform:'translate(-27%,26%) rotate(-9deg)'},
  {offset:.08,opacity:1,transform:'translate(-10%,6%) rotate(-6deg)'},
  {offset:.17,opacity:1,transform:'translate(10%,-11%) rotate(7deg)'},
  {offset:.29,opacity:.5,transform:'translate(4%,13%) rotate(2deg)'},
  {offset:.42,opacity:0,transform:'translate(-25%,35%) rotate(-9deg)'},
  {offset:1,opacity:0,transform:'translate(-25%,35%) rotate(-9deg)'}
 ]);
 animate(camera,[
  {offset:0,transform:'scale(1)'},
  {offset:.14,transform:'scale(1)',easing:'ease-in-out'},
  {offset:.73,transform:'scale(1.30)'},
  {offset:1,transform:'scale(1.30)'}
 ]);
}

function crapsClock(){
 if(!crapsRound)return;
 const r=crapsRound;
 const now=Date.now()+crapsOffset;
 const seconds=crapsSeconds(r,now);
 const clock=by('craps-clock');
 const status=r.phase==='rolling'?
  (now<Date.parse(r.began_at)?'Dice are in the shooter’s hand':
   now>=Date.parse(r.deadline)-600?'Roll total · '+(r.one+r.two):'Dice in motion'):
  r.phase==='betting'?(seconds?'Bets close in '+seconds+'s':'Bets locked · Shooter can roll'):'';
 if(clock&&clock.textContent!==status)clock.textContent=status;
 const shoot=by('craps-roll');
 if(shoot)shoot.disabled=Boolean(seconds)||busy;
 if(r.phase==='betting'&&!seconds)document.querySelectorAll('[data-craps-bet]').forEach(b=>b.disabled=true);
 if(r.phase==='rolling'&&now>=Date.parse(r.deadline)-600){
  document.querySelector('.craps-shot')?.classList.add('craps-reveal');
 }
}

function renderCraps(){
 const setup=by('craps-settings')?.open;
 app.innerHTML=crapsRender();
 if(setup&&by('craps-settings'))by('craps-settings').open=true;
 animateCraps();
 crapsClock();
}

function setCrapsRound(next){
 const changed=crapsRound?.rev!==next.rev;
 if(!crapsRound?.point&&next.point&&['pass','dont'].includes(crapsSpot))crapsSpot='six';
 crapsOffset=Date.parse(next.server_time)-Date.now();
 crapsRound=next;
 if(changed)render();
 crapsClock();
}

async function pollCraps(){
 if(!crapsRound||crapsLoading||busy||document.hidden)return;
 const previous=crapsRound;
 crapsLoading=true;
 try{
  const next=await rpc('fc_craps_state');
  if(!busy&&crapsRound===previous)setCrapsRound(next);
 }catch(error){
  if(crapsRound===previous&&['Room unavailable','Active invitation required'].includes(error.message)){
   crapsRound=null;
   lastClub=0;
   await refresh();
  }
 }finally{crapsLoading=false;}
}
setInterval(pollCraps,1500);
setInterval(crapsClock,150);

async function crapsClick(command,value){
 if(command==='craps-open'){
  crapsSpot='pass';
  setCrapsRound(await rpc('fc_craps_state'));
  return;
 }
 if(command==='craps-exit'){crapsRound=null;lastClub=0;await refresh();return;}
 if(command==='craps-spot'){crapsSpot=value;render();return;}
 const r=crapsRound;
 const payload={p_cmd:command==='craps-bet'?'bet':value,p_rev:r.rev};
 if(command==='craps-bet'){payload.p_kind=crapsSpot;payload.p_value=Number(value);}
 if(value==='clear')payload.p_kind=crapsSpot;
 if(value==='pick')payload.p_value=Number(val('craps-picker'));
 if(value==='settings'){
  payload.p_value=Number(val('craps-comeout'));
  payload.p_point_seconds=Number(val('craps-point-time'));
 }
 const next=await rpc('fc_craps_action',payload);
 setCrapsRound(next);
 if(value==='take'&&next.phase==='open')tell('The table updated. Tap Take the dice again.');
 if(payload.p_cmd==='bet'&&(next.bets[payload.p_kind]||0)!==(r.bets[payload.p_kind]||0)+payload.p_value){
  tell(next.phase==='betting'?'The table updated. Tap a chip again.':'Betting closed before your chip was placed.');
 }
 if(payload.p_cmd==='clear'&&next.bets[payload.p_kind]){
  tell(next.phase==='betting'?'The table updated. Tap Clear spot again.':'Betting closed before this spot could be cleared.');
 }
}
