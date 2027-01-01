/**
 * The marble's first job for a new person: connect the AI they already use, so it can add their cars on their own plan.
 * The list, the links and the steps are rows of assistant_platforms, read with the same reader as the profile's Agents section.
 */
import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { track } from '../../lib/track';
import { isConnected, webUrl, type MyAgents } from '../user-profile/agentWords';

export function ConnectAI({ userId }: { userId: string }) {
  const [picked, setPicked] = useState<string | null>(null), [copied, setCopied] = useState(false);
  // Asked again on coming back to this tab: the sign-in happens in the other one.
  const { data: read } = useQuery({
    queryKey: ['connect-ai', userId], refetchOnWindowFocus: 'always',
    queryFn: async () => { const { data, error } = await supabase.rpc('my_agent_usage', { p_days: 30, p_tz: Intl.DateTimeFormat().resolvedOptions().timeZone }); if (error) throw error; return data as MyAgents; },
  });
  if (!read) return null;
  const mine = read.agents.filter(a => a.connect && isConnected(a));
  if (mine.length) return <p>{mine.map(a => a.name).join(' and ')} {mine.length > 1 ? 'are' : 'is'} connected. Open {mine.length > 1 ? 'one' : 'it'} and say: “Add my car to Nuke.”</p>;
  const ways = read.agents.filter(a => a.connect), agent = ways.find(a => a.agent === picked), url = webUrl(agent?.connect?.url);
  if (!ways.length) return null;
  const copy = () => void navigator.clipboard.writeText(read.server_url!).then(() => setCopied(true), () => setCopied(false));
  return (
    <div className="lf-connect">
      <p>Connect the AI you already use. It can add your cars and what you know about them to your profile, on your own plan.</p>
      <div className="lf-acts">
        {ways.map(a => {
          const direct = a.connect?.prefilled ? webUrl(a.connect.url) : null, seen = () => track('orb.connect', { agent: a.agent });
          return direct ? <a key={a.agent} href={direct} target="_blank" rel="noopener noreferrer" aria-label={`Connect ${a.name}`} onClick={seen}>{a.name}</a>
            : <button key={a.agent} type="button" aria-label={`Connect ${a.name}`} aria-expanded={picked === a.agent} onClick={() => { seen(); setCopied(false); setPicked(picked === a.agent ? null : a.agent); }}>{a.name}</button>;
        })}
      </div>
      {agent && <>
        <ol>{(agent.connect?.steps ?? []).map(step => <li key={step}>{step}</li>)}</ol>
        {read.server_url && <p>Nuke address: <b>{read.server_url}</b></p>}
        <div className="lf-acts">
          {read.server_url && <button type="button" onClick={copy}>{copied ? 'Copied' : 'Copy address'}</button>}
          {url && <a href={url} target="_blank" rel="noopener noreferrer">Open {agent.name}</a>}
        </div>
      </>}
    </div>
  );
}
