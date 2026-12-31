import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { ArrowUpRight, ChevronDown } from 'lucide-react';
import Link from '../../PrefetchLink';
import { checkedSales, type Receipt, type SaleWindow } from './otherSales';
import { supabase } from '../../../lib/supabase';
import { price, type Listing } from './criteria';

function SaleResults({ row }: {row: Listing}) {
  const {vehicle_id,year,make,model} = row;
  const [range,setRange] = useState<SaleWindow | null>(null);
  const {data, isPending, isError, refetch} = useQuery({
    queryKey: ['classified-source-sales',vehicle_id,year,make,model,range],
    staleTime: 300000,
    retry: (count,error) => count === 0 && /timeout|timed out/i.test(error.message),
    queryFn: async ({signal}) => {
      const result = await supabase.rpc('valuation_by_ymm', {
        p_year:year, p_make:make, p_model:model, p_event_before:range?.before ?? null,
        p_event_from:range?.from ?? null, p_evidence_as_of:range?.known ?? null,
        p_currency:'USD', p_price:null, p_subject_vehicle_id:vehicle_id, p_knowledge_mode:'retrospective',
      }).abortSignal(signal);
      if (result.error) throw Error(result.error.message);
      const receipt = result.data?.receipt as Receipt;
      return checkedSales(receipt, vehicle_id, range);
    },
  });
  const params = new URLSearchParams({ year:String(year),make:make!,model:model!,currency:'USD',vehicle_id });
  if (range) params.set('sales_from',range.from.slice(0,10));
  const controls = (range || data) && <div className="cb-toggle cb-window" role="group" aria-label="Sale dates">
    <button type="button" aria-pressed={!range} onClick={() => setRange(null)}>3 years</button>
    <button type="button" aria-pressed={!!range} onClick={() => { if (!range && data) setRange(data.extended); }}>10 years</button>
  </div>;
  if (isPending) return <>{controls}<p role="status">Checking {range ? '10 years of' : 'recent'} sales…</p></>;
  if (isError) return <>{controls}<p role="alert">Couldn’t load sale evidence. <button onClick={() => void refetch()}>Try again</button></p></>;
  const {sales, total} = data;
  return <>
    {controls}
    <p role="status">{sales.length ? sales.length + (sales.length === 1 ? ' qualifying sale' : ' qualifying sales') : 'No qualifying sales from Bring a Trailer'}. Nuke has {total.toLocaleString('en-US')} {total === 1 ? 'record' : 'records'} for this year, make and model across sources.
      {sales.length > 4 && ' Showing the latest four.'}</p>
    {sales.slice(0,4).map(s => <div key={s.sourceKey} className="cb-sale">
      {s.vehicleId ? <Link to={'/vehicle/' + s.vehicleId}>{price(s.amount!)}</Link> : <strong>{price(s.amount!)}</strong>}
      <time dateTime={s.eventAt!}>{new Date(s.eventAt!).toLocaleDateString('en-US',{timeZone:'UTC',month:'short',day:'numeric',year:'numeric'})}</time>
      <a target="_blank" rel="noreferrer" href={s.sourceUrl!} aria-label={'Bring a Trailer sale for ' + price(s.amount!)}>BaT <ArrowUpRight size={14}/></a>
    </div>)}
    {sales.length > 0 && <p>Bring a Trailer winning bids before fees. Nuke hasn’t matched engines, equipment or condition.{range && ' Older prices are unadjusted.'}</p>}
    <Link className="cb-market" to={'/valuation?' + params}>See the market evidence <ArrowUpRight size={15}/></Link>
  </>;
}

export function SaleEvidence({ row }: {row: Listing}) {
  const [open,setOpen] = useState(false);
  return <details className="cb-sales" onToggle={e => setOpen(e.currentTarget.open)}>
    <summary>Comparable sales <ChevronDown size={16} aria-hidden /></summary>
    {open && <div className="cb-sales-copy">{row.year && row.make && row.model
      ? <SaleResults key={JSON.stringify([row.vehicle_id,row.year,row.make,row.model])} row={row}/> : <p>A year, make and model are needed to match sales.</p>}</div>}
  </details>;
}
