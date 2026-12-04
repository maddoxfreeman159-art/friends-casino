let goldStatus={};
let goldMode=null;
let goldRound=null;
let goldWager=50;
let goldNewCoins=[];

function goldLobby(){
 return goldStatus.live||goldStatus.resume?
  '<article class="salon-table gold-lobby-card"><div class="table-photo gold-room-photo"></div><div class="table-info">'+
  '<small>SLOTS</small><h3>The Gold Reserve</h3><p>Hold &amp; Spin · Three jackpot tiers</p>'+
  btn('gold-open',goldStatus.resume?'Resume bonus':'Enter slots')+'</div></article>':'';
}

function goldDashboard(){
 if(!goldStatus.owner)return '';
 const fees=[0,2,3,5].map(rate=>'<option value="'+rate+'" '+(rate===goldStatus.fee?'selected':'')+'>'+
  (rate?rate+'%':'Off')+'</option>').join('');
 return '<details id="gold-controls"><summary>The Gold Reserve controls</summary>'+
  '<p>'+ (goldStatus.live?'Live for invited members.':'Private · Only Maddox can open the preview.')+'</p>'+
  '<div class="row">'+btn('gold-open','Test Gold Reserve','preview','secondary')+'</div>'+
  '<label><input type="checkbox" id="gold-live" '+(goldStatus.live?'checked':'')+'> Show The Gold Reserve in member lobbies</label>'+
  '<label>Slots play-chip fee<select id="gold-fee">'+fees+'</select></label>'+
  '<div class="row">'+btn('gold-save','Save slot settings')+btn('gold-report','Load fee totals','','secondary')+'</div>'+
  '<div id="gold-fee-report" aria-live="polite"></div></details>';
}

function goldFeeReport(report){
 const rows=report.players.map(player=>'<tr><th scope="row">'+esc(player.name)+'</th><td>'+playMoney(player.fees)+'</td></tr>').join('');
 by('gold-fee-report').innerHTML='<p>Total fees collected · <strong>'+playMoney(report.total)+'</strong> in play chips</p>'+
  (rows?'<div class="member-net-table"><table><thead><tr><th scope="col">Player</th><th scope="col">Fees</th></tr></thead><tbody>'+
   rows+'</tbody></table></div>':'<p>No fees collected from members.</p>');
}

function goldRender(){
 const r=goldRound;
 const hold=r.phase==='bonus';
 const hasCoins=Object.keys(r.board).length>0;
 const regularSymbols=['◆','♛','★','7','♠'];
 const multiplier=Number(r.prize)||0;
 const winners=({1:3,2:3,4:4,8:5})[multiplier]||0;
 const cells=Array.from({length:15},(_,index)=>{
  const amount=r.board[index];
  if(hasCoins){
   return amount===undefined?'<div class="gold-cell gold-empty" aria-label="Empty">·</div>':
    '<div class="gold-cell gold-coin '+(goldNewCoins.includes(String(index))?'gold-landed':'')+'" aria-label="Locked coin '+playMoney(amount/200)+'"><span>'+playMoney(amount/200)+'</span></div>';
  }
  const middle=index>=5&&index<10;
  const winning=middle&&index<5+winners;
  const payingSymbol=multiplier===1?'◆':'♛';
  const symbolIndex=(index*(middle?1:3)+r.revision+(middle?0:Math.floor(index/5)))%regularSymbols.length;
  const symbol=winning?payingSymbol:middle&&index===5+winners&&regularSymbols[symbolIndex]===payingSymbol?
   regularSymbols[(symbolIndex+1)%regularSymbols.length]:regularSymbols[symbolIndex];
  return '<div class="gold-cell gold-symbol'+(winning?' gold-payline':'')+'">'+symbol+'</div>';
 }).join('');
 const jackpots=[['Minor',15,'1 in 250'],['Major',50,'1 in 2,000'],['Grand',250,'1 in 10,000']];
 const lockedTotal=Object.values(r.board).reduce((total,amount)=>total+amount,0)/200;
 const fee=goldWager*r.fee_percent/10000;
 const displayedBet=hold?r.bet:goldWager/100;
 const tiers=jackpots.map(([name,multiple])=>'<div><span>'+name+'</span><strong>'+playMoney(displayedBet*multiple)+'</strong></div>').join('');
 const title=hold?'Hold &amp; Spin':r.phase!=='complete'?'Choose your wager':
  ['grand','major','minor'].includes(r.prize)?esc(r.prize[0].toUpperCase()+r.prize.slice(1))+' Jackpot':
  r.payout>0?'Payout':'No payout this spin';
 const message=hold?'<strong>'+r.respins+' '+(r.respins===1?'respin':'respins')+' left</strong><span>'+playMoney(lockedTotal)+' locked · New coins reset the counter to 3</span>':
  r.phase==='complete'?'<strong>'+playMoney(r.payout)+' paid</strong>'+
   (hasCoins&&r.payout>lockedTotal?'<span>'+playMoney(lockedTotal)+' in coins + '+playMoney(r.payout-lockedTotal)+' jackpot</span>':'')+
   '<span>Last spin · '+playMoney(r.bet)+' wager'+
   (r.last_fee>0?' + '+playMoney(r.last_fee)+' fee':'')+'</span>':'<span>Match symbols on the center line or land six gold coins.</span>';
 const wagers=[50,100,300,500].map(cents=>'<button type="button" class="secondary" data-cmd="gold-wager" data-value="'+cents+
  '" aria-pressed="'+(cents===goldWager)+'">'+playMoney(cents/100)+'</button>').join('');
 const available=goldMode||r.live;
 const affordable=Math.round(r.balance*200)>=Math.round((goldWager/100+fee)*200);
 return '<section class="gold-room"><div class="gold-room-nav">'+btn('gold-exit','← Lobby','','secondary')+
  '<span>'+(goldMode?'Owner preview':'Play chips only')+'</span></div>'+
  '<div class="gold-machine"><h1>The Gold Reserve</h1><p class="gold-balance">'+(goldMode?'Test balance':'Play balance')+' <strong>'+
  playMoney(r.balance)+'</strong></p><div class="gold-tiers">'+tiers+'</div>'+
  '<div class="gold-status" aria-live="polite"><h2>'+title+'</h2>'+message+'</div>'+
  '<div id="gold-board" class="gold-board" aria-label="'+(hasCoins?'Locked gold coins':'Slot reels')+'">'+cells+'</div>'+
  (hold?btn('gold-move','Respin · No extra wager','','gold-spin'):
   available?'<div class="gold-wagers" aria-label="Wager options">'+wagers+'</div><p class="gold-cost">Spin cost <strong>'+
    playMoney(goldWager/100+fee)+'</strong>'+(fee?' · Includes '+playMoney(fee)+' fee':'')+'</p>'+
    '<button class="gold-spin" type="button" data-cmd="gold-move" '+(affordable?'':'disabled')+'>Spin</button>':
    '<p>The room is closed for new spins.</p>')+
  '<details class="gold-rules"><summary>Paytable and odds</summary><p>Play chips only. The center line pays 1× for three diamonds, 2×, 4×, or 8× for three, four, or five crowns from the left. A 1× payout returns the wager before any fee.</p>'+
  '<p>Six coins trigger Hold &amp; Spin (1 in 50 paid spins). New coins reset the respins to three. The bonus ends when the board fills or the respins run out. Locked coin values are added to the highest jackpot awarded.</p>'+
  '<ul>'+jackpots.map(([name,multiple,odds])=>'<li>'+name+' · '+multiple+'× the wager · '+odds+'</li>').join('')+'</ul>'+
  '<p>Fill all 15 spaces for the Grand. The server determines the prize at the start of the spin and reveals it during play. A paid spin has a 34% payout chance and 94% long-run payback before the optional fee. Jackpot odds are per paid spin.</p>'+
  '</details></div></section>';
}

async function goldClick(command,value){
 if(command==='gold-open'){
  const preview=value==='preview';
  const round=await rpc('fc_gold_state',{p_preview:preview});
  goldMode=preview;goldRound=round;goldNewCoins=[];render();
 }else if(command==='gold-exit'){
  goldMode=null;goldRound=null;goldNewCoins=[];lastClub=0;await refresh();
 }else if(command==='gold-wager'){
  goldWager=Number(value);goldNewCoins=[];render();
 }else if(command==='gold-save'){
  const live=by('gold-live').checked;
  if(live&&!goldStatus.live&&!confirm('Open The Gold Reserve to invited members?'))return;
  goldStatus=await rpc('fc_gold_config',{p_live:live,p_fee:Number(val('gold-fee'))});
  render();by('gold-controls').open=true;
  tell(live?'Gold Reserve is live.':'Gold Reserve is private.');
 }else if(command==='gold-report'){
  goldFeeReport(await rpc('fc_gold_config'));
 }else if(command==='gold-move'){
  const payload={p_preview:goldMode,p_revision:goldRound.revision};
  if(goldRound.phase!=='bonus')payload.p_wager_cents=goldWager;
  const board=by('gold-board');
  board?.classList.add('gold-spinning');
  try{
   const delay=matchMedia('(prefers-reduced-motion: reduce)').matches?0:820;
   const [round]=await Promise.all([rpc('fc_gold_move',payload),new Promise(resolve=>setTimeout(resolve,delay))]);
   goldNewCoins=Object.keys(round.board).filter(key=>payload.p_wager_cents!==undefined||goldRound.board[key]===undefined);
   goldRound=round;render();
  }finally{board?.classList.remove('gold-spinning')}
 }
}
