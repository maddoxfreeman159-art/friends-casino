// A visual layer only. The target card already contains the server-approved face.
function slideAndTurnCard(stage,target,source,handUrl,elapsed,duration){
 if(elapsed>=duration||matchMedia('(prefers-reduced-motion: reduce)').matches)return;
 const area=stage.getBoundingClientRect(),end=target.getBoundingClientRect();
 if(!end.width||!end.height)return;
 const dx=source.x-end.left-end.width/2,dy=source.y-end.top-end.height/2;
 const carrier=document.createElement('div');
 carrier.className='deal-carrier';
 carrier.style.cssText='left:'+(end.left-area.left-stage.clientLeft)+'px;top:'+(end.top-area.top-stage.clientTop)+
  'px;width:'+end.width+'px;height:'+end.height+'px';
 carrier.setAttribute('aria-hidden','true');
 const back=document.createElement('span');
 back.className='deal-card-back';
 const hand=document.createElement('img');
 hand.className='deal-pass-hand';
 hand.src=handUrl;hand.alt='';
 carrier.append(back,hand);
 stage.append(carrier);
 const delay=Math.max(0,-elapsed);
 const run=(node,frames,options={})=>{
  const animation=node.animate(frames,{duration,delay,fill:'both',...options});
  if(elapsed>0)animation.currentTime=elapsed;
  return animation;
 };
 const offset=(x,y)=>'translate('+x+'px,'+y+'px)';
 const travel=run(carrier,[
  {transform:offset(dx,dy),opacity:0,offset:0},
  {transform:offset(dx*.93,dy*.93),opacity:1,offset:.12,easing:'cubic-bezier(.22,.65,.37,1)'},
  {transform:offset(0,0),opacity:1,offset:.76},
  {transform:offset(0,0),opacity:1,offset:1}
 ]);
 run(back,[{transform:'scaleX(1)',offset:0},{transform:'scaleX(1)',offset:.76},
  {transform:'scaleX(.03)',opacity:1,offset:.87},{transform:'scaleX(.03)',opacity:0,offset:.88},
  {transform:'scaleX(.03)',opacity:0,offset:1}]);
 run(hand,[{opacity:1,offset:0},{opacity:1,offset:.75},
  {opacity:.88,transform:'translate(0,0)',offset:.83},
  {opacity:0,transform:'translate(-12px,-24px)',offset:1}]);
 const face=run(target,[{opacity:0,offset:0},{opacity:0,offset:.86},
  {opacity:1,scale:'.03 1',offset:.87},{opacity:1,scale:'1 1',offset:1}]);
 travel.onfinish=()=>{carrier.remove();face.cancel();};
}

let copperDeals=[];
const copperTravelTime=820,copperSpacing=520;
function queueCopperDeal(previous,next,game){
 const before=previous?.seats.find(s=>s.mine)?.cards||[];
 const after=next.seats.find(s=>s.mine)?.cards||[];
 const newHand=!previous||next.hand!==previous.hand||next.match!==previous.match||
  next.game!==previous.game||['waiting','hand_result'].includes(previous.phase);
 if(newHand||copperDeals.some(deal=>deal.game!==game))copperDeals=[];
 const now=performance.now();
 copperDeals=copperDeals.filter(deal=>deal.start+copperTravelTime>now);
 const earliest=Math.max(now,...copperDeals.map(deal=>deal.start+copperSpacing));
 const changes=[];
 after.forEach((value,index)=>{
  if(newHand||value!==before[index])changes.push({id:'own-'+index,value});
 });
 (next.board||[]).forEach((value,index)=>{
  if(newHand||value!==previous?.board?.[index])changes.push({id:'board-'+index,value});
 });
 copperDeals.push(...changes.map((change,index)=>({...change,game,start:earliest+index*copperSpacing})));
}
function animateCopperDeal(game){
 const stage=document.querySelector('.poker-felt');
 if(!stage)return;
 const bounds=stage.getBoundingClientRect(),now=performance.now();
 const source={x:bounds.left+bounds.width*.49,y:bounds.top+bounds.height*.46};
 for(const card of stage.querySelectorAll('[data-copper-card]')){
  const deal=copperDeals.findLast(item=>item.game===game&&item.id===card.dataset.copperCard&&
   item.value===Number(card.dataset.copperValue));
  if(deal)slideAndTurnCard(stage,card,source,'./images/copper-dealer-hand.webp',now-deal.start,copperTravelTime);
 }
}
function copperCard(value,slot){
 return card(value).replace('<span ','<span data-copper-card="'+slot+'" data-copper-value="'+value+'" ');
}
