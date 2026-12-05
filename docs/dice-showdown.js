let diceRound=null;
let diceReading=false;
let diceOffset=0;
let diceShot=null;
let diceFinalRoll=null;
const diceSpots=[[],[5],[1,9],[1,5,9],[1,3,7,9],[1,3,5,7,9],[1,3,4,6,7,9]];
const diceAngles=[[],[0,0],[-90,0],[0,-90],[0,90],[90,0],[0,180]];

function diceLobby(){
 if(!pokerPreview)return '';
 return '<article class="salon-table dice-lobby"><div class="table-photo dice-room-photo"></div>'+
  '<div class="table-info"><small>PRIVATE PRACTICE</small><h3>Dice Showdown</h3>'+
  '<p>2–8 players · Highest roll takes the pot</p>'+btn('dice-open','Test Dice Showdown')+'</div></article>';
}

function diceCube(value,rolling){
 const [x,y]=diceAngles[value];
 const frames=diceSpots.slice(1).map((spots,i)=>'<span class="dice-face dice-face-'+(i+1)+'">'+
  spots.map(spot=>'<i style="grid-area:'+Math.ceil(spot/3)+' / '+((spot-1)%3+1)+'"></i>').join('')+'</span>').join('');
 return '<div class="dice-piece" role="img" aria-label="'+(rolling?'Rolling die':'Die showing '+value)+'">'+
  '<div class="dice-cube" aria-hidden="true" style="--rx:'+x+'deg;--ry:'+y+'deg">'+frames+'</div></div>';
}

function diceRender(){
 const r=diceRound, waiting=r.phase==='waiting',rolling=r.phase==='rolling',tie=r.phase==='tiebreak';
 const mine=r.seats.some(s=>s.mine), winner=r.seats.find(s=>s.seat===r.winner);
 const rollers=rolling?r.seats.filter(seat=>seat.competing):[];
 const status=winner?esc(winner.name)+' wins '+playMoney(r.pot/100):tie?'Tie for the lead · Reroll in <time id="dice-clock"></time>':
  rolling?(r.round>1?'Tiebreaker in play':'Dice in play'):r.seats.length<2?'Waiting for two players':r.seats.length+' players ready';
 const lanes=r.seats.map(seat=>{
  const activeRoll=rolling&&seat.competing;
  const hasRoll=seat.one!=null&&seat.two!=null;
  const rollIndex=rollers.indexOf(seat);
  return '<li class="dice-lane'+(winner?.seat===seat.seat||tie&&seat.competing?' dice-leader':'')+
   '"'+(activeRoll?' data-roll-index="'+rollIndex+'" data-roll-state="waiting"':'')+'>'+
   '<strong>'+esc(seat.name)+(seat.mine?' · You':'')+'</strong>'+
   (hasRoll?'<div class="dice-pair">'+diceCube(seat.one,activeRoll)+diceCube(seat.two,activeRoll)+'</div>':'')+
   '<span'+(activeRoll?' class="dice-roll-result"':'')+'>'+(activeRoll?'Waiting to roll':hasRoll?seat.one+seat.two:'Ready')+
   (r.round>1&&!seat.competing?' · Out of tiebreaker':'')+'</span></li>';
 }).join('');
 let actions='';
 if(waiting){
  actions=mine?btn('dice-action','Leave seat','leave','secondary')+
   (r.seats.length>=2?btn('dice-action','Start rolls','start'):''):
   btn('dice-action','Join · '+playMoney(r.entry/100),'join');
  if(showdownStatus.owner)actions+='<label>Buy-in<select id="dice-entry">'+[50,100,200,500].map(n=>'<option value="'+n+'" '+
   (n===r.entry?'selected':'')+'>'+playMoney(n/100)+'</option>').join('')+'</select></label>'+
   btn('dice-action','Save buy-in','entry','secondary');
 }else if(winner&&mine)actions=btn('dice-action','Set up next match','next');
 return '<section class="dice-room"><div class="dice-nav">'+btn('dice-exit','← Lobby','','secondary')+
  '<span>Private practice · Play chips only</span></div><h1>Dice Showdown</h1>'+
  '<div class="dice-meters"><div><small>Buy-in</small><strong>'+playMoney(r.entry/100)+'</strong></div>'+
  '<div><small>Pot</small><strong>'+playMoney((waiting?r.entry*r.seats.length:r.pot)/100)+'</strong></div>'+
  '<div><small>Test balance</small><strong>'+playMoney(r.balance/100)+'</strong></div></div>'+
  '<p class="dice-status" id="dice-roll-status" aria-live="polite">'+status+'</p>'+
  '<div class="dice-felt"><div class="dice-camera"><div class="dice-track"></div></div>'+
  '<div class="dice-hand-layer" aria-hidden="true"></div></div><ol class="dice-lanes" aria-label="Player rolls">'+lanes+'</ol>'+
  '<div class="dice-actions">'+actions+'</div><details><summary>How to play</summary>'+
  '<p>Choose the listed buy-in and join the table. The host shoots first when seated. Each player rolls two dice in turn. The highest total wins the full pot. Tied leaders roll again for the original pot until there is one winner.</p></details></section>';
}

// The camera, hand, and both dice share the server's turn clock.
function diceThrowFrames(index){
 const side=index===0?-1:1;
 const points=[
  [0,side*5-14,88,1.12,'ease-out'],
  [.13,side*7-11,76,1.08,'ease-in-out'],
  [.34,side*10-2,54,.83,'ease-in'],
  [.50,side*13,41,.68,'ease-out'],
  [.63,side*16,54,.78,'ease-in'],
  [.73,side*15,49,.74,'ease-out'],
  [.84,side*14,53,.80,'ease-out'],
  [1,side*14,53,.80]
 ];
 return points.map(([offset,x,y,scale,easing])=>({
  offset,left:(50+x)+'%',top:y+'%',transform:'translate(-50%,-50%) scale('+scale+')',
  easing
 }));
}
function diceTumbleFrames(value,index){
 const [x,y]=diceAngles[value],side=index===0?-1:1;
 return [
  {offset:0,transform:'rotateX(36deg) rotateY(22deg)'},
  {offset:.50,transform:'rotateX(702deg) rotateY('+side*510+'deg)'},
  {offset:.73,transform:'rotateX(1080deg) rotateY('+side*700+'deg)'},
  {offset:.84,transform:'rotateX('+(x+1080)+'deg) rotateY('+(y+side*720)+'deg)'},
  {offset:1,transform:'rotateX('+(x+1080)+'deg) rotateY('+(y+side*720)+'deg)'}
 ];
}
function diceTimeline(round,now=Date.now()+diceOffset){
 const rollers=round.seats.filter(seat=>seat.competing);
 const start=Date.parse(round.began_at);
 const duration=Date.parse(round.ends_at)-start;
 const elapsed=Math.max(0,Math.min(duration,now-start));
 const perPlayer=duration/Math.max(1,rollers.length);
 return {rollers,elapsed,perPlayer,starting:now<start,active:elapsed>=duration?rollers.length:Math.floor(elapsed/perPlayer)};
}
function animateDice(){
 diceShot=null; // The room DOM has just been rendered.
}

function showDiceShot(timeline){
 const camera=document.querySelector('.dice-camera');
 const track=camera?.querySelector('.dice-track');
 if(!track)return;
 const hand=document.querySelector('.dice-hand-layer');
 const reduced=matchMedia('(prefers-reduced-motion: reduce)').matches;
 document.querySelector('.dice-room').classList.toggle('dice-reduced-motion',reduced);
 const current=timeline&&!timeline.starting?timeline.rollers[timeline.active]:null;
 const finished=timeline&&!timeline.starting?timeline.rollers.at(-1):null;
 const roll=current||(timeline?finished:diceFinalRoll);
 const key=roll?[diceRound.rev,roll.seat,Boolean(current),reduced].join(':'):'empty';
 const elapsed=current?timeline.elapsed-timeline.active*timeline.perPlayer:0;
 if(diceShot?.key===key){
  for(const motion of diceShot.motions){
   if(Math.abs(motion.currentTime-elapsed)>220)motion.currentTime=elapsed;
  }
  return;
 }
 diceShot?.motions.forEach(motion=>motion.cancel());
 const motions=[];
 diceShot={key,motions};
 track.replaceChildren();
 hand.classList.remove('dice-hand-active');
 camera.classList.toggle('dice-camera-settled',Boolean(roll&&!current));
 if(!roll||(reduced&&current))return;

 const moving=Boolean(current);
 const animate=(element,frames)=>{
  const motion=element.animate(frames,{duration:timeline.perPlayer,fill:'both'});
  motion.currentTime=elapsed;
  motions.push(motion);
 };
 [roll.one,roll.two].forEach((value,index)=>{
  const die=document.createElement('div');
  die.className='dice-flight';
  die.classList.toggle('dice-flight-right',index===1);
  die.innerHTML=diceCube(value,moving);
  track.append(die);
  if(moving){
   animate(die,diceThrowFrames(index));
   animate(die.querySelector('.dice-cube'),diceTumbleFrames(value,index));
  }
 });
 if(!moving)return;
 hand.classList.add('dice-hand-active');
 animate(hand,[
  {offset:0,opacity:0,transform:'translate(-26%,25%) rotate(-10deg)'},
  {offset:.07,opacity:1,transform:'translate(-6%,7%) rotate(-5deg)'},
  {offset:.15,opacity:1,transform:'translate(12%,-10%) rotate(5deg)'},
  {offset:.27,opacity:.7,transform:'translate(4%,14%) rotate(2deg)'},
  {offset:.39,opacity:0,transform:'translate(-24%,35%) rotate(-8deg)'},
  {offset:1,opacity:0,transform:'translate(-24%,35%) rotate(-8deg)'}
 ]);
 animate(camera,[
  {offset:0,transform:'scale(1)'},
  {offset:.13,transform:'scale(1)',easing:'ease-in-out'},
  {offset:.70,transform:'scale(1.32)'},
  {offset:1,transform:'scale(1.32)'}
 ]);
}
function updateDiceClock(){
 const clock=by('dice-clock');
 if(clock&&diceRound?.ends_at)clock.textContent=Math.max(0,Math.ceil((Date.parse(diceRound.ends_at)-Date.now()-diceOffset)/1000))+'s';
 if(!diceRound)return;
 const timeline=diceRound.phase==='rolling'?diceTimeline(diceRound):null;
 showDiceShot(timeline);
 if(!timeline)return;
 const {rollers,active,starting}=timeline;
 const current=rollers[active];
 const status=by('dice-roll-status');
 const message=current?(starting?(current.mine?'You roll first':current.name+' rolls first'):(current.mine?'You’re rolling':current.name+' is rolling'))+' · '+(active+1)+' of '+rollers.length:'Rolls complete';
 if(status&&status.textContent!==message)status.textContent=message;
 for(const lane of document.querySelectorAll('[data-roll-index]')){
  const index=Number(lane.dataset.rollIndex);
  const state=index<active?'complete':index===active&&!starting?'rolling':'waiting';
  if(lane.dataset.rollState===state)continue;
  lane.dataset.rollState=state;
  lane.querySelector('.dice-roll-result').textContent=state==='complete'?rollers[index].one+rollers[index].two:
   state==='rolling'?'Rolling…':'Waiting to roll';
  if(state==='complete')lane.querySelectorAll('.dice-piece').forEach((piece,die)=>{
   piece.setAttribute('aria-label','Die showing '+(die===0?rollers[index].one:rollers[index].two));
  });
 }
}
function setDiceRound(next){
 const changed=!diceRound||next.rev!==diceRound.rev||
  next.seats.map(s=>s.seat).join()!==diceRound.seats.map(s=>s.seat).join();
 if(next.phase==='waiting')diceFinalRoll=null;
 if(diceRound?.phase==='rolling'&&['settled','tiebreak'].includes(next.phase)){
  diceFinalRoll=diceRound.seats.filter(seat=>seat.competing).at(-1);
 }else if(next.phase==='settled'&&!diceFinalRoll){
  diceFinalRoll=next.seats.find(seat=>seat.competing&&seat.one!=null&&seat.two!=null&&seat.seat===next.winner);
 }
 diceOffset=Date.parse(next.server_time)-Date.now();
 diceRound=next;
 if(changed)render();
 updateDiceClock();
}
async function pollDice(){
 if(!diceRound||diceReading||busy||document.hidden)return;
 const previous=diceRound;
 diceReading=true;
 try{
  const next=await rpc('fc_dice_state');
  if(diceRound===previous&&!busy)setDiceRound(next);
 }catch(error){
  if(error.message==='Room unavailable'&&diceRound===previous){diceRound=null;lastClub=0;await refresh();}
 }finally{diceReading=false;}
}
setInterval(pollDice,1800);
setInterval(updateDiceClock,100);

async function diceClick(command,value){
 if(command==='dice-open'){diceFinalRoll=null;setDiceRound(await rpc('fc_dice_state'));return;}
 const r=diceRound;
 if(command==='dice-exit'){
  if(r.phase==='waiting'&&r.seats.some(seat=>seat.mine))await rpc('fc_dice_action',{p_cmd:'leave',p_rev:r.rev});
  diceRound=null;lastClub=0;await refresh();return;
 }
 if(command==='dice-action'){
  const payload={p_cmd:value,p_rev:r.rev};
  if(value==='entry')payload.p_entry=Number(val('dice-entry'));
  if(['join','start'].includes(value))payload.p_entry=r.entry;
  setDiceRound(await rpc('fc_dice_action',payload));
 }
}
