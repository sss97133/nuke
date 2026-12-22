import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { ArrowUpRight, ChevronDown } from 'lucide-react';
import Link from '../../PrefetchLink';
import { otherSales, type Receipt } from './otherSales';
import { supabase } from '../../../lib/supabase';
import { price, type Listing } from './criteria';

function SaleResults({ row }: {row: Listing}) {
  const {vehicle_id,year,make,model} = row;
  const {data, isPending, isError, refetch} = useQuery({
    queryKey: ['classified-source-sales',vehicle_id,year,make,model],
    staleTime: 300000,
    retry: (count,error) => count === 0 && /timeout|timed out/i.test(error.message),
    queryFn: async ({signal}) => {
      const result = await supabase.rpc('valuation_by_ymm', {
        p_year:year, p_make:make, p_model:model, p_event_before:null, p_event_from:null, p_evidence_as_of:null,
        p_currency:'USD', p_price:null, p_subject_vehicle_id:vehicle_id, p_knowledge_mode:'retrospective',
      }).abortSignal(signal);
      if (result.error) throw Error(result.error.message);
      const receipt = result.data?.receipt as Receipt;
      return { sales:otherSales(receipt, vehicle_id), total:receipt.coverage.member_rows };
    },
  });
  const params = new URLSearchParams({ year:String(year),make:make!,model:model!,currency:'USD',vehicle_id });
  if (isPending) return <p role="status">Checking recorded sales…</p>;
  if (isError) return <p role="alert">Couldn’t load sale evidence. <button onClick={() => void refetch()}>Try again</button></p>;
  const {sales, total} = data;
  return <>
    <p>{sales.length ? sales.length + ' matching ' + (sales.length === 1 ? 'sale' : 'sales') : 'No qualifying sales'} from {total.toLocaleString('en-US')} same-year, make and model {total === 1 ? 'record' : 'records'}.</p>
    {sales.slice(0,4).map(s => <div key={s.sourceKey} className="cb-sale">
      {s.vehicleId ? <Link to={'/vehicle/' + s.vehicleId}>{price(s.amount!)}</Link> : <strong>{price(s.amount!)}</strong>}
      <time dateTime={s.eventAt!}>{new Date(s.eventAt!).toLocaleDateString('en-US',{timeZone:'UTC',month:'short',day:'numeric',year:'numeric'})}</time>
      <a target="_blank" rel="noreferrer" href={s.sourceUrl!} aria-label={'Bring a Trailer sale for ' + price(s.amount!)}>BaT <ArrowUpRight size={14}/></a>
    </div>)}
    {sales.length > 0 && <p>Bring a Trailer winning bids before fees. Condition and equipment may differ.</p>}
    <Link className="cb-market" to={'/valuation?' + params}>See the market evidence <ArrowUpRight size={15}/></Link>
  </>;
}

export function SaleEvidence({ row }: {row: Listing}) {
  const [open,setOpen] = useState(false);
  return <details className="cb-sales" onToggle={e => setOpen(e.currentTarget.open)}>
    <summary>Comparable sales <ChevronDown size={16} aria-hidden /></summary>
    {open && <div className="cb-sales-copy">{row.year && row.make && row.model
      ? <SaleResults row={row}/> : <p>A year, make and model are needed to match sales.</p>}</div>}
  </details>;
}
