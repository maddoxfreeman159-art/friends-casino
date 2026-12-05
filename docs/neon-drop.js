let dropRound=null;
let dropReading=false;
let dropClockOffset=0;
const dropDuration=9000;
const dropRows=13;
const dropColors=['#53deff','#f990fc','#77f4bf','#ffcb74','#b6a1ff','#ff8fa4','#7bafff','#d2ee7b'];
const dropMoney=cents=>playMoney(cents/100);

function dropPegRow(row,count){
 const columns=Math.min(3+row,count+1-row%2);
 const step=84/count;
 return Array.from({length:columns},(_,i)=>50+(i-(columns-1)/2)*step);
}

function dropJoinSeconds(round,now=Date.now()+dropClockOffset){
 return round.phase==='waiting'&&round.seats.length&&round.ends_at
  ? Math.max(0,Math.ceil((Date.parse(round.ends_at)-now)/1000)):0;
}

function dropLobby(){
 if(!pokerPreview)return '';
 return '<article class="salon-table neon-drop-lobby"><div class="table-photo neon-drop-photo"></div>'+
  '<div class="table-info"><small>PRIVATE PRACTICE</small><h3>Neon Drop</h3><p>1–8 players in practice · Winner takes the pot</p>'+
  btn('drop-open','Test Neon Drop')+'</div></article>';
}

function dropRender(){
 const r=dropRound,waiting=r.phase==='waiting',dropping=r.phase==='dropping';
 const mine=r.seats.some(seat=>seat.mine);
 const winner=r.phase==='settled'?r.seats[r.landing%r.seats.length]:null;
 const count=r.slot_count,seats=r.seats;
 const pegs=Array.from({length:dropRows},(_,row)=>{
  return dropPegRow(row,count).map(x=>
   '<span class="drop-peg" style="--x:'+x+'%;--y:'+(11+row*6.25)+'%"></span>').join('');
 }).join('');
 const slots=Array.from({length:count},(_,i)=>{
  const seat=seats.length?seats[i%seats.length]:null;
  const name=seat?.name||'Open';
  return '<li class="'+(winner&&i===r.landing?'drop-hit':'')+'" title="'+esc(name)+'" style="--slot-color:'+
   (seat?dropColors[i%seats.length]:'#8795bc')+'"><span>'+esc(name)+'</span></li>';
 }).join('');
 let actions='';
 if(waiting){
  const seconds=dropJoinSeconds(r);
  actions=mine?'<button type="button" id="drop-start" data-cmd="drop-action" data-value="start"'+
    (seconds?' disabled':'')+'>Drop the puck</button>'+btn('drop-action','Leave game','leave','secondary'):
   btn('drop-action','Join game · '+dropMoney(r.entry),'join');
  if(showdownStatus.owner)actions+='<label>Buy-in<select id="drop-entry">'+[50,100,200,500].map(n=>'<option value="'+n+'" '+
   (n===r.entry?'selected':'')+'>'+dropMoney(n)+'</option>').join('')+'</select></label>'+
   btn('drop-action','Save buy-in','entry','secondary');
 }else if(winner&&mine)actions=btn('drop-action','Set up next drop','next');
 const message=winner?esc(winner.name)+' wins '+dropMoney(r.pot):
  dropping?'Puck in play':seats.length===0?'Join to open the next round':seats.length===1?'1 player joined':seats.length+' players joined';
 const people=seats.map((seat,i)=>'<li style="--slot-color:'+dropColors[i]+'">'+esc(seat.name)+(seat.mine?' · You':'')+'</li>').join('');
 const chance=seats.length>1?'<span> · '+new Intl.NumberFormat('en-US',{maximumFractionDigits:2}).format(100/seats.length)+'% each</span>':'';
 return '<section class="neon-drop-room"><div class="neon-drop-nav">'+btn('drop-exit','← Lobby','','secondary')+
  '<span>Private practice · Play chips only</span></div>'+
  '<div class="neon-machine"><h1>Neon Drop</h1><div class="drop-meters">'+
  '<div><small>Buy-in</small><strong>'+dropMoney(r.entry)+'</strong></div>'+
  '<div><small>Pot</small><strong>'+dropMoney(waiting?r.entry*seats.length:r.pot)+'</strong></div>'+
  '<div><small>Test balance</small><strong>'+dropMoney(r.balance)+'</strong></div></div>'+
  '<p class="drop-status" aria-live="polite">'+message+'</p>'+
  (waiting&&seats.length?'<p class="drop-countdown" id="drop-countdown"></p>':'')+
  '<div class="drop-actions">'+actions+'</div>'+
  '<div class="drop-board" aria-label="Tall pegboard">'+pegs+
  '<div id="neon-puck" class="neon-puck" aria-hidden="true"></div></div>'+
  '<ol class="drop-slots" aria-label="Landing slots" style="--slots:'+count+'">'+slots+'</ol>'+
  '</div>'+
  '<p class="drop-seated">'+seats.length+' of 8 seated'+chance+'</p>'+
  (people?'<ul class="drop-roster" aria-label="Seated players">'+people+'</ul>':'')+
  '<details><summary>How to play</summary><p>The first player to join starts a 10-second countdown. When it ends, any seated player can drop the puck. Everyone has the same chance. The server picks a landing slot, then everyone watches the same nine-second drop. The player named in that slot wins the full pot. In solo practice, all eight slots are yours and you get your buy-in back.</p></details></section>';
}

function dropRoute(landing,count,seed){
 const end=100*(landing+.5)/count;
 const step=84/count;
 let random=seed;
 const nextRandom=()=>{
  random=(Math.imul(1664525,random)+1013904223)>>>0;
  return random/4294967296;
 };
 const direction=nextRandom()<.5?-1:1;
 const guides=[50,50+direction*(25+nextRandom()*7),50-direction*(13+nextRandom()*11),end];
 let previous=[{x:50,cost:0,path:[]}];
 for(let row=0;row<dropRows;row++){
  const progress=row/(dropRows-1)*3;
  const segment=Math.min(2,Math.floor(progress));
  const target=guides[segment]+(guides[segment+1]-guides[segment])*(progress-segment);
  previous=dropPegRow(row,count).map(x=>{
   const prior=previous.reduce((best,point)=>{
    const distance=Math.abs(x-point.x);
    const cost=point.cost+Math.max(0,distance-1.6*step)**2*12+(distance<step*.35?12:0);
    return cost<best.cost?{cost,path:point.path}:best;
   },{cost:Infinity});
   return {x,cost:prior.cost+(x-target+(nextRandom()-.5)*step*.7)**2,path:[...prior.path,x]};
  });
 }
 return previous.reduce((best,point)=>{
  const cost=point.cost+Math.abs(point.x-end)**2*10;
  return cost<best.cost?{cost,path:point.path}:best;
 },{cost:Infinity}).path;
}

function dropFrames(landing,count,seed){
 const end=100*(landing+.5)/count;
 const route=dropRoute(landing,count,seed);
 const frames=[{left:'50%',top:'3%',offset:0,easing:'cubic-bezier(.45,.04,.89,.68)'}];
 route.forEach((x,row)=>{
  const y=11+row*6.25;
  const next=route[row+1]??end;
  const time=.07+row*.066;
  const spring=row%3===1?9:6;
  frames.push(
   {left:x+'%',top:'calc('+y+'% - 12px)',offset:time,easing:'cubic-bezier(.16,.64,.41,1)'},
   {left:(x+(next-x)*.37)+'%',top:'calc('+y+'% - '+(12+spring)+'px)',offset:time+.022,
    easing:'cubic-bezier(.55,.05,.84,.61)'}
  );
 });
 frames.push(
  {left:end+'%',top:'98%',offset:.957,easing:'ease-out'},
  {left:end+'%',top:'calc(98% - 4px)',offset:.976,easing:'ease-in'},
  {left:end+'%',top:'98%',offset:1}
 );
 return frames;
}

function updateDropClock(){
 if(!dropRound)return;
 const clock=by('drop-countdown');
 const start=by('drop-start');
 const seconds=dropJoinSeconds(dropRound);
 const message=seconds?'Join window · '+seconds+'s':start?'Ready to drop':'Join before the puck drops';
 if(clock&&clock.textContent!==message)clock.textContent=message;
 if(start)start.disabled=seconds>0;
}

function animateDrop(){
 const puck=by('neon-puck');
 if(!puck||dropRound.landing===null)return;
 const r=dropRound;
 const x=100*(r.landing+.5)/r.slot_count;
 if(r.phase==='settled'){
  puck.style.left=x+'%';puck.style.top='98%';return;
 }
 if(matchMedia('(prefers-reduced-motion: reduce)').matches){puck.classList.add('drop-puck-rest');return;}
 const motion=puck.animate(dropFrames(r.landing,r.slot_count,r.seed),{duration:dropDuration,fill:'forwards'});
 motion.currentTime=Math.max(0,Math.min(dropDuration,Date.now()+dropClockOffset-Date.parse(r.began_at)));
 motion.onfinish=()=>{if(dropRound?.rev===r.rev)pollDrop();};
}

function setDropRound(next){
 const starting=next.phase==='dropping'&&dropRound?.phase!=='dropping';
 const changed=!dropRound||next.rev!==dropRound.rev||
  next.seats.map(s=>s.seat).join()!==dropRound.seats.map(s=>s.seat).join();
 dropClockOffset=Date.parse(next.server_time)-Date.now();
 dropRound=next;
 if(changed)render();
 updateDropClock();
 if(starting)document.querySelector('.drop-board')?.scrollIntoView({block:'start'});
}
async function pollDrop(){
 if(!dropRound||dropReading||busy||document.hidden)return;
 const previous=dropRound;dropReading=true;
 try{
  const next=await rpc('fc_neon_drop_state');
  if(!busy&&dropRound===previous)setDropRound(next);
 }catch(error){
  if(error.message==='Room unavailable'&&dropRound===previous){dropRound=null;lastClub=0;await refresh();}
 }finally{dropReading=false;}
}
setInterval(pollDrop,1800);
setInterval(updateDropClock,200);

async function dropClick(command,value){
 if(command==='drop-open'){setDropRound(await rpc('fc_neon_drop_state'));return;}
 const r=dropRound;
 if(command==='drop-exit'){
  if(r.phase==='waiting'&&r.seats.some(seat=>seat.mine))await rpc('fc_neon_drop_action',{p_cmd:'leave',p_rev:r.rev});
  dropRound=null;lastClub=0;await refresh();return;
 }
 if(command==='drop-action'){
  const payload={p_cmd:value,p_rev:r.rev};
  if(value==='entry')payload.p_entry=Number(val('drop-entry'));
  if(['join','start'].includes(value))payload.p_entry=r.entry;
  let next=await rpc('fc_neon_drop_action',payload);
  if(value==='join'&&next.phase==='waiting'&&next.rev===r.rev+1&&next.entry===r.entry&&
   !next.seats.some(seat=>seat.mine)){
   next=await rpc('fc_neon_drop_action',{...payload,p_rev:next.rev});
  }
  setDropRound(next);
 }
}
