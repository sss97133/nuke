import { useState } from 'react';
import { useQueries, useQuery } from '@tanstack/react-query';
import { Link } from 'react-router-dom';
import { ChartNoAxesCombined, ChevronDown, ChevronRight } from 'lucide-react';
import { MakeIdentity } from '../common/MakeIdentity';
import { comparisonFor, groupFamilies, readComparisons, readFavoritePrice, readMembers, type Family } from './favoriteMarketData';
import './favorite-markets.css';

type Props = {
  userId: string;
  count?: number | null;
  pages: string[][];
  hasMore: boolean;
  fetching: boolean;
  loadMore: () => Promise<boolean>;
};

// Only mounted after a tap. Do not retain the viewer's grouping after leaving
// or fire a second round of requests when the browser regains focus.
const onDemand = {
  retry: false, staleTime: Infinity, gcTime: 0, refetchOnWindowFocus: false, refetchOnReconnect: false,
  networkMode: 'always',
} as const;
const day = new Intl.DateTimeFormat('en-US', { timeZone: 'UTC', dateStyle: 'medium' });

function FavoritePrice({ family, userId }: { family: Family; userId: string }) {
  const { brand, id } = family;
  const { data, isPending, refetch } = useQuery({
    ...onDemand,
    queryKey: ['favorite-price', userId, brand, id],
    queryFn: ({ signal }) => readFavoritePrice(family, signal),
  });
  return (
    <div className="fm-price" role="status">
      {isPending ? 'Checking adjusted prices…' : !data ? (
        <p>Price estimate unavailable. <button onClick={() => refetch()}>Retry estimate</button></p>
      ) : (
        <>
          <div><strong>{data.answer}</strong> {data.range && <span>{data.range}</span>}</div>
          <div>
            {data.fitted ? 'Model sample' : 'Recorded prices ($500+)'} · {data.prior.toLocaleString()} sales in the prior 365 days
            {' → '}{data.latest.toLocaleString()} in the latest 365
          </div>
          <p>All model years and tracked venues
            {data.date && <> · <span>{data.fitted ? 'Fitted' : 'Checked'} {data.date} UTC</span></>}
          </p>
          <p>The model adjusts for vehicle mix, mileage and venue. Coverage can change. Individual cars can move differently.</p>
        </>
      )}
    </div>
  );
}

function MakeSales({ userId, families, selected, select }: {
  userId: string; families: Family[]; selected: string | null; select: (key: string | null) => void;
}) {
  const { brand } = families[0];
  const keys = families.map(f => f.id);
  const sales = useQuery({
    ...onDemand,
    queryKey: ['favorite-sales', userId, brand, keys],
    queryFn: ({ signal }) => readComparisons(brand, keys, signal),
  });

  return (
    <>
      {sales.isError && <p role="alert">Couldn’t load {brand} sales. <button onClick={() => sales.refetch()}>Retry</button></p>}
      {families.map(f => {
        const quote = comparisonFor(sales.data ?? [], f.id);
        const name = quote?.family ?? f.name;
        const params = new URLSearchParams({ tab: 'market', make: brand, family: f.id, family_name: name, family_view: 'sales' });
        const listings = new URLSearchParams({ tab: 'market', collection: 'listings', make: brand, family: f.id, family_name: name, window: '72' });
        const key = brand + ':' + f.id;
        const open = selected === key;
        return (
          <div className="fm-row" key={f.id}>
            <span className="fm-name">
              <MakeIdentity make={brand} compact />
              <strong>{name}</strong>
              <small>{f.saved} saved</small>
            </span>
            {quote ? (
              <>
                <span className="fm-sample"><small>Prior 365 days</small>
                  <b>{quote.sold_prior_12m.toLocaleString()}</b> of {quote.raw_sold_prior_12m.toLocaleString()}
                </span>
                <span className="fm-sample"><small>Latest 365 days</small>
                  <b>{quote.sold_12m.toLocaleString()}</b> of {quote.raw_sold_12m.toLocaleString()}
                </span>
                <span className="fm-change"><strong>{quote.label}</strong>
                  <small>As of <time dateTime={quote.as_of}>{day.format(new Date(quote.as_of))}</time></small>
                </span>
              </>
            ) : <span className="fm-missing">{sales.isPending ? 'Reading sales…' : 'Comparison unavailable'}</span>}
            <div className="fm-drill">
              <button type="button" aria-expanded={open} aria-label={`Adjusted price for ${brand} ${name}`}
                onClick={() => select(open ? null : key)}>
                Adjusted price <ChevronDown size={16} aria-hidden />
              </button>
              <Link prefetch="intent" to={'/?' + params} aria-label={`Sales and pace for ${brand} ${name}`}>
                <span>Sales<span className="fm-pace"> &amp; pace</span></span> <ChevronRight size={16} aria-hidden />
              </Link>
              <Link className="fm-asks" to={'/?' + listings} aria-label={`Classifieds for ${brand} ${name}`}>
                Classifieds <ChevronRight size={16} aria-hidden />
              </Link>
            </div>
            {open && <FavoritePrice family={f} userId={userId} />}
          </div>
        );
      })}
    </>
  );
}

function Comparison({ userId, count, pages, hasMore, fetching, loadMore }: Props) {
  const [selected, select] = useState<string | null>(null);
  const [pageLimit, setPageLimit] = useState(1);
  const [makeLimit, setMakeLimit] = useState(3);
  const seen = new Set<string>();
  const batches = pages.slice(0, pageLimit).map(page => {
    const ids = [...new Set(page)].filter(id => !seen.has(id));
    ids.forEach(id => seen.add(id));
    return ids;
  }).filter(ids => ids.length);
  const lookups = useQueries({
    queries: batches.map(ids => ({
      ...onDemand,
      queryKey: ['favorite-families', userId, ids],
      queryFn: ({ signal }: { signal: AbortSignal }) => readMembers(ids, signal),
    })),
  });
  const pending = lookups.some(r => r.isPending);
  const failed = lookups.filter(r => r.isError);
  const checked = batches.flatMap((ids, i) => lookups[i].isSuccess ? ids : []);
  const { batches: makes, matched } = groupFamilies(checked, lookups.flatMap(r => r.data ?? []));
  const more = pages.length > pageLimit || hasMore;
  const familyCount = makes.reduce((n, batch) => n + batch.length, 0);
  const scope = count != null && count > checked.length ? `${checked.length} of ${count} favorites checked · ` : '';

  return (
    <section className="fm-panel" aria-label="Favorite family markets">
      <div className="fm-summary">
        <h3>Comparable sales</h3>
        <span role="status">
          {pending ? 'Finding families…' : checked.length > 0 &&
            `${scope}${matched} matched · ${familyCount} ${familyCount === 1 ? 'family' : 'families'}`}
        </span>
        {failed.length > 0 && <p role="alert">Some families couldn’t load.{' '}
          <button onClick={() => failed.forEach(r => r.refetch())}>Retry lookup</button>
        </p>}
        {!pending && matched < checked.length &&
          <p>{checked.length - matched} without a confirmed family match.</p>}
        {matched > 0 && <p>Each period shows comparable sales out of all sales recorded at measured houses, including unpriced sales.
          The change tracks the number of comparable sales.</p>}
      </div>
      {makes.slice(0, makeLimit).map(families =>
        <MakeSales key={families[0].brand + families[0].id} userId={userId} families={families}
          selected={selected} select={select} />)}
      {makes.length > makeLimit && <button onClick={() => setMakeLimit(n => n + 3)}>Show more markets</button>}
      {more && <button disabled={fetching || pending} onClick={async () => {
        if (pages.length > pageLimit || await loadMore()) setPageLimit(n => n + 1);
      }}>Compare more favorites</button>}
    </section>
  );
}

export function FavoriteMarkets(props: Props) {
  const [open, setOpen] = useState(false);
  return (
    <div className="lm-markets">
      <div className="fm-heading">
        <h2>{props.count == null ? 'Favorites' : `${props.count.toLocaleString()} ${props.count === 1 ? 'favorite' : 'favorites'}`}</h2>
        <button type="button" aria-expanded={open} onClick={() => setOpen(!open)}>
          <ChartNoAxesCombined size={18} aria-hidden /> {open ? 'Hide family markets' : 'Compare family markets'}
        </button>
      </div>
      {open && <Comparison {...props} />}
    </div>
  );
}
