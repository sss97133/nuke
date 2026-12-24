import { describe, it, expect } from 'vitest';
import {
  type Listing, type Preset, criteria, validation, runningCars, asParams, price, priceConflict, mileageLabel, odometerNotes,
  distinctPages, queryFor, admitted, isPosted, sourcePage, timeLabel,
} from './criteria';

const saved:Preset = {price_min:5000,price_max:7000,sources:['facebook_marketplace','craigslist'],year_min:null,
  year_max:null,query_text:null,require_running:true,exclude_needs_work:true};
const original = criteria(new URL(runningCars,'https://nuke.ag').searchParams,saved);
const example = {vehicle_id:'vehicle', listing_event_id:'listing', native_listing_id:'81694276', listing_status:'active',
  discovery_source:'craigslist',listing_url:'https://www.craigslist.org/view/d/place-example/AbCdEF12', asking_price:6500, display_price:6500,
  price_source:'asking_price', driving_phrase:'I drive it to work', running_phrase:'Runs well', listing_clock_source:'vehicles.listing_posted_at'} as Listing;

describe('classified vehicle search',()=>{
  it('uses the saved row and expresses the classic example as a filter',()=>{
    expect(criteria(new URLSearchParams(),{...saved,price_min:4100})).toMatchObject({min:4100,from:null,condition:'running'});
    expect(queryFor(original,0,0)).toEqual({p_year_min:1960,p_year_max:1991,p_query:null,p_state:null,p_sort:'rank',
      p_require_running:true,p_require_driving:true,p_exclude_needs_work:true,p_price_min:5000,p_price_max:7000,
      p_limit:80,p_offset:0,p_posted_since:null,p_photos_only:false,p_sources:['craigslist','facebook_marketplace']});
  });
  it('keeps state, price, term, source, condition and seller clock on a shared map URL and a second page',()=>{
    const edited = {...original,words:'Scout II',state:'AZ',condition:'any' as const,days:1,excludeWork:false,
      from:null,through:null,min:2500,max:10000,source:'facebook_marketplace' as const,sort:'newest' as const,photos:true};
    const p = asParams(edited,true);
    expect(p.get('view')).toBe('map');
    const restored = criteria(new URLSearchParams(p.toString()),saved);
    expect(restored).toEqual(edited);
    expect(queryFor(restored,80,Date.parse('2026-12-22T12:15:00Z'))).toMatchObject({
      p_query:'Scout II',p_sources:['facebook_marketplace'],p_offset:80,p_photos_only:true,
      p_require_running:false,p_require_driving:false,p_posted_since:'2026-12-21T12:15:00.000Z',p_state:'AZ',p_price_max:10000,
    });
  });
  it('refuses inverted, malformed or empty prices and invalid model years',()=>{
    for (const raw of ['max=1','min=all','min=x','min=','max=900.1','max=0','from=1992&through=1991','from=120']) {
      expect(validation(criteria(new URLSearchParams(raw),saved))).toBeTruthy();
    }
    expect(validation(original)).toBeNull();
  });
  it('keeps exact mixed-case paths and refuses an unknown host or a substituted protocol',()=>{
    expect(sourcePage(example)).toBe(example.listing_url);
    for(const listing_url of ['https://craigslist.org.fake.com/view/d/place/T','javascript:alert(0)',
      'https://craigslist.org@example.com/car','https://craigslist.org:4848/cars/8273442.html','https://www.craigslist.org/']) {
      expect(sourcePage({...example,listing_url})).toBeNull();
    }
    expect(sourcePage({...example,discovery_source:'facebook_marketplace',listing_url:'https://www.facebook.com/marketplace/item/343200/'})).toContain('/item/343200/');
  });
  it('never sends mismatched prices, unsupported ads or engine-only claims to the driving screen',()=>{
    expect(admitted([example],original)).toHaveLength(1);
    for(const patch of [{listing_event_id:''},{listing_status:'ended'},{asking_price:6100},{price_source:'sale_price'},
      {driving_phrase:null},{running_phrase:null},{needs_work:true},{parts_or_bait:true}]) {
      expect(()=>admitted([{...example,...patch}],original)).toThrow();
    }
    expect(admitted([{...example,driving_phrase:null}],{...original,condition:'running'})).toHaveLength(1);
  });
  it('keeps one copy per listing across pages, without collapsing a new episode',()=>{
    const next = {...example,listing_event_id:'2',listing_url:'https://reno.craigslist.org/cto/d/next/8829108.html',native_listing_id:'8829108'};
    expect(distinctPages([[example],[{...example,vehicle_id:'duplicate'},next]])).toEqual([example,next]);
    expect(distinctPages([[example],[{...next,listing_url:example.listing_url+'?ad=1'}]])).toHaveLength(1);
  });
  it('keeps observation time apart from posted time and withholds odometer placeholders',()=>{
    expect(isPosted(example)).toBe(true);
    expect(isPosted({...example,listing_clock_source:'vehicle_valuation_feed.created_at'})).toBe(false);
    expect(timeLabel('2026-12-20T13:00:00Z',new Date('2026-12-20T14:00:00Z'))).toBe('1h ago');
    expect(price(9750)).toBe('$9,750');
    for (const m of [null,0,99999,9999999,1010101,123456]) expect(mileageLabel(m,1960)).toBe('');
    expect(mileageLabel(79069,1989)).toBe('79,069 mi');
    expect(mileageLabel(18884,1977,'Odometer shows 18,884 miles (rolled over)')).toBe('');
  });
  it('keeps odometer labels apart from other concerns without repeating a rollover',()=>{
    const broken = ['odometer broken'];
    expect(odometerNotes({concern_phrase:'body and interior is rough',odometer_phrases:broken})).toEqual(broken);
    expect(mileageLabel(79069,1989,'body and interior is rough',broken)).toBe('');
    expect(mileageLabel(92000,1976,null,['Total mileage unknown, reads 92k on the dash'])).toBe('');
    expect(mileageLabel(98640,1974,null,[])).toBe('98,640 mi');
    expect(odometerNotes({concern_phrase:'Odometer shows 18,884 miles (rolled over)',
      odometer_phrases:['odometer rolled over']})).toEqual([]);
    expect(odometerNotes({concern_phrase:'Odometer broken',odometer_phrases:broken})).toEqual([]);
    expect(odometerNotes({concern_phrase:null})).toEqual([]);
  });
  it('distinguishes a second asking price from ordinary negotiation terms',()=>{
    for (const negotiation_phrase of ['Asking Price: $8,000 OBO','$8500 firm','$ 5,900 or best offer']) {
      expect(priceConflict({...example,negotiation_phrase})).toBe(true);
    }
    for (const negotiation_phrase of [null,'Price firm','Open to offers','Asking $6,500 OBO']) {
      expect(priceConflict({...example,negotiation_phrase})).toBe(false);
    }
  });
});
