import { useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { calculateFileHash } from '../../services/duplicateDetectionService';
import './working-concept-media-publisher.css';

const roles = {
  exterior: { label: 'Exterior illustration', ext: 'png', mime: 'image/png' },
  diagram: { label: 'Technical diagram', ext: 'png', mime: 'image/png' },
  booklet: { label: 'Booklet', ext: 'pdf', mime: 'application/pdf' },
} as const;
type Role = keyof typeof roles;
type Props = { vehicleId: string; revisionId: string; accountId: string; onPublished: () => void };
const maxBytes = 16 * 1024 * 1024;

function alreadyUploaded(error: { message: string; status?: number | string; statusCode?: number | string }) {
  return Number(error.statusCode ?? error.status) === 409 || /(?:already exists|^duplicate$)/i.test(error.message);
}

function AttachmentForm({ accountId, vehicleId, revisionId, onPublished }: Props) {
  const id = useId();
  const [role, setRole] = useState<Role>('exterior');
  const [file, setFile] = useState<File | null>(null);
  const [preview, setPreview] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [busy, setBusy] = useState(false);
  const active = useRef(false);
  const writing = useRef(false);
  const selection = useRef(0);
  const spec = roles[role];

  useLayoutEffect(() => {
    active.current = true;
    return () => { active.current = false; };
  }, []);
  useEffect(() => {
    if (!file) return;
    const url = URL.createObjectURL(file.slice(0, file.size, spec.mime));
    setPreview(url);
    return () => URL.revokeObjectURL(url);
  }, [file, spec]);

  function resetSelection() {
    selection.current++;
    setFile(null);
    setPreview('');
    setError('');
    setNotice('');
  }

  async function selectFile(selected?: File) {
    resetSelection();
    if (!selected) return;
    const request = selection.current;
    try {
      if (!selected.size || selected.size > maxBytes) throw Error('Choose a nonempty file up to 16 MiB.');
      const signature = role === 'booklet' ? [37, 80, 68, 70, 45] : [137, 80, 78, 71, 13, 10, 26, 10];
      const start = new Uint8Array(await selected.slice(0, signature.length).arrayBuffer());
      if ((selected.type && selected.type !== spec.mime) || !signature.every((byte, i) => start[i] === byte)) {
        throw Error(`Choose a ${spec.ext.toUpperCase()} file for this attachment.`);
      }
      if (active.current && request === selection.current) setFile(selected);
    } catch (e) {
      if (active.current && request === selection.current) setError(e instanceof Error ? e.message : 'The file could not be read.');
    }
  }

  async function confirmAuthor() {
    const { data, error: authError } = await supabase.auth.getUser();
    if (!active.current || authError || data.user?.id !== accountId) {
      throw Error('Your account changed. Reopen this concept before publishing.');
    }
  }

  async function publish() {
    if (!file || !preview || writing.current) return;
    writing.current = true;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const digest = await calculateFileHash(file);
      await confirmAuthor();
      const path = `${accountId}/working-concepts/${vehicleId}/${revisionId}/${role}.${spec.ext}`;
      const bucket = supabase.storage.from('user-documents');
      const { error: uploadError } = await bucket.upload(path, file, {
        contentType: spec.mime, cacheControl: '0', upsert: false,
      });
      if (uploadError) {
        if (!alreadyUploaded(uploadError)) throw Error('The private upload could not be confirmed. Try again.');
        await confirmAuthor();
        const { data: existing, error: downloadError } = await bucket.download(path);
        if (downloadError || !existing) throw Error('The existing upload could not be verified. Try again.');
        if (existing.size !== file.size || await calculateFileHash(new File([existing], file.name)) !== digest) {
          throw Error('A different file already occupies this attachment. Publish a new concept revision to use another file.');
        }
      }
      await confirmAuthor();
      const { data, error: problem } = await supabase.rpc('publish_vehicle_working_concept_media', {
        p_vehicle_id: vehicleId, p_revision_id: revisionId, p_role: role, p_sha256: digest,
      });
      if (problem?.code === '40001') throw Error('This attachment changed. Publish a new concept revision to use another file.');
      if (problem?.code === '42501') throw Error('Publication requires your own current published revision. Reopen the concept to check it.');
      if (problem?.code === '22023') throw Error('The stored file could not be matched to this revision. Check the attachment and try again.');
      if (problem || data !== true) throw Error('Publication could not be confirmed. You can retry the same file.');
      if (active.current) {
        resetSelection();
        setNotice(`${spec.label} published.`);
        onPublished();
      }
    } catch (e) {
      if (active.current) setError(e instanceof Error ? e.message : 'Publication could not be confirmed. Try again.');
    } finally {
      writing.current = false;
      if (active.current) setBusy(false);
    }
  }

  return <details className="working-concept-media-publisher">
    <summary>Add an attachment</summary>
    <form onSubmit={e => { e.preventDefault(); void publish(); }}>
      <div>
        <label htmlFor={id + '-role'}>Attachment</label>
        <select id={id + '-role'} value={role} disabled={busy} onChange={e => {
          resetSelection();
          setRole(e.currentTarget.value as Role);
        }}>
          {(Object.keys(roles) as Role[]).map(key => <option key={key} value={key}>{roles[key].label}</option>)}
        </select>
      </div>
      <div>
        <label htmlFor={id + '-file'}>{spec.ext.toUpperCase()} file · up to 16 MiB</label>
        <input id={id + '-file'} type="file" accept={`.${spec.ext},${spec.mime}`} disabled={busy} onChange={e => {
          const chosen = e.currentTarget.files?.[0];
          e.currentTarget.value = '';
          void selectFile(chosen);
        }} />
      </div>
      {file && preview && <div>
        {role === 'booklet' ? <a href={preview} target="_blank" rel="noopener noreferrer">Preview PDF</a> :
          <img src={preview} alt={`Preview of ${spec.label.toLowerCase()}`} />}
        <p>Publishing makes {file.name} available to everyone viewing this revision.</p>
        <button className="button button-primary" type="submit" disabled={busy}>{busy ? 'Publishing…' : 'Publish attachment'}</button>
        <button type="button" onClick={resetSelection} disabled={busy}>Cancel</button>
      </div>}
      {error && <p role="alert">{error}</p>}
      {notice && <p role="status">{notice}</p>}
    </form>
  </details>;
}

export default function WorkingConceptMediaPublisher(props: Props) {
  if (!props.accountId || !props.vehicleId || !props.revisionId) return null;
  return <AttachmentForm key={JSON.stringify([props.accountId, props.vehicleId, props.revisionId])} {...props} />;
}
