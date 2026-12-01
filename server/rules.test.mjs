import test from 'node:test';
import assert from 'node:assert/strict';
import {shoe,score,dealerHits,blackjackReturn,rouletteBets,spin} from './rules.mjs';
test('six decks contain six of every card',()=>{
  const cards=shoe();
  assert.equal(cards.length,312);
  for(let i=0;i<52;i++) assert.equal(cards.filter(n=>n===i).length,6);
});
test('aces, dealer rules and half-chip payouts',()=>{
  assert.deepEqual(score([0,13,8]),{total:21,soft:true});
  assert.equal(dealerHits([0,5]),false);
  assert.equal(dealerHits([0,5],true),true);
  assert.equal(blackjackReturn(10,[0,12],[9,8]),25);
  assert.equal(blackjackReturn(10,[0,12],[9,8],true),20);
  assert.equal(blackjackReturn(10,[0,12],[13,11]),10);
  assert.equal(blackjackReturn(10,[9,8,7],[9,8,7]),0);
});
test('every offered wager has correct gross return across all pockets',()=>{
  for(const american of [false,true]) for(const [key,bet] of rouletteBets(american)){
    assert.equal(new Set(bet.pockets).size,bet.pockets.length);
    assert.equal(bet.multiplier*bet.pockets.length,key==='basket'?35:36);
    assert.ok(bet.pockets.every(n=>n==='00'?american:Number(n)>=0 && Number(n)<=36));
  }
});
test('sampled wheel and first-card frequencies',()=>{
  for(const american of [false,true]){
    const counts=new Map();
    const pockets=american?38:37;
    for(let i=0;i<pockets*1000;i++){const n=spin(american);counts.set(n,(counts.get(n)||0)+1);}
    assert.equal(counts.size,pockets);
    assert.ok([...counts.values()].every(n=>Math.abs(n-1000)<190));
  }
  const counts=Array(13).fill(0);
  for(let i=0;i<13000;i++) counts[shoe()[0]%13]++;
  assert.ok(counts.every(n=>Math.abs(n-1000)<190));
});
