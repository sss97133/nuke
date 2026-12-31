import { expect, it } from 'vitest';
import { recentAuctionEnd, mergeMarketplaceAuctions, splitByClose, auctionPlatform, auctionHouse, type MarketplaceAuction } from './AuctionMarketplace';
import type { MarketPulse, LiveAuction, TapeBid } from './market/useMarketPulse';
const now = Date.parse('2026-11-08T18:00:00Z');
const lot: LiveAuction = { id:'v', house:'ebay-motors', listingUrl:'https://www.ebay.com/itm/123', year:1990, make:'Ford', model:'F-150', currentBid:1234.25, currency:'USD', endsAt:now+60000, updatedAt:now-60000, listedAt:now-86400000, imageUrl:null, noReserve:false, title:null, band:null };
const event = (platform:string, url:string): MarketplaceAuction => ({id:url, source_observed_at:new Date(now).toISOString(), vehicle_id:'v', platform, source_url:url, end_time:new Date(now+60000).toISOString(), current_price_cents:100, currency_code:'USD', bid_count:3, comment_count:null, no_reserve:false, vehicle:{id:'v',year:1990,make:'Ford',model:'F-150',trim:null,mileage:null,primary_image_url:null}});
const board = (auctions:LiveAuction[]= [lot]) => ({auctions,houses:[{house:'ebay-motors',onBoard:true},{house:'cars-and-bids',onBoard:false}]} as MarketPulse);
it('includes canonical eBay inventory without duplicating its episode, preserves another eBay episode and removes held house inventory',()=>{
 const rows=mergeMarketplaceAuctions([event('ebay_motors',lot.listingUrl!),event('ebay_motors','https://www.ebay.com/itm/456'),event('cars_and_bids','https://carsandbids.com/auctions/held')],board(),[],now);
 expect(rows).toHaveLength(2);
 expect(rows.find(r=>r.source_url===lot.listingUrl)).toMatchObject({platform:'ebay_motors',current_price_cents:123425,bid_count:3});
 expect(rows.some(r=>r.platform==='cars_and_bids')).toBe(false);
});
it('lands only matching episode receipts and preserves exact cents without borrowing another source bid',()=>{
 const receipt: TapeBid={id:'r',vehicleId:'v',house:'ebay-motors',sourceUrl:lot.listingUrl!,currency:'USD',eventKind:'bid_snapshot',bidAt:now,ingestedAt:now,amount:1350.50,endAt:null};
 const other: TapeBid={...receipt,id:'other',sourceUrl:'https://www.ebay.com/itm/456',amount:9999};
 expect(mergeMarketplaceAuctions([],board(),[receipt,other],now)[0]).toMatchObject({current_price_cents:135050,bid_count:null});
 expect(mergeMarketplaceAuctions([],board(),[],now+60001)).toEqual([]);
});

it('maps every established board alias to the event platform and back',()=>{ for(const [house,platform] of [['bringatrailer','bat'],['collecting-cars','collecting_cars'],['cars-and-bids','cars_and_bids'],['broad-arrow','broad_arrow'],['ebay-motors','ebay_motors'],['hagerty-marketplace','hagerty']]) { expect(auctionPlatform(house)).toBe(platform); expect(auctionHouse(platform)).toBe(house); } });

it('preserves a shared Purple Wave episode independently of its canonical board listing',()=>{ const pulse=board([{...lot,house:'purplewave',listingUrl:'https://www.purplewave.com/auction/261111A/item/EX2391'}]); pulse.houses=[{house:'purplewave',onBoard:true,lots:1,readAt:now}]; const shared=event('purplewave','https://www.purplewave.com/auction/261111A/item/EX2392'); expect(mergeMarketplaceAuctions([shared],pulse,[],now)).toHaveLength(2); });

it('shows a Purple Wave lot once: its record says www., its car does not',()=>{
 const record={...event('purplewave','https://www.purplewave.com/auction/270112/item/EM6518'),bid_count:21};
 const car={...lot,house:'purplewave',listingUrl:'https://purplewave.com/auction/270112/item/EM6518',currentBid:4400};
 const pulse={auctions:[car],houses:[{house:'purplewave',onBoard:true}]} as MarketPulse;
 expect(mergeMarketplaceAuctions([record],pulse,[],now)).toMatchObject([{platform:'purplewave',source_url:car.listingUrl,current_price_cents:440000,bid_count:21}]);
 const next={...record,source_url:'https://www.purplewave.com/auction/270112/item/EM6519'};
 expect(mergeMarketplaceAuctions([record,next],pulse,[],now)).toHaveLength(2);
});

it('shows a Hagerty lot once, under the name its records carry',()=>{
 const url='https://www.hagerty.com/marketplace/auction/1967-Chevrolet-Corvette/abc';
 const pulse={auctions:[{...lot,house:'hagerty-marketplace',listingUrl:url,currentBid:51000}],houses:[{house:'hagerty-marketplace',onBoard:true}]} as MarketPulse;
 expect(mergeMarketplaceAuctions([event('hagerty',url)],pulse,[],now)).toMatchObject([{platform:'hagerty',current_price_cents:5100000,bid_count:3}]);
});

it('lists a lot ending within two hours above the others and not again among them',()=>{
 const at=(id:string,ms:number,sale_day:string|null=null)=>({...event('bat',id),end_time:new Date(now+ms).toISOString(),sale_day});
 const lots=[at('d',3*3600000),at('b',2*3600000),at('a',60000),at('today',60000,'2026-11-08'),{...at('open',0),end_time:null},at('gone',0)];
 const { endingNow, endingLater }=splitByClose(lots,now);
 expect(endingNow.map(a=>a.id)).toEqual(['a','b']);
 expect(endingLater.map(a=>a.id)).toEqual(['d','today','open','gone']);
});

it('retains a fresh PW episode when the canonical board has no equivalent inventory but suppresses a stale witness',()=>{ const pulse=board([]);pulse.houses=[{house:'purplewave',onBoard:false,lots:0,readAt:null}];const lot=event('purplewave','https://www.purplewave.com/auction/261111A/item/EX2392');expect(mergeMarketplaceAuctions([lot],pulse,[],now)).toHaveLength(1);expect(mergeMarketplaceAuctions([{...lot,source_observed_at:new Date(now-7*3600000).toISOString()}],pulse,[],now)).toHaveLength(0); });


it('includes only finite ended clocks within the stated recent window',()=>{
 expect(recentAuctionEnd('2026-11-08T17:36:30Z',now)).toBe('2026-11-08T17:36:30.000Z');
 expect(recentAuctionEnd(new Date(now).toISOString(),now)).toBe(new Date(now).toISOString());
 expect(recentAuctionEnd(new Date(now-30*86400000).toISOString(),now)).not.toBeNull();
 for(const end of ['2437-07-20T18:00:00Z',new Date(now+1).toISOString(),new Date(now-30*86400000-1).toISOString(),'not a date','Infinity','',null,NaN]) {
   expect(recentAuctionEnd(end,now)).toBeNull();
 }
 expect(recentAuctionEnd('2026-11-08T17:36:30Z',NaN)).toBeNull();
});

it('keeps a day-only lot through its sale day and drops it after', () => {
  const day = { ...event('mecum', 'https://www.mecum.com/lots/1/'), end_time: new Date(now - 6 * 3600000).toISOString(), sale_day: '2026-01-01' };
  expect(mergeMarketplaceAuctions([day], board([]), [], now)).toHaveLength(1);
  expect(mergeMarketplaceAuctions([{ ...day, sale_day: null }], board([]), [], now)).toHaveLength(0);
  expect(mergeMarketplaceAuctions([{ ...day, end_time: new Date(now - 25 * 3600000).toISOString() }], board([]), [], now)).toHaveLength(0);
});
