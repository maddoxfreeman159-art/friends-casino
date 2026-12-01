import { randomInt } from 'node:crypto';

export function shoe(decks = 6) {
  if (!Number.isInteger(decks) || decks < 1 || decks > 8) throw Error('Invalid deck count');
  const cards = Array.from({length:52 * decks}, (_, i) => i % 52);
  for (let i = cards.length - 1; i > 0; i--) {
    const j = randomInt(i + 1);
    [cards[i], cards[j]] = [cards[j], cards[i]];
  }
  return cards;
}

export function score(cards) {
  const ranks = cards.map(card => card % 13 + 1);
  const low = ranks.reduce((sum, rank) => sum + Math.min(rank, 10), 0);
  const soft = ranks.includes(1) && low + 10 <= 21;
  return {total:low + (soft ? 10 : 0), soft};
}

export function dealerHits(cards, hitSoft17 = false) {
  const {total, soft} = score(cards);
  return total < 17 || (total === 17 && soft && hitSoft17);
}

// Amounts use half-chip units. Initial wagers must be whole chips.
export function blackjackReturn(wager, player, dealer, split = false) {
  const p = score(player).total;
  const d = score(dealer).total;
  const natural = !split && player.length === 2 && p === 21;
  if (dealer.length === 2 && d === 21) return natural ? wager : 0;
  if (natural) return wager * 5 / 2;
  if (p > 21) return 0;
  if (d > 21 || p > d) return wager * 2;
  return p === d ? wager : 0;
}

export function spin(american = false) {
  const pocket = randomInt(american ? 38 : 37);
  return pocket === 37 ? '00' : String(pocket);
}

export function rouletteBets(american = false) {
  const bets = new Map();
  const add = (key, pockets, multiplier = 36 / pockets.length) =>
    bets.set(key, {pockets:pockets.map(String), multiplier});
  const numbers = Array.from({length:36}, (_, i) => i + 1);
  const red = [1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36];
  for (const n of [0,...numbers,...(american ? ['00'] : [])]) add('straight-'+n,[n]);
  add('red',red);
  add('black',numbers.filter(n => !red.includes(n)));
  add('even', numbers.filter(n => n % 2 === 0));
  add('odd', numbers.filter(n => n % 2 === 1));
  add('low',numbers.slice(0,18));
  add('high',numbers.slice(18));
  for (let i = 0; i < 3; i++) {
    add('dozen-'+(i+1),numbers.slice(i*12,i*12+12));
    add('column-'+(i+1),numbers.filter(n => (n-1)%3 === i));
  }
  for (const n of numbers) {
    if (n%3) add('split-'+n+'-'+(n+1),[n,n+1]);
    if (n<=33) add('split-'+n+'-'+(n+3),[n,n+3]);
    if (n<=33 && n%3) add('corner-'+n,[n,n+1,n+3,n+4]);
    if (n%3===1) {
      add('street-'+n,[n,n+1,n+2]);
      if (n<=31) add('line-'+n,[n,n+1,n+2,n+3,n+4,n+5]);
    }
  }
  if (american) add('basket',[0,'00',1,2,3],7);
  else {
    for (const n of [1,2,3]) add('split-0-'+n,[0,n]);
    add('trio-012',[0,1,2]); add('trio-023',[0,2,3]); add('first-four',[0,1,2,3]);
  }
  return bets;
}
