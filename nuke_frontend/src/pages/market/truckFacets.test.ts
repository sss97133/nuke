import { expect, it } from 'vitest';
import { filterTruckMembers, partitionTruckMembers, parseTruckMembers, truckFacet, TRUCK_AXES, type TruckMember } from './truckFacets';
const member = (id: string, model: string, drive: string | null, decoded: TruckMember['decoded'] = null): TruckMember => ({ id, model, drive, year: 1972, usd: 10000, family: 'C10', source: 'Mecum', sale_date: null, body: null, cab: null, series: null, trim: null, drive_observed_at: null, drive_observation_id: null, decoded });
const records = [
  member('a','C-10 Pickup SWB','4WD',{ series: 'C10', weight_class: '1500', bed_length: 'short', bed_style: 'Fleetside', cab_style: 'regular', body: 'pickup' }),
  member('b','C10 Custom Truck LWB','RWD',{ series: 'C10', weight_class: '1500', bed_length: 'long', trim: 'Custom Deluxe', body: 'pickup' }),
  member('c','3100 Pickup',null,{ series: '3100', weight_class: '1500', body: 'pickup' }),
  member('d','K10 Short Bed','RWD',{ series: 'K10', weight_class: '1500', bed_length: 'short', bed_style: 'Stepside', body: 'pickup' }),
  member('e','C10 Short Bed Crew Cab Silverado','conflict'),
];
it('reads every fact from the stored decode and keeps drivetrain on the custody-checked read', () => {
  expect(truckFacet(records[0],'series','Chevrolet')).toBe('C10');
  expect(truckFacet(records[1],'series','Chevrolet')).toBe('C10');
  expect(truckFacet(records[3],'series','Chevrolet')).toBe('K10');
  expect(truckFacet(records[0],'tonnage','Chevrolet')).toBe('½-ton series');
  expect(truckFacet(records[0],'bed','Chevrolet')).toBe('Short bed');
  expect(truckFacet(records[1],'bed','Chevrolet')).toBe('Long bed');
  expect(truckFacet(records[3],'style','Chevrolet')).toBe('Stepside');
  expect(truckFacet(records[0],'body','Chevrolet')).toBe('Regular cab');
  expect(truckFacet(member('x','C30',null,{ body: 'chassis_cab', cab_style: 'crew' }),'body','Chevrolet')).toBe('Cab & chassis');
  expect(truckFacet(records[1],'trim','Chevrolet')).toBe('Custom Deluxe');
  expect(truckFacet(member('x','C1500',null,{ trim: 'Silverado', special_edition: '454 SS' }),'trim','Chevrolet')).toBe('454 SS');
  expect(truckFacet(records[0],'drive','Chevrolet')).toBe('4WD');
  expect(truckFacet({...records[0],drive:'2WD'},'drive','Chevrolet')).toBe('2WD');
  expect(truckFacet(records[3],'drive','Chevrolet')).toBe('2WD');
  expect(truckFacet(records[2],'drive','Chevrolet')).toBe('Unknown drivetrain');
  expect(truckFacet(records[4],'drive','Chevrolet')).toBe('Conflicting drivetrain');
});
it('never reads a fact out of the recorded name: an undecoded truck is unknown on every decoded axis', () => {
  const bare = records[4];
  expect(truckFacet(bare,'series','Chevrolet')).toBe('Unresolved series');
  expect(truckFacet(bare,'tonnage','Chevrolet')).toBe('Unknown nominal class');
  expect(truckFacet(bare,'bed','Chevrolet')).toBe('Unknown bed length');
  expect(truckFacet(bare,'style','Chevrolet')).toBe('Unknown bed style');
  expect(truckFacet(bare,'body','Chevrolet')).toBe('Unknown cab / body');
  expect(truckFacet(bare,'trim','Chevrolet')).toBe('Unknown trim');
  expect(truckFacet({...bare,series:'C10',trim:'Silverado',cab:'Crew Cab'},'trim','Chevrolet')).toBe('Unknown trim');
});
it.each(TRUCK_AXES)('partitions every record exactly once and preserves dollars by %s', axis => {
  const nodes = partitionTruckMembers(records,axis,'Chevrolet');
  expect(nodes.reduce((s,n)=>s+n.count,0)).toBe(5);
  expect(nodes.reduce((s,n)=>s+n.value,0)).toBe(50000);
});
it('makes drill order independent and never falls back to broader membership on empty selection', () => {
  const a = filterTruckMembers(filterTruckMembers(records,{drive:'2WD'},'Chevrolet'),{bed:'Short bed'},'Chevrolet');
  const b = filterTruckMembers(filterTruckMembers(records,{bed:'Short bed'},'Chevrolet'),{drive:'2WD'},'Chevrolet');
  expect(a.map(m=>m.id)).toEqual(['d']); expect(b).toEqual(a);
  expect(filterTruckMembers(records,{drive:'AWD'},'Chevrolet')).toEqual([]);
});
it('rejects incomplete and duplicated memberships and attaches the decoded facts by id', () => {
  const row=['id','3100',1957,50000,'Mecum',null,'3100','4WD',null,null,null,null,null,null];
  const v={n:1,rows:[row],as_of:'2026-10-18',truncated:false};
  expect(parseTruckMembers(v)?.members[0].drive).toBe('4WD');
  expect(parseTruckMembers(v)?.members[0].decoded).toBeNull();
  expect(parseTruckMembers({...v,decoded:{id:{series:'3100',bed_length:'short'},other:{series:'C10'}}})?.members[0].decoded).toEqual({series:'3100',bed_length:'short'});
  expect(parseTruckMembers({...v,decoded:{id:{series:3100}}})).toBeNull();
  expect(parseTruckMembers({...v,decoded:[]})).toBeNull();
  expect(parseTruckMembers({...v,n:2})).toBeNull();
  expect(parseTruckMembers({...v,n:2,rows:[row,row]})).toBeNull();
});

it('shares C/K eras and withholds an overlapping transition year', () => {
  expect(truckFacet(records[0],'era','Chevrolet')).toBe(truckFacet(records[3],'era','Chevrolet'));
  expect(truckFacet({...records[2],year:1955},'era','Chevrolet')).toBe('1955 (era unresolved)');
});
