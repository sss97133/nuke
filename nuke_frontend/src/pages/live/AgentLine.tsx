/** Who answers in the marble's panel, and what to do when nobody can. */
import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { myAgent, type Agent } from './askMarble';

/** undefined until it is known. Asked again each time the panel opens: a computer goes to sleep. */
export function useAgent(on: boolean) {
  const [agent, setAgent] = useState<Agent | null | undefined>();
  useEffect(() => { if (!on) return; let live = true; void myAgent().then(a => { if (live) setAgent(a); }, () => { if (live) setAgent(null); }); return () => { live = false; }; }, [on]);
  return agent;
}

export function AgentLine({ signedIn, agent, refused }: { signedIn: boolean; agent: Agent | null | undefined; refused: boolean }) {
  if (!signedIn) return <p><Link to="/login">Sign in</Link> and it can answer questions from the whole database.</p>;
  if (agent === undefined) return null;
  if (agent?.answers) return <p>Your Claude on {agent.name} answers.</p>;
  if (agent) return <p>{agent.name} is asleep or offline, so your Claude can’t answer. Wake it and ask again.</p>;
  return refused ? <p><Link to="/settings/ai">Set what it runs on</Link></p> : null;
}
