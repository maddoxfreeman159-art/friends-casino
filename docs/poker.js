let pokerPreview=false;
let pokerRound=null;
let pokerDrawMask=0;
let pokerReading=false;
let pokerFreshDeal=false;
const pokerTitle={holdem:'Texas Hold’em Showdown',draw:'Five-Card Draw'};
const pokerHands=['High card','One pair','Two pair','Three of a kind','Straight','Flush','Full house','Four of a kind','Straight flush'];
const pokerMoney=cents=>playMoney(cents/100);

function pokerLobby(){
 if(!pokerPreview)return '';
 return ['holdem','draw'].map(game=>'<article class="salon-table showdown-lobby"><div class="table-photo copper-lobby-photo"></div>'+
  '<div class="table-info"><small>PRIVATE PRACTICE</small><h3>'+pokerTitle[game]+'</h3>'+
  '<p>'+(game==='holdem'?'Winner-takes-all tournament':'Draw up to three cards · Best hand wins')+'</p>'+
  btn('poker-open','Test '+(game==='holdem'?'Hold’em':'Five-Card Draw'),game)+'</div></article>').join('');
}

function pokerRender(){
 const r=pokerRound, draw=r.game==='draw', mine=r.seats.find(s=>s.mine);
 const waiting=r.phase==='waiting';
 const playing=['betting','drawing'].includes(r.phase);
 const myTurn=playing&&mine?.seat===r.turn;
 const winner=r.seats.find(s=>s.seat===r.winner);
 const due=Math.max(0,r.goal-(mine?.bet||0));
 const awardCount=r.seats.filter(seat=>seat.award>0).length;
 const clock=playing?'<time id="poker-clock"></time>':'';
 const turnName=myTurn?'Your turn':esc(r.seats.find(seat=>seat.seat===r.turn)?.name||'');
 const status=waiting?'Take a seat to start':playing?turnName+' '+clock:
  r.phase==='hand_result'?'Hand complete':winner?esc(winner.name)+' wins '+pokerMoney(r.prize):
  awardCount>1?'Tie · The pot was split':'Hand complete';
 const seats=Array.from({length:5},(_,i)=>{
  const seatNo=(i+(mine?.seat||1)-1)%5+1;
  const spot='poker-spot poker-spot-'+i;
  const seat=r.seats.find(s=>s.seat===seatNo);
  if(!seat)return '<li class="'+spot+' poker-empty">Seat '+seatNo+' · Open</li>';
  const canSelect=seat.mine&&myTurn&&draw;
  const cards=seat.cards?.length?seat.cards.map((value,index)=>canSelect?
   '<button type="button" class="poker-card-choice" data-cmd="poker-card" data-value="'+index+'" aria-label="Toggle card '+(index+1)+' for replacement" aria-pressed="'+Boolean(pokerDrawMask&(1<<index))+'">'+card(value)+'</button>':card(value)).join(''):
   playing&&!seat.folded?Array.from({length:seat.count},()=>'<span class="card back" aria-label="Face-down card"></span>').join(''):'';
  const detail=waiting?'Ready':seat.folded?'Folded':!draw?'Stack '+seat.stack+(playing&&seat.bet?' · Bet '+seat.bet:''):'';
  const prize=seat.award?(draw?pokerMoney(seat.award):seat.award+' table chips'):'';
  return '<li class="'+spot+(seat.mine?' poker-own-seat':'')+
   (playing&&seat.seat===r.turn?' poker-active-seat':'')+(seat.seat===r.winner?' poker-winner-seat':'')+'"><div class="poker-nameplate"><strong>'+
   esc(seat.name)+(seat.mine?' · You':'')+'</strong><small>'+detail+(prize?' · Won '+prize:'')+
   (seat.rank!=null?' · '+pokerHands[seat.rank]:'')+'</small></div>'+
   (cards?'<div class="showdown-hand">'+cards+'</div>':'')+'</li>';
 }).join('');
 let actions='';
 if(waiting){
  actions=mine?btn('poker-action','Leave seat','leave','secondary')+btn('poker-action','Start with practice bots','start'):
   btn('poker-action','Take a seat · '+pokerMoney(r.entry),'join');
  if(showdownStatus.owner)actions+='<label>Buy-in<select id="poker-entry">'+[50,100,200,500].map(n=>'<option value="'+n+'" '+
   (r.entry===n?'selected':'')+'>'+pokerMoney(n)+'</option>').join('')+'</select></label>'+btn('poker-action','Save buy-in','entry','secondary');
 }else if(myTurn&&draw){
  actions=btn('poker-action',pokerDrawMask?'Draw selected cards':'Keep all five','draw');
 }else if(myTurn){
  actions=btn('poker-action',due?(due>=mine.stack?'Call all-in · ':'Call · ')+Math.min(due,mine.stack):'Check','call')+
   (r.raises<4&&mine.stack>=due+r.raise_size&&r.seats.some(s=>!s.mine&&!s.folded&&s.stack>0)?
    btn('poker-action',(r.goal?'Raise to ':'Bet ')+(r.goal+r.raise_size),'raise','secondary'):'')+
   btn('poker-action','Fold','fold','secondary');
 }else if(mine&&r.phase==='hand_result'){
  actions=btn('poker-action','Deal next hand','next');
 }else if(mine&&r.phase==='settled'){
  actions=btn('poker-action','Set up next match','reset');
 }
 const rules=draw?'Everyone puts in the same buy-in. On your turn, replace up to three cards or keep all five. Highest hand wins. Identical hands split the pot.':
  'Everyone starts with 200 tournament chips. Fixed-limit betting runs before the flop and after the flop, turn, and river. Blinds increase every three hands. Tied hands split their eligible pots. Last player with tournament chips wins the buy-in prize.';
 return '<section class="showdown-room poker-room"><div class="showdown-nav">'+btn('poker-exit','← Lobby','','secondary')+
  '<span>Private practice · Play chips only</span></div><div class="showdown-table"><h1>'+pokerTitle[r.game]+'</h1>'+
  '<div class="showdown-meters"><div><small>'+(waiting?'Buy-in':draw?'Pot':'Tournament prize')+'</small><strong>'+
  pokerMoney(waiting?r.entry:r.prize)+'</strong></div><div><small>Test balance</small><strong>'+pokerMoney(r.balance)+'</strong></div></div>'+
  '<p class="showdown-status" aria-live="polite">'+status+'</p>'+
  '<div class="poker-felt'+(pokerFreshDeal?' poker-fresh-deal':'')+'">'+
  '<img class="poker-dealer-art" src="./images/copper-poker-room.webp" alt="Dealer across the burgundy poker table">'+
  (!draw&&!waiting?'<div class="poker-community"><small>'+['Preflop','Flop','Turn','River'][r.street]+' · Pot '+r.pot+
   '</small><div class="showdown-hand">'+r.board.map(card).join('')+'</div></div>':'')+
  '<ol class="poker-table-seats" aria-label="Seats">'+seats+'</ol></div>'+
  (myTurn&&draw?'<p class="showdown-note">Tap up to three cards to replace.</p>':'')+
  '<div class="showdown-actions">'+actions+'</div></div><details><summary>How to play</summary><p>'+rules+
  '</p><p>You have 25 seconds per turn. At timeout, Draw keeps your cards. Hold’em checks if it can and otherwise folds.</p></details></section>';
}
function pokerClock(){
 const el=by('poker-clock');
 if(el)el.textContent=Math.max(0,Math.ceil((Date.parse(pokerRound.deadline)-Date.now())/1000))+'s';
}
function setPokerRound(next){
 const changed=next.rev!==pokerRound?.rev||next.game!==pokerRound?.game;
 if(changed)pokerDrawMask=0;
 const previous=pokerRound;
 pokerFreshDeal=['betting','drawing'].includes(next.phase)&&
  (next.hand!==previous?.hand||next.game!==previous?.game||next.phase!==previous?.phase);
 pokerRound=next;
 if(changed)render();
 pokerFreshDeal=false;
 pokerClock();
}
async function pollPoker(){
 if(!pokerRound||pokerReading||busy||document.hidden)return;
 const previous=pokerRound;
 pokerReading=true;
 try{
  const next=await rpc('fc_poker_state',{p_game:previous.game});
  if(pokerRound===previous&&!busy)setPokerRound(next);
 }catch(error){
  if(error.message==='Room unavailable'&&pokerRound===previous){pokerRound=null;lastClub=0;await refresh();}
 }finally{pokerReading=false}
}
setInterval(pollPoker,2500);
setInterval(pokerClock,500);

async function pokerClick(command,value){
 if(command==='poker-open'){
  setPokerRound(await rpc('fc_poker_state',{p_game:value}));return;
 }
 const r=pokerRound;
 if(command==='poker-exit'){
  if(r.phase==='waiting'&&r.seats.some(s=>s.mine)){
   await rpc('fc_poker_action',{p_game:r.game,p_cmd:'leave',p_rev:r.rev});
  }
  pokerRound=null;lastClub=0;await refresh();return;
 }
 if(command==='poker-card'){
  const next=pokerDrawMask^(1<<Number(value));
  if(next.toString(2).split('1').length>4){tell('Choose up to three cards.');return;}
  pokerDrawMask=next;render();return;
 }
 if(command==='poker-action'){
  const payload={p_game:r.game,p_cmd:value,p_rev:r.rev};
  if(value==='draw')payload.p_choice=pokerDrawMask;
  if(['join','start'].includes(value))payload.p_choice=r.entry;
  if(value==='entry')payload.p_choice=Number(val('poker-entry'));
  setPokerRound(await rpc('fc_poker_action',payload));
 }
}
