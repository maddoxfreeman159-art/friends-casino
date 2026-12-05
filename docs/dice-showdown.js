let diceRound=null;
let diceReading=false;
let diceOffset=0;
const diceSpots=[[],[5],[1,9],[1,5,9],[1,3,7,9],[1,3,5,7,9],[1,3,4,6,7,9]];
const diceAngles=[[],[0,0],[-90,0],[0,-90],[0,90],[90,0],[0,180]];

function diceLobby(){
 if(!pokerPreview)return '';
 return '<article class="salon-table dice-lobby"><div class="table-photo dice-room-photo"></div>'+
  '<div class="table-info"><small>PRIVATE PRACTICE</small><h3>Dice Showdown</h3>'+
  '<p>2–8 players · Highest roll takes the pot</p>'+btn('dice-open','Test Dice Showdown')+'</div></article>';
}

function diceCube(value,index,rolling){
 const [x,y]=diceAngles[value];
 const frames=diceSpots.slice(1).map((spots,i)=>'<span class="dice-face dice-face-'+(i+1)+'">'+
  spots.map(spot=>'<i style="grid-area:'+Math.ceil(spot/3)+' / '+((spot-1)%3+1)+'"></i>').join('')+'</span>').join('');
 return '<div class="dice-piece" role="img" aria-label="'+(rolling?'Rolling die':'Die showing '+value)+'">'+
  '<div class="dice-cube" aria-hidden="true" data-die="'+value+'" data-die-index="'+index+'" style="--rx:'+x+'deg;--ry:'+y+'deg">'+frames+'</div></div>';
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
   (hasRoll?'<div class="dice-pair">'+diceCube(seat.one,0,activeRoll)+diceCube(seat.two,1,activeRoll)+'</div>':'')+
   '<span'+(activeRoll?' class="dice-roll-result"':'')+'>'+(activeRoll?'Waiting to roll':hasRoll?seat.one+seat.two:'Ready')+
   (r.round>1&&!seat.competing?' · Out of tiebreaker':'')+'</span></li>';
 }).join('');
 let actions='';
 if(waiting){
  actions=mine?btn('dice-action','Leave seat','leave','secondary')+
   (r.seats.length>=2?btn('dice-action','Roll the dice','start'):''):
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
  '<div class="dice-felt" aria-label="Neon dice table"><ol class="dice-lanes">'+lanes+'</ol></div>'+
  '<div class="dice-actions">'+actions+'</div><details><summary>How to play</summary>'+
  '<p>Choose the listed buy-in and join the table. Each player rolls two dice in turn. The highest total wins the full pot. Tied leaders roll again for the original pot until there is one winner.</p></details></section>';
}

function diceFrames(value,index,railOffset=-46){
 const [x,y]=diceAngles[value], side=index===0?-1:1;
 return [
  {transform:'translate3d('+side*22+'px,34px,22px) rotateX(20deg) rotateY(35deg)',offset:0},
  {transform:'translate3d('+side*6+'px,'+railOffset+'px,16px) rotateX(520deg) rotateY('+side*350+'deg)',offset:.24,easing:'ease-out'},
  {transform:'translate3d('+side*15+'px,'+Math.round(railOffset*.42)+'px,6px) rotateX(750deg) rotateY('+side*570+'deg)',offset:.43},
  {transform:'translate3d('+side*6+'px,10px,10px) rotateX(940deg) rotateY('+side*688+'deg)',offset:.60},
  {transform:'translate3d('+side*2+'px,-4px,1px) rotateX('+(x+1080)+'deg) rotateY('+(y+720)+'deg)',offset:.85,easing:'ease-out'},
  {transform:'translate3d(0,0,0) rotateX('+(x+1080)+'deg) rotateY('+(y+720)+'deg)',offset:1}
 ];
}
function diceTimeline(round,now=Date.now()+diceOffset){
 const rollers=round.seats.filter(seat=>seat.competing);
 const duration=Date.parse(round.ends_at)-Date.parse(round.began_at);
 const elapsed=Math.max(0,Math.min(duration,now-Date.parse(round.began_at)));
 const perPlayer=duration/Math.max(1,rollers.length);
 return {rollers,duration,elapsed,perPlayer,active:Math.min(rollers.length,Math.floor(elapsed/perPlayer))};
}
function animateDice(){
 const r=diceRound;
 if(r.phase!=='rolling')return;
 const timeline=diceTimeline(r);
 const reduced=matchMedia('(prefers-reduced-motion: reduce)').matches;
 document.querySelector('.dice-room')?.classList.toggle('dice-reduced-motion',reduced);
 if(reduced)return;
 const rail=document.querySelector('.dice-felt')?.getBoundingClientRect();
 for(const lane of document.querySelectorAll('[data-roll-index]')){
  const index=Number(lane.dataset.rollIndex);
  lane.querySelectorAll('.dice-cube').forEach((cube,die)=>{
   const railOffset=rail?Math.min(-20,rail.top+rail.height*.18-cube.parentElement.getBoundingClientRect().top):-46;
   const motion=cube.animate(diceFrames(Number(cube.dataset.die),Number(cube.dataset.dieIndex),railOffset),{
    delay:index*timeline.perPlayer,duration:timeline.perPlayer,fill:'both'
   });
   motion.currentTime=timeline.elapsed;
   if(index===timeline.rollers.length-1&&die===0)motion.onfinish=()=>{if(diceRound?.rev===r.rev)pollDice();};
  });
 }
}
function updateDiceClock(){
 const clock=by('dice-clock');
 if(clock&&diceRound?.ends_at)clock.textContent=Math.max(0,Math.ceil((Date.parse(diceRound.ends_at)-Date.now()-diceOffset)/1000))+'s';
 if(diceRound?.phase!=='rolling')return;
 const {rollers,active}=diceTimeline(diceRound);
 const current=rollers[active];
 const status=by('dice-roll-status');
 const message=current?(current.mine?'You’re rolling':current.name+' is rolling')+' · '+(active+1)+' of '+rollers.length:'Rolls complete';
 if(status&&status.textContent!==message)status.textContent=message;
 for(const lane of document.querySelectorAll('[data-roll-index]')){
  const index=Number(lane.dataset.rollIndex);
  const state=index<active?'complete':index===active?'rolling':'waiting';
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
setInterval(updateDiceClock,300);

async function diceClick(command,value){
 if(command==='dice-open'){setDiceRound(await rpc('fc_dice_state'));return;}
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
