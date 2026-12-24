import { useCallback, useEffect, useRef, useState } from 'react';
import { ArrowUpRight, ChevronLeft, ChevronRight, ImageOff, Images } from 'lucide-react';
import Link from '../../PrefetchLink';
import { VehicleIdentity } from '../../common/MakeIdentity';
import { SaveVehicle } from '../../map/SaveVehicle';
import { displayToken } from '../../../lib/cohortReport';
import { publicIdentity, publicMakeLabel } from '../../../lib/publicCopy';
import { cleanDisplayModel, normalizeSupabaseStorageUrl, resolveVehicleImageUrl } from '../../../lib/feedImageUtils';
import { fetchVehicleImages } from '../../../lib/fetchVehicleImages';
import { states } from '../../map/listingQuery';
import { SaleEvidence } from './SaleEvidence';
import { isPosted, mileageLabel, odometerNotes, price, priceConflict, sourcePage, timeLabel, type Listing } from './criteria';

// One metadata request after a gesture covers a full classified gallery
// plus earlier photographs retained from the same vehicle.
const cardPhotoLimit = 32;

const safePhoto = (url: string | null) => url && /^https:\/\/[a-z0-9.-]+\//i.test(url) ? url : null;

// Use the folded cover immediately. Request the existing screened gallery
// only after a gesture or a failed cover. Never substitute another car.
function ListingPhoto({ row, title, first }: {row: Listing; title: string; first: boolean}) {
  const cover = safePhoto(normalizeSupabaseStorageUrl(row.primary_image_url));
  const [pictures,setPictures] = useState<string[]>(cover ? [cover] : []);
  const container = useRef<HTMLDivElement>(null);
  // Some phone browsers request every cover even with loading="lazy".
  // Keep the 4:3 link in place but attach its photo only as it approaches.
  const [near, setNear] = useState(first);
  const [shown,setShown] = useState('');
  const [at,setAt] = useState(0);
  const [status,setStatus] = useState<'idle'|'busy'|'ready'|'error'>('idle');
  const current = pictures[at];
  // A swipe can advance the request several times before a photo arrives.
  // The number describes the displayed image, never the pending request.
  const loading = pictures.length > 1 && current !== shown;
  const touch = useRef<{x:number;y:number} | null>(null);
  const failed = useRef(new Set<string>());
  const inFlight = useRef(false);

  const more = useCallback(async (direction: -1 | 0 | 1) => {
    if (inFlight.current) return;
    inFlight.current = true;
    setStatus('busy');
    try {
      const images = await fetchVehicleImages(row.vehicle_id,'image_url,large_url,medium_url,thumbnail_url,variants,storage_path',
        {maxRows:cardPhotoLimit, count:false, timeoutMs:7500, includeMismatchFilter:true});
      const all = [cover,...images.map(i => safePhoto(resolveVehicleImageUrl(i)))];
      const result = [...new Set(all.filter((s):s is string => !!s && !failed.current.has(s)))];
      setPictures(result);
      const fromCover = result.length > 1 && result[0] === cover;
      setAt(fromCover && direction ? (direction < 0 ? result.length - 1 : 1) : 0);
      setStatus('ready');
    } catch { setStatus('error'); }
    finally { inFlight.current = false; }
  },[row.vehicle_id, cover]);
  useEffect(() => {
    if (!container.current || status !== 'idle' || (cover && (first || near))) return;
    const prepare = () => {
      if (cover) setNear(true);
      else void more(0);
    };
    if (typeof IntersectionObserver !== 'function') { prepare(); return; }
    const observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) {
        observer.disconnect();
        prepare();
      }
    }, {rootMargin:cover ? '420px 0px' : '180px'});
    observer.observe(container.current);
    return () => observer.disconnect();
  }, [cover,first,more,near,status]);
  function move(delta: -1 | 1) {
    if (status === 'busy') return;
    if (pictures.length < 2) { if (status !== 'ready') void more(delta); return; }
    setAt(i => (i + delta + pictures.length) % pictures.length);
  }

  const reveal = first || near || !!shown || status !== 'idle';
  return <div ref={container} className={'cb-media' + (!current ? ' cb-no-cover' : '')}
    onFocusCapture={() => setNear(true)}
    onTouchStart={e => { touch.current = e.touches.length === 1 ? {x:e.touches[0].clientX,y:e.touches[0].clientY} : null; }}
    onTouchEnd={e => {
      const start = touch.current; touch.current = null;
      if (!start || !e.changedTouches.length) return;
      const dx = e.changedTouches[0].clientX - start.x, dy = e.changedTouches[0].clientY - start.y;
      if (Math.abs(dx) > 48 && Math.abs(dx) > 2 * Math.abs(dy)) move(dx > 0 ? -1 : 1);
    }}>
    <Link className="cb-open-photo" aria-busy={loading} to={'/vehicle/' + row.vehicle_id} aria-label={'Open ' + title}>
      {current && shown && current !== shown && <img key={shown} className="cb-last" width={1200} height={900} src={shown} alt="" aria-hidden referrerPolicy="no-referrer"/>}
      {current ? reveal && <img key={current} width={1200} height={900} alt={title} decoding="async" referrerPolicy="no-referrer"
        {...(first ? { fetchpriority:'high' } : {})}
        loading={first || at>0 || !!shown ? 'eager' : 'lazy'} src={current} onLoad={() => setShown(current)} onError={() => {
          failed.current.add(current);
          setPictures(p => p.filter(s => s !== current)); setAt(0);
          if (status === 'idle') void more(0);
        }}/> : <span className="cb-empty-photo"><ImageOff size={23} />
          {status === 'busy' ? 'Checking gallery…' : 'Photo unavailable'}</span>}
    </Link>
    {pictures.length > 1 ? <div className="cb-pager">
      <button aria-label={'Previous photo of ' + title} onClick={() => move(-1)}><ChevronLeft size={18}/></button>
      <span role="status">{loading ? 'Loading…' : (at+1) + ' / ' + pictures.length}</span>
      <button aria-label={'Next photo of ' + title} onClick={() => move(1)}><ChevronRight size={18}/></button>
    </div> : status === 'ready' ? <Link className="cb-photo-label" to={'/vehicle/' + row.vehicle_id}>View record</Link>
      : <button className="cb-photo-label" onClick={() => void more(1)} disabled={status==='busy'}
        aria-label={'View gallery for ' + title}><Images size={17} />{status==='busy' ? 'Checking…' : status==='error' ? 'Retry' : 'Photos'}</button>}
  </div>;
}

// An ad can give a city and state with no matched place. Keep that evidence
// on the card only. Do not feed free text to the map, state filter or URL.
function cardPlace(row: Listing) {
  const place = [row.city, row.state].filter(Boolean).join(', ');
  if (place) return place;
  if (typeof row.listing_location !== 'string') return '';
  const area = /^([\p{L}][\p{L}\p{M} .’'-]{0,46}\p{L}), *([A-Z]{2})$/u.exec(row.listing_location.trim());
  if (!area || !states.some(state => state.code === area[2])) return '';
  return 'Listing area · ' + area[1] + ', ' + area[2];
}

// condition_field describes the running phrase. A separate driving phrase
// may have come from a different part of the ad.
function claimLabel(row: Listing) {
  if (row.condition_field === 'vehicle_observations.content_text') return 'Seller';
  if (!row.running_phrase || (row.driving_phrase && row.driving_phrase !== row.running_phrase)) return 'Listing';
  if (row.condition_field === 'vehicles.listing_title') return 'Listing title';
  if (row.condition_field === 'vehicles.description') return 'Description';
  return 'Listing';
}

export function ListingCard({ row, saved, first }: {row: Listing; saved?:boolean; first:boolean}) {
  const model = displayToken(cleanDisplayModel(row.model) || row.model || '');
  const title = publicIdentity({...row,model});
  const listing = sourcePage(row)!;
  const source = row.discovery_source === 'craigslist' ? 'Craigslist' : 'Facebook Marketplace';
  const posted = isPosted(row) && timeLabel(row.listing_started_at);
  const seen = timeLabel(row.last_recorded_at);
  const place = cardPlace(row);
  const conflict = priceConflict(row);
  const claims = [...new Set([row.running_phrase,row.driving_phrase].filter(Boolean))];
  const meter = odometerNotes(row);
  const miles = mileageLabel(row.mileage,row.year,row.concern_phrase,row.odometer_phrases);
  const issues = [...new Set([row.concern_phrase && '“' + row.concern_phrase + '”',
    ...meter.map(phrase => '“' + phrase + '”'),
    row.title_issue && !/title|bill of sale/i.test(row.concern_phrase ?? '') && 'Check title',
    row.needs_tires && !/tire/i.test(row.concern_phrase ?? '') && 'Check tires',
    row.parts_or_bait && 'Possible parts ad', row.needs_work && !row.concern_phrase && 'Work mentioned',
  ].filter(Boolean))];

  return <article className="cb-card" aria-label={title} id={'ad-' + row.listing_event_id}>
    <ListingPhoto key={row.vehicle_id + row.primary_image_url} row={row} title={title} first={first} />
    <div className="cb-card-copy">
      <div className="cb-id">
        <Link to={'/vehicle/' + row.vehicle_id} aria-label={'Vehicle details for ' + title}>
          <VehicleIdentity vehicleId={row.vehicle_id} year={row.year} make={publicMakeLabel(row.make)}
            model={model} variants={row.trim ? [{kind:'trim',value:row.trim}] : []} compact />
        </Link>
        <a className="cb-ask" href={listing} target="_blank" rel="noreferrer" aria-label={(conflict ? 'Listed at ' : 'Asking ') + price(row.display_price) + ' on ' + source}>
          <strong>{price(row.display_price)}</strong><span>{conflict ? 'Ad price' : 'Asking'}</span>
        </a>
      </div>
      <div className="cb-place">{[place, miles && miles + ' listed'].filter(Boolean).join(' · ')}</div>
      <div className="cb-quote">
        {claims.length > 0 && <p><span>{claimLabel(row)}</span> {claims.map(c => '“' + c + '”').join(' · ')}</p>}
        {issues.length > 0 && <p className="cb-concern"><span>Check</span> {issues.join(' · ')}</p>}
        {row.negotiation_phrase && <p className={conflict ? 'cb-concern' : undefined}>
          <span>{conflict ? 'Check price' : 'Terms'}</span> “{row.negotiation_phrase}”
        </p>}
      </div>
      <SaleEvidence row={row}/>
      <div className="cb-links">
        <a href={listing} target="_blank" rel="noreferrer"><img src={'/source-logos/' + row.discovery_source + '.png'} alt="" width="17" height="17"/>
          {source} <ArrowUpRight size={15} aria-hidden /></a>
        <SaveVehicle id={row.vehicle_id} title={title} saved={saved} />
      </div>
      <p className="cb-clock">{posted && <time dateTime={row.listing_started_at!}>Posted {posted}</time>}
        {posted && seen && ' · '}{seen && <time dateTime={row.last_recorded_at}>Seen {seen}</time>}
      </p>
    </div>
  </article>;
}
