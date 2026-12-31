const PRIVATE = /\/storage\/v1\/object\/(?:public|sign|authenticated)\/(user-documents|deal-documents)\/([^?#]+)/;

export interface CallerStore {
  storage: { from(bucket: string): { download(path: string): Promise<{ data: Blob | null; error: unknown }> } };
}

/** The file behind an address in one of our private buckets, asked for with the caller's own rights, so the store decides whether this
 *  caller may open it. Null when it refuses, undefined when the address is not in such a bucket. */
export async function privatePaper(address: string, caller: CallerStore): Promise<Blob | null | undefined> {
  const place = address.match(PRIVATE);
  if (!place) return undefined;
  const { data, error } = await caller.storage.from(place[1]).download(decodeURIComponent(place[2]));
  return error ? null : data;
}
