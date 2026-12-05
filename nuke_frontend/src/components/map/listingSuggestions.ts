import { neighbors } from 'topojson-client';
import type { GeometryCollection } from 'topojson-specification';
import { loadTopology } from './areaLabels';
import { zipCounty } from './oneMapService';
import {
  type CohortQuery,
  type ListingArea,
  type ListingVehicle,
  readListingCohort,
  states,
  withoutPlace,
} from './listingQuery';

export type ListingSuggestions = { scope: string; vehicles: ListingVehicle[] };

async function borderingState(origin: string, areas: ListingArea[]) {
  const fips = states.find((s) => s.code === origin)?.fips;
  const topology = await loadTopology('states');
  const shapes = (topology.objects.states as GeometryCollection).geometries;
  const index = shapes.findIndex((s) => String(s.id) === fips);
  if (index < 0) return;
  const border = new Set(neighbors(shapes)[index].map((i) => String(shapes[i].id)));
  const codes = new Set(states.filter((s) => border.has(s.fips)).map((s) => s.code));
  return areas.filter((a) => a.count > 0 && codes.has(a.key)).sort((a, b) =>
    b.count - a.count || a.key.localeCompare(b.key)
  )[0];
}

// Each larger region must still satisfy all the original vehicle and time filters.
export async function readListingSuggestions(
  query: CohortQuery,
  signal: AbortSignal,
  members?: string[],
): Promise<ListingSuggestions | null> {
  const base = withoutPlace(query);
  const read = async (scope: CohortQuery) => {
    signal.throwIfAborted();
    const result = await readListingCohort(scope, 0, signal, members, false, 6);
    if (!result.coverage_ready) throw new Error('The listing index is updating.');
    return result;
  };
  const zipParent = query.p_zip && !query.p_county ? await zipCounty(query.p_zip, signal) : null;
  const county = query.p_county ?? zipParent;
  const state = states.find((s) => query.p_state ? s.code === query.p_state : s.fips === county?.slice(0, 2));
  if (query.p_zip && county && (!state || state.fips === county.slice(0, 2))) {
    const result = await read({ ...base, p_state: state?.code, p_county: county });
    if (result.vehicles.length) {
      return {
        scope: zipParent ? 'In the county mapped to ZIP ' + query.p_zip : 'In county ' + county,
        vehicles: result.vehicles,
      };
    }
  }
  if (state && (query.p_zip || query.p_city || query.p_county || query.p_coarse_only)) {
    const result = await read({ ...base, p_state: state.code });
    if (result.vehicles.length) return { scope: 'Across ' + state.name, vehicles: result.vehicles };
  }
  const national = await read(base);
  if (!national.vehicles.length) return null;
  if (state && national.areas.length) {
    // An unavailable boundary file still leaves a correctly labelled national alternative.
    const neighbor = await borderingState(state.code, national.areas).catch(() => undefined);
    if (neighbor) {
      const result = await read({ ...base, p_state: neighbor.key });
      if (result.vehicles.length) {
        return { scope: 'In ' + neighbor.label + ', bordering ' + state.name, vehicles: result.vehicles };
      }
    }
  }
  return { scope: 'Across the United States', vehicles: national.vehicles };
}
