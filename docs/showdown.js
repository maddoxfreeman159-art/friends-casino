let showdownStatus={};
let showdownMode=null;
let showdownRound=null;
let showdownClockOffset=0;
let showdownPolling=false;
let showdownFreshDeal=false;

function showdownLobby(){
 if(!showdownStatus.live&&!showdownStatus.preview&&!showdownStatus.resume)return '';
 const buttons=(showdownStatus.live||showdownStatus.resume?btn('showdown-open',showdownStatus.resume?'View your match':'Enter Showdown'):'')+
  (showdownStatus.preview?btn('showdown-open','Test Showdown','preview','secondary'):'');
 return '<article class="salon-table showdown-lobby"><div class="table-photo copper-lobby-photo"></div><div class="table-info">'+
  '<small>PLAYER VS PLAYER</small><h3>Blackjack Showdown</h3><p>'+
  playMoney(showdownStatus.buy_in/100)+' buy-in · 4–5 seats</p>'+buttons+'</div></article>';
}

function showdownDashboard(){
 if(!showdownStatus.owner)return '';
 const options=(values,selected,label)=>values.map(value=>'<option value="'+value+'" '+(value===selected?'selected':'')+'>'+label(value)+'</option>').join('');
 return '<details id="showdown-controls"><summary>Blackjack Showdown controls</summary>'+
  '<p>'+(showdownStatus.live?'Available to members.':'Private preview for Maddox and Jay.')+'</p>'+
  '<label><input id="showdown-live" type="checkbox" '+(showdownStatus.live?'checked':'')+'> Show Blackjack Showdown in member lobbies</label>'+
  '<label>Buy-in<select id="showdown-entry">'+options([50,100,200,500],showdownStatus.buy_in,value=>playMoney(value/100))+'</select></label>'+
  '<label>Fee deducted from the pot<select id="showdown-fee">'+options([0,2,3,5],showdownStatus.fee,value=>value?value+'%':'Off')+'</select></label>'+
  btn('showdown-save','Save Showdown settings')+'</details>';
}

function showdownRender(){
 const r=showdownRound;
 const mine=r.seats.find(s=>s.mine);
 const winner=r.seats.find(s=>s.seat===r.winner);
 const waiting=r.phase==='waiting';
 const playing=r.phase==='playing';
 const reveal=r.phase==='reveal';
 const seats=Array.from({length:5},(_,i)=>{
  const seatNo=(i+(mine?.seat||1)-1)%5+1;
  const spot='poker-spot poker-spot-'+i;
  const seat=r.seats.find(s=>s.seat===seatNo);
  if(!seat)return '<li class="'+spot+' poker-empty">Seat '+seatNo+' · Open</li>';
  const hand=seat.cards?.length?seat.cards.map(card).join('')+blackjackHandTotal(seat.cards,'sd-'+seat.seat):
   playing&&seat.contender?Array.from({length:seat.count},()=>'<span class="card back" aria-label="Face-down card"></span>').join(''):'';
  const label=waiting?'Ready':seat.seat===r.winner?'Winner':
   reveal?r.finalists.includes(seat.seat)?'Advances':'Spectating':
   r.phase==='settled'?seat.contender?'Match complete':'Spectated':
   !seat.contender?'Spectating':seat.done?'Locked in':'Playing';
  return '<li class="'+spot+(seat.mine?' poker-own-seat':'')+
   (playing&&seat.contender&&!seat.done?' poker-active-seat':'')+
   (seat.seat===r.winner?' poker-winner-seat':'')+'">'+
   '<div class="poker-nameplate"><strong>'+esc(seat.name)+(seat.mine?' · You':'')+'</strong><small>'+label+'</small></div>'+
   (hand?'<div class="showdown-hand">'+hand+'</div>':'')+'</li>';
 }).join('');
 const clock='<strong id="showdown-clock"></strong>';
 let message,actions='';
 if(waiting){
  message=r.seats.length+' of 5 seats ready';
  if(!mine)actions=btn('showdown-act','Take a seat · '+playMoney(r.entry),'join');
  else actions=btn('showdown-act','Leave seat','leave','secondary')+
   (showdownMode||r.seats.length>=4?btn('showdown-act',showdownMode&&r.seats.length<4?'Start with practice bots':'Start match','start'):'');
 }else if(playing){
  message=(r.hand>1?'Tiebreaker':'Play your hand')+' · '+clock;
  if(mine?.contender&&!mine.done)actions=btn('showdown-act','Hit','hit')+btn('showdown-act','Stand','stand','secondary');
  else if(mine?.contender)actions='<p>Your hand is locked. Waiting for the other players.</p>';
  else actions='<p>You’re watching this hand.</p>';
 }else if(reveal){
  const names=r.seats.filter(seat=>r.finalists.includes(seat.seat)).map(seat=>esc(seat.name));
  message=(r.all_bust?'Everyone still in the hand busted.':'Tie for the lead.')+' Next hand in '+clock;
  actions='<p>'+names.join(', ')+' play for the same pot.</p>';
 }else{
  message=winner?esc(winner.name)+' wins '+playMoney(r.pot-r.fee):'Match complete';
  if(mine&&(showdownMode||r.live))actions=btn('showdown-act','Set up next match','next');
 }
 const amount=waiting?playMoney(r.entry):playMoney(r.pot);
 return '<section class="showdown-room poker-room blackjack-showdown-room"><div class="showdown-nav">'+btn('showdown-exit','← Lobby','','secondary')+
  '<span>'+(showdownMode?'Private practice':'Play chips only')+'</span></div>'+
  '<div class="showdown-table"><h1>Blackjack Showdown</h1>'+
  '<div class="showdown-meters"><div><small>'+(waiting?'Buy-in':'Pot')+'</small><strong>'+amount+'</strong></div>'+
  '<div><small>'+(showdownMode?'Test balance':'Play balance')+'</small><strong>'+playMoney(r.balance)+'</strong></div></div>'+
  '<p class="showdown-status" role="status">'+message+'</p>'+
  '<div class="poker-felt'+(showdownFreshDeal?' poker-fresh-deal':'')+'">'+
  '<img class="poker-dealer-art" src="./images/copper-poker-room.webp" alt="Dealer across the burgundy table">'+
  '<ol class="poker-table-seats" aria-label="Player seats">'+seats+'</ol></div>'+
  '<div class="showdown-actions">'+actions+'</div>'+
  (waiting&&r.fee_percent?'<p class="showdown-note">'+r.fee_percent+'% fee comes out of the pot.</p>':
   r.phase==='settled'&&r.fee?'<p class="showdown-note">'+playMoney(r.fee)+' fee deducted from the pot.</p>':'')+
  '</div><details><summary>How to play</summary><p>Four or five players put in the same buy-in. Hit or stand within 25 seconds. At timeout you automatically stand. Highest total up to 21 takes the pot, and a two-card blackjack beats any other 21.</p>'+
  '<p>Tied leaders play a fresh hand. If everyone busts, the same contenders play again. No extra buy-in for a tiebreaker. The other players can watch.</p></details></section>';
}

function setShowdownRound(next){
 showdownClockOffset=Date.parse(next.server_time)-Date.now();
 const changed=!showdownRound||showdownRound.revision!==next.revision;
 showdownFreshDeal=next.phase==='playing'&&
  (next.hand!==showdownRound?.hand||next.match!==showdownRound?.match);
 showdownRound=next;
 if(changed)render();
 showdownFreshDeal=false;
 updateShowdownClock();
}

function updateShowdownClock(){
 const clock=by('showdown-clock');
 if(clock&&showdownRound?.deadline){
  clock.textContent=Math.max(0,Math.ceil((Date.parse(showdownRound.deadline)-Date.now()-showdownClockOffset)/1000))+'s';
 }
}

async function pollShowdown(){
 if(showdownPolling||showdownMode===null||busy||document.hidden)return;
 const mode=showdownMode;
 const view=showdownRound;
 showdownPolling=true;
 try{
  const next=await rpc('fc_showdown_state',{p_preview:mode});
  if(showdownMode===mode&&showdownRound===view&&!busy)setShowdownRound(next);
 }catch(error){
  if(error.message==='Room unavailable'&&showdownMode===mode){
   showdownMode=null;showdownRound=null;lastClub=0;await refresh();
  }
 }finally{showdownPolling=false}
}
setInterval(pollShowdown,2500);
setInterval(updateShowdownClock,250);

async function showdownAct(command){
 const r=showdownRound;
 const mine=r.seats.find(s=>s.mine);
 const payload={p_preview:showdownMode,p_cmd:command,p_match:r.match,p_hand:r.hand};
 if(command==='hit'||command==='stand')payload.p_step=mine?.step;
 if(command==='join'||command==='start'){
  payload.p_entry=Math.round(r.entry*100);
  payload.p_fee=r.fee_percent;
 }
 setShowdownRound(await rpc('fc_showdown_action',payload));
}

async function showdownClick(command,value){
 if(command==='showdown-open'){
  const p_preview=value==='preview';
  const next=await rpc('fc_showdown_state',{p_preview});
  showdownMode=p_preview;showdownRound=null;setShowdownRound(next);
 }else if(command==='showdown-act'){
  await showdownAct(value);
 }else if(command==='showdown-exit'){
  if(showdownRound.phase==='waiting'&&showdownRound.seats.some(s=>s.mine))await showdownAct('leave');
  showdownMode=null;showdownRound=null;lastClub=0;await refresh();
 }else if(command==='showdown-save'){
  const live=by('showdown-live').checked;
  if(live&&!showdownStatus.live&&!confirm('Open Blackjack Showdown to invited members?'))return;
  showdownStatus=await rpc('fc_showdown_config',{p_live:live,p_buy_in:Number(val('showdown-entry')),p_fee:Number(val('showdown-fee'))});
  render();by('showdown-controls').open=true;
  tell('Showdown settings saved.');
 }
}
