let dropRound=null;
let dropReading=false;
let dropClockOffset=0;
const dropDuration=9000;
const dropRows=13;
const dropColors=['#53deff','#f990fc','#77f4bf','#ffcb74','#b6a1ff','#ff8fa4','#7bafff','#d2ee7b'];
const dropMoney=cents=>playMoney(cents/100);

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
  const columns=Math.min(3+row,count+1);
  const step=Math.min(84/(columns-1),100/count);
  return Array.from({length:columns},(_,i)=>
   '<span class="drop-peg" style="--x:'+(50+(i-(columns-1)/2)*step)+'%;--y:'+(11+row*6.25)+'%"></span>').join('');
 }).join('');
 const slots=Array.from({length:count},(_,i)=>{
  const seat=seats.length?seats[i%seats.length]:null;
  const name=seat?.name||'Open';
  return '<li class="'+(winner&&i===r.landing?'drop-hit':'')+'" title="'+esc(name)+'" style="--slot-color:'+
   (seat?dropColors[i%seats.length]:'#8795bc')+'"><span>'+esc(name)+'</span></li>';
 }).join('');
 let actions='';
 if(waiting){
  actions=mine?btn('drop-action','Leave seat','leave','secondary')+
   btn('drop-action','Drop the puck','start'):
   btn('drop-action','Join · '+dropMoney(r.entry),'join');
  if(showdownStatus.owner)actions+='<label>Buy-in<select id="drop-entry">'+[50,100,200,500].map(n=>'<option value="'+n+'" '+
   (n===r.entry?'selected':'')+'>'+dropMoney(n)+'</option>').join('')+'</select></label>'+
   btn('drop-action','Save buy-in','entry','secondary');
 }else if(winner&&mine)actions=btn('drop-action','Set up next drop','next');
 const message=winner?esc(winner.name)+' wins '+dropMoney(r.pot):
  dropping?'Puck in play':seats.length===0?'Take a seat to begin':seats.length===1?'Solo test · Your buy-in returns when the puck lands':seats.length+' players ready';
 const people=seats.map((seat,i)=>'<li style="--slot-color:'+dropColors[i]+'">'+esc(seat.name)+(seat.mine?' · You':'')+'</li>').join('');
 const chance=seats.length>1?'<span> · '+new Intl.NumberFormat('en-US',{maximumFractionDigits:2}).format(100/seats.length)+'% each</span>':'';
 return '<section class="neon-drop-room"><div class="neon-drop-nav">'+btn('drop-exit','← Lobby','','secondary')+
  '<span>Private practice · Play chips only</span></div>'+
  '<div class="neon-machine"><h1>Neon Drop</h1><div class="drop-meters">'+
  '<div><small>Buy-in</small><strong>'+dropMoney(r.entry)+'</strong></div>'+
  '<div><small>Pot</small><strong>'+dropMoney(waiting?r.entry*seats.length:r.pot)+'</strong></div>'+
  '<div><small>Test balance</small><strong>'+dropMoney(r.balance)+'</strong></div></div>'+
  '<p class="drop-status" aria-live="polite">'+message+'</p>'+
  '<div class="drop-board" aria-label="Tall pegboard">'+pegs+
  '<div id="neon-puck" class="neon-puck" aria-hidden="true"></div></div>'+
  '<ol class="drop-slots" aria-label="Landing slots" style="--slots:'+count+'">'+slots+'</ol>'+
  '<div class="drop-actions">'+actions+'</div></div>'+
  '<p class="drop-seated">'+seats.length+' of 8 seated'+chance+'</p>'+
  (people?'<ul class="drop-roster" aria-label="Seated players">'+people+'</ul>':'')+
  '<details><summary>How to play</summary><p>Join for the listed buy-in. Everyone has the same chance. The server picks a landing slot, then everyone watches the same nine-second drop. The player named in that slot wins the full pot. In solo practice, all eight slots are yours and you get your buy-in back.</p></details></section>';
}

function dropFrames(landing,count,seed){
 const end=100*(landing+.5)/count;
 let random=seed;
 const frames=[{left:'50%',top:'3%',offset:0}];
 for(let row=0;row<dropRows;row++){
  random=(1664525*random+1013904223)>>>0;
  const phase=(row+1)/(dropRows+2);
  const sway=(random/4294967296-.5)*10*(1-phase);
  const x=50+(end-50)*phase+sway;
  const y=9.5+row*6.25;
  const time=.91*Math.pow(phase,1.27);
  frames.push({left:x+'%',top:y+'%',offset:time,easing:'cubic-bezier(.35,0,.87,.68)'});
  if(row>=dropRows-3){
   frames.push({left:(x+(end-x)*.16)+'%',top:(y-1.2)+'%',offset:time+.022,easing:'ease-in-out'});
  }
 }
 frames.push({left:end+'%',top:'96%',offset:.966,easing:'ease-out'},{left:end+'%',top:'98%',offset:1});
 return frames;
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
  setDropRound(await rpc('fc_neon_drop_action',payload));
 }
}
