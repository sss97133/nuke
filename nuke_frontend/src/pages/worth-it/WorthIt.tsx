import React, { useEffect, useMemo, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { usePageTitle } from '../../hooks/usePageTitle';
import { PrefetchLink } from '../../components/PrefetchLink';
import '../../styles/unified-design-system.css';
import './worth-it.css';
import {
  carName, monthYear, outcomeOf, resultLine, safeUrl, spendPrefix, summarize, usd, type WorthItCar,
} from './worthIt';

type Load = { state: 'loading' } | { state: 'error' } | { state: 'ready'; rows: WorthItCar[] };

const WorthIt: React.FC = () => {
  usePageTitle('Was it worth it?');
  const { hash } = useLocation();
  const [load, setLoad] = useState<Load>({ state: 'loading' });

  useEffect(() => {
    let live = true;
    Promise.resolve(supabase.rpc('worth_it_cars')).then(({ data, error }) => {
      if (!live) return;
      setLoad(error || !Array.isArray(data) ? { state: 'error' } : { state: 'ready', rows: data as WorthItCar[] });
    }, () => { if (live) setLoad({ state: 'error' }); });
    return () => { live = false; };
  }, []);

  // A link from a post names one car (/worth-it#1993-ferrari-512-tr); scroll to it once the rows are drawn.
  useEffect(() => {
    if (load.state !== 'ready' || !hash) return;
    const el = document.getElementById(decodeURIComponent(hash.slice(1)));
    if (el) el.scrollIntoView({ block: 'start' });
  }, [load.state, hash]);

  const summary = useMemo(() => (load.state === 'ready' ? summarize(load.rows) : null), [load]);

  return (
    <main className="worth-it">
      <header className="k-section worth-it__head">
        <h1 className="k-entity">Was it worth it?</h1>
        <p className="k-body">
          Cars bought on Bring a Trailer, worked on, and sold there again. The seller of each one said in the second
          listing what they spent in between.
        </p>
        {summary && summary.cars > 0 && (
          <div className="k-measures worth-it__summary">
            <div className="k-measure-block">
              <span className="k-label">Cars</span>
              <span className="k-figure">{summary.cars}</span>
            </div>
            <div className="k-measure-block">
              <span className="k-label">Made money</span>
              <span className="k-figure worth-it--made">{summary.made}</span>
            </div>
            <div className="k-measure-block">
              <span className="k-label">Broke even</span>
              <span className="k-figure">{summary.even}</span>
            </div>
            <div className="k-measure-block">
              <span className="k-label">Lost money</span>
              <span className="k-figure worth-it--lost">{summary.lost}</span>
            </div>
          </div>
        )}
        {summary && summary.cars > 0 && (
          <p className="k-body">
            The owners spent {usd(summary.spend)} on work. The cars sold for {usd(summary.gain)}{' '}
            {summary.gain >= 0 ? 'more' : 'less'} than they were bought for, so the work came back{' '}
            {summary.net < 0 ? `${usd(summary.net)} short` : `${usd(summary.net)} ahead`}.
          </p>
        )}
      </header>

      {load.state === 'loading' && <p className="k-caption worth-it__note">Reading the cars…</p>}
      {load.state === 'error' && <p className="k-caption worth-it__note">The cars could not be read just now.</p>}

      {load.state === 'ready' && load.rows.length > 0 && (
        <ol className="worth-it__cars">
          {load.rows.map((c) => {
            const o = outcomeOf(c.result_usd);
            const buy = safeUrl(c.buy_listing_url);
            const sell = safeUrl(c.sell_listing_url);
            return (
              <li key={c.slug} id={c.slug} className="k-section worth-it__car">
                <div className="k-masthead">
                  <h2 className="k-entity k-entity--dense">{carName(c)}</h2>
                  <span className={`k-measure k-masthead__result worth-it--${o}`}>{resultLine(c.result_usd)}</span>
                </div>
                <dl className="worth-it__rows">
                  <div><dt className="k-label">Paid</dt><dd className="k-measure">{usd(c.bought_usd)} <span className="k-caption">{monthYear(c.bought_on)}</span></dd></div>
                  <div><dt className="k-label">Put in</dt><dd className="k-measure">{spendPrefix(c.spend_kind)}{usd(c.spend_usd)}</dd></div>
                  <div><dt className="k-label">Sold for</dt><dd className="k-measure">{usd(c.sold_usd)} <span className="k-caption">{monthYear(c.sold_on)}</span></dd></div>
                </dl>
                {c.quote && <blockquote className="k-body worth-it__quote">“{c.quote}”</blockquote>}
                {(buy || sell) && (
                  <p className="k-caption">
                    {buy && <a href={buy} target="_blank" rel="noopener noreferrer">Bought listing</a>}
                    {buy && sell && ' · '}
                    {sell && <a href={sell} target="_blank" rel="noopener noreferrer">Sold listing</a>}
                  </p>
                )}
              </li>
            );
          })}
        </ol>
      )}

      <section className="k-section">
        <h2 className="k-entity k-entity--dense">How the numbers work</h2>
        <p className="k-body">
          Paid and sold for are the winning bids on Bring a Trailer, without the buyer&apos;s fee. Put in is the
          seller&apos;s own figure from the second listing, quoted above. Where a seller wrote &ldquo;over&rdquo; a
          number, that number is used, so the real spend was likely higher. Broke even means within $1,000 either way.
        </p>
      </section>
      <section className="k-section">
        <h2 className="k-entity k-entity--dense">What it can&apos;t see</h2>
        <p className="k-body">
          Buyer&apos;s fees, tax, shipping, storage and insurance. What the owner got out of driving it. And the cars
          that needed the work and never got it, which usually sell for less.
        </p>
      </section>
      <section className="k-section">
        <p className="k-body">
          Every car on Nuke keeps its own record of what was paid, what was done and what it sold for.{' '}
          <PrefetchLink to="/vehicle/add">Add yours</PrefetchLink> and start its record.
        </p>
      </section>
    </main>
  );
};

export default WorthIt;
