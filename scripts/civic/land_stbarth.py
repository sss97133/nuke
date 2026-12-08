#!/usr/bin/env python3
"""Land St Barth public-procurement data in civic.* through the sanctioned writers.

  dotenvx run -q -- python3 -I scripts/civic/land_stbarth.py <data_dir>              # land (service role, PostgREST RPC)
  python3 -I scripts/civic/land_stbarth.py <data_dir> --dry-run <out.json>          # parse only, write the payloads

<data_dir> is the private download folder (nothing from it is committed). It reads the raw payloads:
  construction_public/raw/decp_sbh.json        DECP consolidated rows for the Collectivité (extract of decp.parquet)
  construction_public/raw/boamp_sbh.json       BOAMP API records with their `donnees` (three schemas)
  construction_public/raw/ted/xml/*.xml        TED notices (R2.0.9 and eForms) + ted/full_*.json metadata
  construction_public/raw/ms/ls_sbh*.html      marches-securises.fr listing (977)
  dce/avis_notice.txt (+ .pdf)                 26MF24 AAPC (lots and per-period ceilings)
  dl_rc/rc_<id>.txt (+ .bin)                   PLACE règlements de la consultation (ARS Guadeloupe)
Rows that exist in no structured raw payload come from the agent's CSV transcriptions and land as source
derived_csv, citing the PDF URL: deliberation awards (awards.csv source=Deliberation), deliberation
authorisations (deliberations_comstbarth.csv) and budget-annex lines (pipeline_comstbarth.csv).

Write-time rules (judgments stay in the civic views): one contract row per (source, source_id, lot); amounts
carry the kind their source field gives (no round-number or framework-reference reclassification); holders are
kept as published (a groupement string stays one holder); SIREN only from a published SIRET/SIREN.
"""
import collections
import csv
import glob
import hashlib
import html as htmllib
import json
import os
import re
import sys
import unicodedata
import urllib.error
import urllib.request
import uuid
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

ANTILLES = '-04:00'  # America/St_Barthelemy and America/Guadeloupe: UTC-4, no daylight saving
BATCH = 150
DECP_PARQUET_URL = ('https://static.data.gouv.fr/resources/donnees-essentielles-de-la-commande-publique-consolidees-'
                    'format-tabulaire/11cea8e8-df3e-4ed1-932b-781e2635e432/20261208-051208/decp.parquet')
BOAMP_API_URL = 'https://boamp-datadila.opendatasoft.com/api/explore/v2.1/catalog/datasets/boamp/exports/json'
MS_LIST_URL = ('https://v2.marches-securises.fr/entreprise/?module=liste_consultations&presta=%3Bservices%3Btravaux'
               '%3Bfournitures%3Bautres&liste_dept=977')
MS_DETAIL_URL = 'https://v2.marches-securises.fr/entreprise/?module=consultation|details&cle_dce='
AAPC_26MF24_URL = 'https://v2.marches-securises.fr/entreprise/?cle_dce=1794492052xj9l5j8kxyr3&module=script%7Cdl_la_s'
PLACE_URL = 'https://www.marches-publics.gouv.fr/entreprise/consultation/'
MONTHS = {m: i for i, m in enumerate('janvier février mars avril mai juin juillet août septembre octobre novembre décembre'.split(), 1)}


# ------------------------------------------------------------------------------------------------ helpers
def norm(s):
    return unicodedata.normalize('NFKD', s or '').encode('ascii', 'ignore').decode().lower()


def L(x):
    return [] if x is None else (x if isinstance(x, list) else [x])


def txt(x):
    if isinstance(x, dict):
        return x.get('#text') or ''
    if isinstance(x, list):
        return ' '.join(txt(i) for i in x)
    return '' if x is None else str(x)


def num(x):
    t = txt(x).replace(' ', '').replace('\xa0', '').replace(' ', '').replace(',', '.')
    try:
        return float(t) if t else None
    except ValueError:
        return None


def frnum(s):
    """French printed amount: '45 000,00' / '17 500.00' / '840 000'."""
    s = re.sub(r'[\s \xa0]', '', s)
    if re.search(r',\d{2}$', s):
        s = s.replace('.', '').replace(',', '.')
    return float(s.replace(',', ''))


def cpv8(v):
    m = re.match(r'^\s*(\d{8})', str(v or ''))
    return m.group(1) if m else (str(v).strip() or None if v else None)


def clean(s):
    s = (s or '').strip()
    return s or None


def sha1_file(path):
    h = hashlib.sha1()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def mtime_iso(path):
    return datetime.fromtimestamp(os.path.getmtime(path), timezone.utc).isoformat()


def amt(kind, value, basis='unknown', **kw):
    return dict(kind=kind, amount_eur=round(float(value), 2), basis=basis, **kw)


class Docs:
    """Documents keyed locally; resolved to civic.document ids at landing time."""

    def __init__(self):
        self.by_key = {}

    def file(self, key, source, url, path, media_type, title):
        if key not in self.by_key:
            self.by_key[key] = dict(source=source, url=url, sha1=sha1_file(path), byte_size=os.path.getsize(path),
                                    fetched_at=mtime_iso(path), media_type=media_type, title=title)
        return key

    def cited(self, source, url, title):
        key = 'url:' + url
        if key not in self.by_key:
            self.by_key[key] = dict(source=source, url=url, sha1=None, byte_size=None, fetched_at=None,
                                    media_type='application/pdf', title=title)
        return key


def record(**kw):
    base = dict(lot_no='', holders=[], amounts=[], buyer={})
    base.update(kw)
    if base.get('buyer_ref') and not base.get('buyer_ref_from'):
        base['buyer_ref_from'] = 'published'
    if not base.get('buyer_ref'):
        base['buyer_ref'] = None
        base['buyer_ref_from'] = None
    return base


# ------------------------------------------------------------------------------------------------ DECP
DECP_ID = re.compile(r'^(20\d\d)((?:1[5-9]|2\d)(?:M[A-Z]|MP)\d\d)(.*)$')
REF_TEXT = re.compile(r'(?<![\dA-Z])((?:1[5-9]|2\d)(?:M[A-Z]|MP)\d\d)(?!\d)')


def decp_ref(row):
    """buyer_ref + lot from the published DECP id (Collectivité feeds) or, failing that, the object text."""
    m = DECP_ID.match(row.get('id') or '')
    if m and (row.get('acheteur_id') or '').startswith('219711231'):
        rest, lot = m.group(3), ''
        ml = re.match(r'^(LT|MS|P|L)(\d{1,2})', rest)
        if ml:
            lot = str(int(ml.group(2)))
        return m.group(2), 'source_ref', lot
    m = REF_TEXT.search((row.get('objet') or '').upper())
    lot = ''
    ml = re.search(r'(?i)\blot\s*(?:n\s*[°o]?\s*|no\s*|n°\s*)?0*(\d{1,2})\b', row.get('objet') or '')
    if ml:
        lot = ml.group(1)
    if m:
        return m.group(1), 'object_text', lot
    return None, None, lot


def parse_decp(path, docs, parquet):
    if parquet and os.path.exists(parquet):
        doc = docs.file('decp', 'decp', DECP_PARQUET_URL, parquet, 'application/vnd.apache.parquet',
                        'DECP consolidated tabular export (data.gouv.fr), 2026-12-08 build')
    else:
        doc = docs.file('decp', 'decp', DECP_PARQUET_URL, path, 'application/json', 'DECP rows extracted for the Collectivité')
    rows = json.load(open(path))
    by = collections.OrderedDict()
    for r in rows:
        by.setdefault(r['uid'], []).append(r)
    out = []
    for uid, rs in by.items():
        rs.sort(key=lambda r: -1 if r['modification_id'] is None else r['modification_id'])
        mids = []
        for r in rs:
            if r['modification_id'] not in mids:
                mids.append(r['modification_id'])
        r0 = rs[0]
        base_rows = [r for r in rs if r['modification_id'] == mids[0]]
        cur = rs[-1]
        holders, seen = [], set()
        for r in rs:
            k = (r.get('titulaire_id') or '', r.get('titulaire_nom') or '')
            if k != ('', '') and k not in seen:
                seen.add(k)
                holders.append(dict(name=r.get('titulaire_nom'), id_raw=r.get('titulaire_id'), id_scheme=r.get('titulaire_typeIdentifiant')))
        nature = cur.get('nature') or r0.get('nature') or ''
        base_kind = 'ceiling' if 'accord' in norm(nature) else 'award'
        amounts = []
        if r0.get('montant') is not None:
            amounts.append(amt(base_kind, r0['montant'], 'HT', as_of=r0.get('dateNotification')))
        for mid in mids[1:]:
            mr = next(r for r in rs if r['modification_id'] == mid)
            if mr.get('montant') is not None:
                amounts.append(amt('amendment_total', mr['montant'], 'HT', seq=int(mid), as_of=mr.get('datePublicationDonnees')))
        ref, ref_from, lot = decp_ref(r0)
        dates = [r['dateNotification'] for r in base_rows if r.get('dateNotification')]
        out.append(record(
            source='decp', source_id=uid, lot_no=lot, stage='awarded', notice_type='donnees_essentielles',
            feed=r0.get('sourceDataset'), source_ref=r0.get('id'),
            buyer=dict(name=r0.get('acheteur_nom'), id_raw=r0.get('acheteur_id')), buyer_ref=ref, buyer_ref_from=ref_from,
            object=clean(cur.get('objet') or r0.get('objet')), cpv=cpv8(cur.get('codeCPV') or r0.get('codeCPV')),
            nature=clean(cur.get('type') or r0.get('type')), contract_form=clean(nature), procedure=clean(cur.get('procedure') or r0.get('procedure')),
            published_on=r0.get('datePublicationDonnees'), notified_on=min(dates) if dates else None,
            duration_months=cur.get('dureeMois') if cur.get('dureeMois') is not None else r0.get('dureeMois'),
            place=clean(cur.get('lieuExecution_code') or r0.get('lieuExecution_code')),
            url='https://colibre.fr/marches/' + uid, document_key=doc, holders=holders, amounts=amounts))
    return out


# ------------------------------------------------------------------------------------------------ BOAMP
SBH_BUYER = re.compile(r'(collectivite de (saint|st)[ -]?barth|agence (territoriale )?de l.?environnement de saint[ -]barth|'
                       r'agence territoriale de l.?environnement|irenee de bruyn|de bruyn|port de gustavia|aeroport.*(remy|haenen)|'
                       r'caisse des ecoles de saint[ -]barth|college mireille choisy)')
SBH_TEXT = re.compile(r'(saint[ -]barth|st[ -]barth|gustavia|97133|lorient.*barth|anse des cayes|colombier|flamands|corossol|'
                      r'grand cul de sac|lurin|vitet|toiny|marigot.*barth)')


def boamp_is_sbh(r):
    """Population rule: a St Barth buyer; department 977 when the notice lists no department outside 971/977/978; or a St Barth
    place named in the object of a notice that lists no other department (mainland namesakes out)."""
    b = norm(r.get('nomacheteur'))
    if SBH_BUYER.search(b) and 'anjou' not in b and 'durand' not in b:
        return True
    deps = set(L(r.get('code_departement')) + L(r.get('code_departement_prestation')))
    if '977' in deps and deps <= {'971', '977', '978'}:  # St Barth, alone or with Guadeloupe / Saint-Martin; not nationwide lists
        return True
    o = norm(r.get('objet'))
    if deps - {'971', '977', '978'}:
        return False  # a place-name match in a notice for another department is a namesake
    return bool(SBH_TEXT.search(o)) and not any(w in o for w in ('anjou', 'vals', 'agenais'))


def ext(node):
    return (node or {}).get('ext:UBLExtensions', {}).get('ext:UBLExtension', {}).get('ext:ExtensionContent', {}).get('efext:EformsExtension', {})


def eforms_deadline(dl):
    d, t = txt(dl.get('cbc:EndDate')), txt(dl.get('cbc:EndTime'))
    m1, m2 = re.match(r'(\d{4}-\d{2}-\d{2})', d), re.match(r'(\d{2}:\d{2}(?::\d{2})?)([+-]\d{2}:\d{2}|Z)?', t)
    if not m1:
        return None
    if not m2:
        return None
    return f"{m1.group(1)}T{m2.group(1)}{m2.group(2) or ANTILLES}"


def boamp_stage(nature):
    return 'awarded' if nature in ('ATTRIBUTION', 'EX_ANTE_VOLONTAIRE', 'MODIFICATION', 'INTENTION_CONCLURE') else 'notice'


def parse_boamp(path, docs):
    doc = docs.file('boamp', 'boamp', BOAMP_API_URL, path, 'application/json', 'BOAMP API records matching St Barth (DILA open data)')
    J = json.load(open(path))
    out = []
    for r in J:
        if not boamp_is_sbh(r):
            continue
        d = json.loads(r['donnees']) if r.get('donnees') else {}
        nature = r.get('nature') or ''
        stage = boamp_stage(nature)
        common = dict(source='boamp', source_id=r['idweb'], notice_type=nature, feed=r.get('famille'),
                      buyer=dict(name=(r.get('nomacheteur') or '').split('\n')[0].strip() or None),
                      object=clean(r.get('objet')), nature=clean(','.join(L(r.get('type_marche')))),
                      procedure=clean(r.get('procedure_libelle')), published_on=r.get('dateparution'),
                      deadline_at=r.get('datelimitereponse') if stage == 'notice' else None,
                      url='https://www.boamp.fr/pages/avis/?q=idweb:' + r['idweb'], document_key=doc)
        lots = collections.OrderedDict()  # lot_no -> dict(lot_title, cpv, status, holders, amounts, notified_on, deadline_at)

        def lot(lid, title=None, cpv=None):
            x = lots.setdefault(lid or '', dict(lot_title=None, cpv=None, statuses=[], holders=[], amounts=[], notified_on=None, deadline_at=None, tenders=0))
            x['lot_title'] = x['lot_title'] or clean(title)
            x['cpv'] = x['cpv'] or cpv8(cpv)
            return x

        if 'EFORMS' in d:
            kind_name = list(d['EFORMS'].keys())[0]
            root = d['EFORMS'][kind_name]
            ex = ext(root)
            orgs = {}
            for o in L(ex.get('efac:Organizations', {}).get('efac:Organization')):
                c = o.get('efac:Company', {})
                orgs[txt(c.get('cac:PartyIdentification', {}).get('cbc:ID'))] = (
                    txt(c.get('cac:PartyName', {}).get('cbc:Name')).strip(), txt(c.get('cac:PartyLegalEntity', {}).get('cbc:CompanyID')).strip())
            bo = txt(root.get('cac:ContractingParty', {}).get('cac:Party', {}).get('cac:PartyIdentification', {}).get('cbc:ID'))
            if bo in orgs:
                common['buyer'] = dict(name=orgs[bo][0] or common['buyer']['name'], id_raw=orgs[bo][1] or None)
            pp = root.get('cac:ProcurementProject', {})
            common['buyer_ref'] = clean(txt(pp.get('cbc:ID')))
            common['cpv'] = cpv8(txt(pp.get('cac:MainCommodityClassification', {}).get('cbc:ItemClassificationCode')))
            common['source_ref'] = clean(txt(root.get('cbc:ContractFolderID')))
            rt = pp.get('cac:RequestedTenderTotal', {})
            proc_est, proc_fmax = num(rt.get('cbc:EstimatedOverallContractAmount')), num(ext(rt).get('efbc:FrameworkMaximumAmount'))
            lotinfo = {}
            for lt in L(root.get('cac:ProcurementProjectLot')):
                lid = txt(lt.get('cbc:ID'))
                lp = lt.get('cac:ProcurementProject', {})
                lrt = lp.get('cac:RequestedTenderTotal', {})
                dur = lp.get('cac:PlannedPeriod', {}).get('cbc:DurationMeasure')
                lotinfo[lid] = dict(name=txt(lp.get('cbc:Name')), est=num(lrt.get('cbc:EstimatedOverallContractAmount')),
                                    fmax=num(ext(lrt).get('efbc:FrameworkMaximumAmount')),
                                    cpv=txt(lp.get('cac:MainCommodityClassification', {}).get('cbc:ItemClassificationCode')),
                                    deadline=eforms_deadline(lt.get('cac:TenderingProcess', {}).get('cac:TenderSubmissionDeadlinePeriod', {})),
                                    months=num(dur) if isinstance(dur, dict) and dur.get('@unitCode') == 'MONTH' else None)
            nr = ex.get('efac:NoticeResult', {})
            if stage == 'awarded' and nr:
                tenders = {txt(t.get('cbc:ID')): t for t in L(nr.get('efac:LotTender'))}
                parties = {txt(t.get('cbc:ID')): t for t in L(nr.get('efac:TenderingParty'))}
                settled = {}
                for c in L(nr.get('efac:SettledContract')):
                    for lt in L(c.get('efac:LotTender')):
                        settled[txt(lt.get('cbc:ID'))] = c
                for lr in L(nr.get('efac:LotResult')):
                    lid = txt(lr.get('efac:TenderLot', {}).get('cbc:ID'))
                    li = lotinfo.get(lid, {})
                    x = lot(lid, li.get('name'), li.get('cpv'))
                    code = txt(lr.get('cbc:TenderResultCode'))
                    fav = num(lr.get('efac:FrameworkAgreementValues', {}).get('cbc:MaximumValueAmount'))
                    lts = L(lr.get('efac:LotTender'))
                    x['statuses'].append(code or ('selec-w' if lts else 'no-award'))
                    multi = len(lts) > 1
                    for ltref in lts:
                        tid = txt(ltref.get('cbc:ID'))
                        t = tenders.get(tid, {})
                        val = num(t.get('cac:LegalMonetaryTotal', {}).get('cbc:PayableAmount'))
                        tref = tid if multi else ''
                        if fav is not None and (val is None or abs(val - fav) < 1):
                            x['amounts'].append(amt('ceiling', fav, tender_ref=tref))
                        elif val is not None:
                            x['amounts'].append(amt('award', val, tender_ref=tref))
                        party = parties.get(txt(t.get('efac:TenderingParty', {}).get('cbc:ID')), {})
                        for te in L(party.get('efac:Tenderer')):
                            oid = txt(te.get('cbc:ID'))
                            nm, cid = orgs.get(oid, (oid, ''))
                            x['holders'].append(dict(name=nm, id_raw=cid or None, tender_ref=tref))
                        c = settled.get(tid, {})
                        ad = txt(c.get('cbc:AwardDate'))[:10]
                        if ad and (not x['notified_on'] or ad < x['notified_on']):
                            x['notified_on'] = ad
            else:
                for lid, li in lotinfo.items():
                    x = lot(lid, li['name'], li['cpv'])
                    x['deadline_at'] = li['deadline']
                    x['months'] = li['months']
                    if li['est']:
                        x['amounts'].append(amt('estimate', li['est']))
                    if li['fmax']:
                        x['amounts'].append(amt('ceiling', li['fmax']))
                if not lotinfo and (proc_est or proc_fmax):
                    x = lot('')
                    if proc_est:
                        x['amounts'].append(amt('estimate', proc_est))
                    if proc_fmax:
                        x['amounts'].append(amt('ceiling', proc_fmax))
        elif any(k in d for k in ('FNSimple', 'MAPA', 'DSP')):
            root = list(d.values())[0]
            org = root.get('organisme', {})
            common['buyer'] = dict(name=org.get('nomOfficiel') or common['buyer']['name'], id_raw=org.get('codeIdentificationNational'))
            m = re.search(r'"classPrincipale": "(\d+)', json.dumps(root, ensure_ascii=False))
            common['cpv'] = cpv8(m.group(1)) if m else None
            x = lot('')
            if stage == 'awarded':
                x['statuses'].append('awarded')
                for t in L(r.get('titulaire')):
                    x['holders'].append(dict(name=t))
        else:
            ident = d.get('IDENTITE') or {}
            if isinstance(ident, dict) and ident.get('CODE_IDENT_NATIONAL'):
                common['buyer'] = dict(name=clean(txt(ident.get('DENOMINATION'))) or common['buyer']['name'], id_raw=txt(ident.get('CODE_IDENT_NATIONAL')))
            ob = d.get('OBJET') if isinstance(d.get('OBJET'), dict) else {}
            common['buyer_ref'] = clean(txt(ob.get('REF_MARCHE')))
            m = re.search(r'"PRINCIPAL": "(\d+)', json.dumps(d, ensure_ascii=False))
            common['cpv'] = cpv8(m.group(1)) if m else None
            att = d.get('ATTRIBUTION')
            if isinstance(att, dict) and att.get('DECISION'):
                decs = L(att.get('DECISION'))
                per_lot = collections.Counter(str(dec.get('NUM_LOT') or '') for dec in decs)
                pos = collections.Counter()
                for dec in decs:
                    lid = str(dec.get('NUM_LOT') or '')
                    pos[lid] += 1
                    tref = str(pos[lid]) if per_lot[lid] > 1 else ''
                    x = lot(lid, txt(dec.get('INTITULE')) or txt(dec.get('DESCRIPTION')))
                    x['statuses'].append('awarded' if 'ATTRIBUE' in dec else ('sans_suite' if 'SANS_SUITE' in dec else
                                         ('infructueux' if ('INFRUCTUEUX' in dec or 'NON_ATTRIBUE' in dec) else 'awarded')))
                    ren = dec.get('RENSEIGNEMENT') or {}
                    ren = ren[0] if isinstance(ren, list) and ren else ren
                    ren = ren if isinstance(ren, dict) else {}
                    v = num(ren.get('MONTANT'))
                    if v is not None:
                        x['amounts'].append(amt('award', v, tender_ref=tref))
                    elif ren.get('MONTANT_MAXI') is not None and num(ren.get('MONTANT_MAXI')) is not None:
                        x['amounts'].append(amt('ceiling', num(ren.get('MONTANT_MAXI')), tender_ref=tref))
                    if num(ren.get('ESTIMATION_INITIALE')) is not None:
                        x['amounts'].append(amt('estimate', num(ren.get('ESTIMATION_INITIALE')), tender_ref=tref))
                    for t in L(dec.get('TITULAIRE')):
                        if isinstance(t, dict) and (txt(t.get('DENOMINATION')).strip() or t.get('CODE_IDENT_NATIONAL')):
                            x['holders'].append(dict(name=txt(t.get('DENOMINATION')).strip(), id_raw=clean(txt(t.get('CODE_IDENT_NATIONAL'))), tender_ref=tref))
                    da = txt(ren.get('DATE_ATTRIBUTION'))[:10]
                    if re.match(r'\d{4}-\d{2}-\d{2}$', da) and (not x['notified_on'] or da < x['notified_on']):
                        x['notified_on'] = da
                vt = num(att.get('VALEUR_TOTALE'))
                if vt and not any(a['kind'] == 'award' for x in lots.values() for a in x['amounts']):
                    lot('')['amounts'].append(amt('award', vt))
            else:
                car = ob.get('CARACTERISTIQUES', {}) if isinstance(ob.get('CARACTERISTIQUES'), dict) else {}
                v = num(car.get('VALEUR_TOTALE')) or num(car.get('VALEUR'))
                lotl = L((ob.get('LOTS') or {}).get('LOT')) if isinstance(ob.get('LOTS'), dict) else []
                for lt in lotl:
                    if not isinstance(lt, dict):
                        continue
                    x = lot(str(lt.get('NUM') or ''), txt(lt.get('INTITULE')) or txt(lt.get('DESCRIPTION')))
                    lv = num(lt.get('VALEUR'))
                    if lv:
                        x['amounts'].append(amt('estimate', lv))
                if v and not any(x['amounts'] for x in lots.values()):
                    lot('')['amounts'].append(amt('estimate', v))
                if stage == 'awarded' and r.get('titulaire'):
                    x = lot('')
                    x['statuses'].append('awarded')
                    for t in L(r.get('titulaire')):
                        x['holders'].append(dict(name=t))
        if not lots:
            lot('')
        for lid, x in lots.items():
            st = stage
            if stage == 'awarded' and x['statuses'] and all(s in ('sans_suite', 'infructueux', 'no-award', 'clos-nw', 'open-nw') for s in x['statuses']):
                st = 'not_awarded'
            rec = record(**common, lot_no=lid, stage=st, lot_title=x['lot_title'], holders=x['holders'], amounts=dedupe_amounts(x['amounts']))
            if x['cpv']:
                rec['cpv'] = x['cpv']
            if x['notified_on']:
                rec['notified_on'] = x['notified_on']
            if x.get('deadline_at') and st == 'notice':
                rec['deadline_at'] = x['deadline_at']
            if x.get('months'):
                rec['duration_months'] = x['months']
            out.append(rec)
    return out


def dedupe_amounts(amounts):
    """One amount per writer key; a repeated key keeps its first published value."""
    seen, out = set(), []
    for a in amounts:
        k = (a['kind'], a.get('period_scope', 'term'), a.get('period_no', 0), a.get('seq', 0), a.get('tender_ref', ''))
        if k not in seen:
            seen.add(k)
            out.append(a)
    return out


# ------------------------------------------------------------------------------------------------ TED
def ln(tag):
    return tag.rsplit('}', 1)[-1]


def first(el, name):
    if el is None:
        return None
    for e in el.iter():
        if ln(e.tag) == name:
            return e
    return None


def find_all(el, name):
    return [] if el is None else [e for e in el.iter() if ln(e.tag) == name]


def etext(el):
    return ' '.join(t.strip() for t in el.itertext() if t.strip()) if el is not None else ''


def parse_ted(ted_dir, docs):
    meta = {}
    for f in glob.glob(os.path.join(ted_dir, 'full_*.json')):
        for n in json.load(open(f)).get('notices', []):
            meta[n['publication-number']] = n
    out = []
    for fn in sorted(glob.glob(os.path.join(ted_dir, 'xml', '*.xml'))):
        pid = os.path.basename(fn)[:-4]
        try:
            root = ET.parse(fn).getroot()
        except ET.ParseError:
            continue
        url = f'https://ted.europa.eu/fr/notice/-/detail/{pid}'
        doc = docs.file('ted:' + pid, 'ted', f'https://ted.europa.eu/fr/notice/{pid}/xml', fn, 'application/xml', f'TED notice {pid}')
        m = meta.get(pid, {})
        common = dict(source='ted', source_id=pid, notice_type=m.get('notice-type'), feed=None,
                      buyer=dict(name=((m.get('buyer-name') or {}).get('fra') or (m.get('buyer-name') or {}).get('eng') or [None])[0]),
                      cpv=cpv8((m.get('classification-cpv') or [None])[0]), nature=clean(','.join(sorted(set(m.get('contract-nature') or [])))),
                      procedure=m.get('procedure-type'), published_on=(m.get('publication-date') or '')[:10] or None, url=url, document_key=doc)
        recs = collections.OrderedDict()

        def lot(lid, title=None):
            x = recs.setdefault(lid or '', dict(lot_title=None, statuses=[], holders=[], amounts=[], notified_on=None))
            x['lot_title'] = x['lot_title'] or clean(title)
            return x

        tags = {ln(e.tag) for e in [root] + list(root)}
        awarded = False
        if not tags & {'ContractAwardNotice', 'ContractNotice', 'PriorInformationNotice'}:
            forms = [e for e in root.iter() if ln(e.tag).startswith('F0') and e.get('LG')]
            form = next((f for f in forms if f.get('LG') == 'FR'), forms[0] if forms else None)
            if form is None:
                continue
            cb = first(form, 'ADDRESS_CONTRACTING_BODY')
            common['buyer'] = dict(name=clean(etext(first(cb, 'OFFICIALNAME'))) or common['buyer']['name'], id_raw=clean(etext(first(cb, 'NATIONALID'))))
            oc = first(form, 'OBJECT_CONTRACT')
            common['object'] = clean(etext(first(oc, 'TITLE')))
            common['buyer_ref'] = clean(etext(first(form, 'REFERENCE_NUMBER')))
            lotdesc = {}
            for od in find_all(form, 'OBJECT_DESCR'):
                vo = first(od, 'VAL_OBJECT')
                lotdesc[etext(first(od, 'LOT_NO'))] = dict(title=etext(first(od, 'TITLE')), est=num(etext(vo)) if vo is not None else None)
            acs = find_all(form, 'AWARD_CONTRACT')
            awarded = bool(acs)
            for ac in acs:
                lno = etext(first(ac, 'LOT_NO'))
                x = lot(lno, etext(first(ac, 'TITLE')) or lotdesc.get(lno, {}).get('title'))
                aw = first(ac, 'AWARDED_CONTRACT')
                if aw is None:
                    x['statuses'].append('not_awarded')
                    continue
                x['statuses'].append('awarded')
                cno = etext(first(ac, 'CONTRACT_NO'))
                tref = cno if sum(1 for a in acs if etext(first(a, 'LOT_NO')) == lno) > 1 else ''
                for c in find_all(aw, 'CONTRACTOR'):
                    x['holders'].append(dict(name=etext(first(c, 'OFFICIALNAME')), id_raw=clean(etext(first(c, 'NATIONALID'))), tender_ref=tref))
                vt = first(aw, 'VAL_TOTAL')
                if vt is not None and num(etext(vt)) is not None:
                    x['amounts'].append(amt('award', num(etext(vt)), tender_ref=tref))
                elif first(aw, 'VAL_RANGE_TOTAL') is not None:
                    hi = num(etext(first(first(aw, 'VAL_RANGE_TOTAL'), 'HIGH')))
                    if hi is not None:
                        x['amounts'].append(amt('ceiling', hi, tender_ref=tref))
                dc = etext(first(aw, 'DATE_CONCLUSION_CONTRACT'))[:10]
                if re.match(r'\d{4}-\d{2}-\d{2}$', dc):
                    x['notified_on'] = min(filter(None, [x['notified_on'], dc]))
            if not acs:
                dd, tt = etext(first(form, 'DATE_RECEIPT_TENDERS')), etext(first(form, 'TIME_RECEIPT_TENDERS'))
                if re.match(r'\d{4}-\d{2}-\d{2}$', dd) and re.match(r'\d{2}:\d{2}$', tt):
                    common['deadline_at'] = f'{dd}T{tt}:00{ANTILLES}'
                for lno, dsc in lotdesc.items():
                    x = lot(lno, dsc['title'])
                    if dsc['est']:
                        x['amounts'].append(amt('estimate', dsc['est']))
                est = first(form, 'VAL_ESTIMATED_TOTAL')
                if not lotdesc and est is not None and num(etext(est)):
                    lot('')['amounts'].append(amt('estimate', num(etext(est))))
        else:
            orgs = {}
            for o in find_all(root, 'Organization'):
                pi, pn, pl = first(o, 'PartyIdentification'), first(o, 'PartyName'), first(o, 'PartyLegalEntity')
                orgs[etext(first(pi, 'ID'))] = (etext(first(pn, 'Name')), etext(first(pl, 'CompanyID')))
            cp = next((e for e in root if ln(e.tag) == 'ContractingParty'), None)
            bo = etext(first(first(cp, 'PartyIdentification'), 'ID')) if cp is not None else ''
            if bo in orgs:
                common['buyer'] = dict(name=orgs[bo][0] or common['buyer']['name'], id_raw=clean(orgs[bo][1]))
            pp = next((e for e in root if ln(e.tag) == 'ProcurementProject'), None)
            if pp is not None:
                for e in pp:
                    if ln(e.tag) == 'Name' and e.get('languageID') in (None, 'FRA') and not common.get('object'):
                        common['object'] = clean(e.text)
                    if ln(e.tag) == 'ID':
                        common['buyer_ref'] = clean(e.text)
            lotnames = {}
            for lt in [e for e in root if ln(e.tag) == 'ProcurementProjectLot']:
                lpp = first(lt, 'ProcurementProject')
                nm = next((e.text for e in (lpp if lpp is not None else []) if ln(e.tag) == 'Name'), '')
                est, fmax = first(lpp, 'EstimatedOverallContractAmount'), first(lpp, 'FrameworkMaximumAmount')
                lotnames[etext(first(lt, 'ID'))] = dict(name=nm, est=num(est.text) if est is not None else None, fmax=num(fmax.text) if fmax is not None else None)
            nr = first(root, 'NoticeResult')
            if nr is not None:
                awarded = True
                tenders = {etext(first(t, 'ID')): t for t in find_all(nr, 'LotTender')
                           if first(t, 'LegalMonetaryTotal') is not None or first(t, 'TenderingParty') is not None}
                parties = {etext(first(tp, 'ID')): [etext(first(x, 'ID')) for x in find_all(tp, 'Tenderer')]
                           for tp in find_all(nr, 'TenderingParty') if first(tp, 'Tenderer') is not None}
                for lr in find_all(nr, 'LotResult'):
                    lid = etext(first(first(lr, 'TenderLot'), 'ID'))
                    x = lot(lid, lotnames.get(lid, {}).get('name'))
                    fv = first(lr, 'MaximumValueAmount')
                    fav = num(fv.text) if fv is not None else None
                    lts = [etext(first(c, 'ID')) for c in lr if ln(c.tag) == 'LotTender']
                    x['statuses'].append('awarded' if lts else 'no-award')
                    for tid in lts:
                        tref = tid if len(lts) > 1 else ''
                        t = tenders.get(tid)
                        val = None
                        if t is not None:
                            pa = first(t, 'PayableAmount')
                            val = num(pa.text) if pa is not None else None
                            tp = etext(first(first(t, 'TenderingParty'), 'ID'))
                            for o in parties.get(tp, []):
                                nm, cid = orgs.get(o, (o, ''))
                                x['holders'].append(dict(name=nm, id_raw=clean(cid), tender_ref=tref))
                        if fav is not None and (val is None or abs(val - fav) < 1):
                            x['amounts'].append(amt('ceiling', fav, tender_ref=tref))
                        elif val is not None:
                            x['amounts'].append(amt('award', val, tender_ref=tref))
            else:
                for lid, dsc in lotnames.items():
                    x = lot(lid, dsc['name'])
                    if dsc['est']:
                        x['amounts'].append(amt('estimate', dsc['est']))
                    if dsc['fmax']:
                        x['amounts'].append(amt('ceiling', dsc['fmax']))
        if not recs:
            lot('')
        for lid, x in recs.items():
            st = 'awarded' if awarded else 'notice'
            if awarded and x['statuses'] and all(s in ('not_awarded', 'no-award') for s in x['statuses']):
                st = 'not_awarded'
            rec = record(**common, lot_no=lid, stage=st, lot_title=x['lot_title'], holders=x['holders'], amounts=dedupe_amounts(x['amounts']))
            if x['notified_on']:
                rec['notified_on'] = x['notified_on']
            if st != 'notice':
                rec['deadline_at'] = None
            out.append(rec)
    return out


# ------------------------------------------------------------------------------------------------ marches-securises + 26MF24
def fr_date(s):
    m = re.search(r'(\d{1,2})\s+([a-zéû]+)\s+(\d{4})(?:\s*-\s*(\d{1,2}):(\d{2}))?', (s or '').lower())
    if not m or m.group(2) not in MONTHS:
        return None, None
    d = f'{int(m.group(3)):04d}-{MONTHS[m.group(2)]:02d}-{int(m.group(1)):02d}'
    return d, (f'{d}T{int(m.group(4)):02d}:{m.group(5)}:00{ANTILLES}' if m.group(4) else None)


def ms_listing(path):
    s = open(path, encoding='utf-8', errors='replace').read()
    t = re.sub(r'<script\b.*?</script[^>]*>|<style\b.*?</style[^>]*>', '', s, flags=re.S | re.I)
    t = re.sub(r'<a[^>]*cle_dce=([A-Za-z0-9]+)[^>]*>', r'\nCLE_DCE=\1\n', t)
    lines = [x.strip() for x in htmllib.unescape(re.sub(r'<[^>]+>', '\n', t)).split('\n') if x.strip()]
    out = []
    for i, x in enumerate(lines):
        if x != 'Référence':
            continue
        j = i - 1
        while j > 0 and lines[j] == '##':
            j -= 1
        rec = dict(buyer=lines[j], reference=lines[i + 1])
        k = i + 2
        while k < len(lines) - 1 and lines[k] != 'Référence' and k < i + 60:
            y = lines[k]
            if y.startswith('Type de marché'):
                rec['type'] = lines[k + 1]
            elif y == 'Référence interne':
                rec['ref_interne'] = lines[k + 1]
            elif y.startswith('Procédure'):
                rec['procedure'] = lines[k + 1]
            elif y.startswith('Date de publication'):
                rec['pub'] = lines[k + 1]
            elif y.startswith('Date de clôture'):
                rec['cloture'] = lines[k + 1]
            elif y.startswith('CLE_DCE=') and 'cle_dce' not in rec:
                rec['cle_dce'] = y[8:]
            elif y.startswith('Objet') and lines[k + 1] != '##':
                rec['objet'] = lines[k + 1]
            if y == 'Répondre à la consultation':
                break
            k += 1
        out.append(rec)
    return out


def parse_aapc_lots(path):
    """26MF24 AAPC: per lot, the maximum for the initial period and each renewal period (HT)."""
    t = open(path, encoding='utf-8', errors='replace').read()
    lots = collections.OrderedDict()
    cur = None
    flat = re.sub(r'[ \t]*\n[ \t]*', ' ', t)
    for m in re.finditer(r'Lot n°(\d+)\s+(.+?)\s+Le montant maximum|période (initiale|de reconduction n°(\d+)) est\s+de ([\d  \xa0.,]+?)\s*euros (HT|TTC)', flat):
        if m.group(1):
            cur = lots.setdefault(m.group(1), dict(title=m.group(2).strip(), periods={}))
            continue
        if cur is None:
            continue
        pno = 0 if m.group(3) == 'initiale' else int(m.group(4))
        cur['periods'].setdefault(pno, (frnum(m.group(5)), m.group(6)))
    obj = re.search(r"Objet de l'accord-cadre :\s*(.+?)\s*-?\s*\n\s*\n", t, re.S)
    siret = re.search(r'SIRET\s*:\s*([\d ]+)', t)
    cpvs = {g[0]: g[1] for g in re.findall(r'lot n°(\d+)\s*:\s*CPV principal\s*:\s*(\d{8})', t)}
    return lots, (re.sub(r'\s+', ' ', obj.group(1)).strip(' -') if obj else None), (re.sub(r'\D', '', siret.group(1)) if siret else None), cpvs


def parse_ms(data, docs):
    out = []
    lst = []
    for p in sorted(glob.glob(os.path.join(data, 'construction_public/raw/ms/ls_sbh*.html'))):
        doc = docs.file('ms:' + os.path.basename(p), 'marches_securises', MS_LIST_URL, p, 'text/html', 'marches-securises.fr listing, department 977')
        for r in ms_listing(p):
            if '977' in r.get('buyer', '') or 'Barth' in r.get('buyer', ''):
                lst.append((r, doc))
    seen = set()
    aapc_txt, aapc_pdf = os.path.join(data, 'dce/avis_notice.txt'), os.path.join(data, 'dce/avis_notice.pdf')
    for r, doc in lst:
        if r['reference'] in seen:
            continue
        seen.add(r['reference'])
        pub, _ = fr_date(r.get('pub'))
        _, deadline = fr_date(r.get('cloture'))
        nature = (r.get('type') or '').split('/')[-1].strip() or None
        common = dict(source='marches_securises', source_id=r['reference'], stage='notice', notice_type='consultation',
                      buyer=dict(name=r['buyer']), buyer_ref=r.get('ref_interne'), object=r.get('objet'), nature=nature,
                      procedure=r.get('procedure'), published_on=pub, deadline_at=deadline,
                      url=MS_DETAIL_URL + r['cle_dce'] if r.get('cle_dce') else MS_LIST_URL, document_key=doc)
        if r.get('ref_interne') == '26MF24' and os.path.exists(aapc_txt):
            lots, obj, siret, cpvs = parse_aapc_lots(aapc_txt)
            adoc = docs.file('aapc:26MF24', 'marches_securises', AAPC_26MF24_URL, aapc_pdf if os.path.exists(aapc_pdf) else aapc_txt,
                             'application/pdf', '26MF24 AAPC (annonce légale), Collectivité de Saint-Barthélemy')
            common.update(object=obj or common['object'], contract_form='Accord-cadre', document_key=adoc,
                          buyer=dict(name=r['buyer'], id_raw=siret), duration_months=12)
            for lno, li in lots.items():
                amounts = [amt('ceiling', v, basis, period_scope='period', period_no=p) for p, (v, basis) in sorted(li['periods'].items())]
                out.append(record(**common, lot_no=lno, lot_title=li['title'], cpv=cpvs.get(lno), renewals=max(li['periods']) if li['periods'] else None,
                                  amounts=amounts))
            continue
        out.append(record(**common))
    return out


# ------------------------------------------------------------------------------------------------ PLACE (ARS Guadeloupe)
def parse_place(data, docs):
    out = []
    for tp in sorted(glob.glob(os.path.join(data, 'dl_rc/rc_*.txt'))):
        m = re.match(r'rc_(\d+)\.txt$', os.path.basename(tp))
        if not m:
            continue
        cid = m.group(1)
        t = open(tp, encoding='utf-8', errors='replace').read()
        pdf = tp[:-4] + '.bin'
        doc = docs.file('place:' + cid, 'place', PLACE_URL + cid, pdf if os.path.exists(pdf) else tp, 'application/pdf',
                        f'PLACE consultation {cid}: règlement de la consultation')
        head = t.split('Règlement de la consultation')[0]
        hl = [x.strip() for x in head.split('\n') if x.strip()]
        buyer_name, obj = hl[0], re.sub(r'\s+', ' ', ' '.join(hl[1:])).strip()
        ref = re.search(r'Numéro de consultation\s*:\s*([A-Z0-9\- ]+?)\s*\n', t)
        siret = re.search(r'Siret\s*:\s*(\d{14})', t)
        dl = re.search(r'au plus tard le (\d{1,2}) ([a-zéû]+) (\d{4}) à (\d{1,2})\s*:\s*(\d{2})', t)
        deadline = (f'{dl.group(3)}-{MONTHS[dl.group(2)]:02d}-{int(dl.group(1)):02d}T{int(dl.group(4)):02d}:{dl.group(5)}:00{ANTILLES}' if dl else None)
        ferme = re.search(r'durée ferme de [a-z]+ \((\d+)\) mois', t)
        recond = re.search(r'pour (?:[a-z]+ )?\((\d+)\) périodes complémentaires', t)
        common = dict(source='place', source_id=cid, stage='notice', notice_type='consultation', buyer=dict(name=buyer_name, id_raw=siret.group(1) if siret else None),
                      buyer_ref=re.sub(r'\s+', '', ref.group(1)) if ref else None, object=obj, contract_form='Accord-cadre',
                      procedure="Appel d'offres ouvert" if "appel d'offres" in norm(t[:3000]) or 'appel d.offres ouvert' in norm(t[:3000]) else None,
                      deadline_at=deadline, duration_months=int(ferme.group(1)) if ferme else None, renewals=int(recond.group(1)) if recond else None,
                      url=PLACE_URL + cid, document_key=doc)
        lot_est = {g[0]: frnum(g[1]) for g in re.findall(r'LOT (\d+)\s*:\s*([\d  \xa0]+)\s*€\s*HT', t)}
        lot_max = {}
        sect = re.search(r'Montant maximum en euros(.+?)ce montant maximum aura', t, re.S)
        if sect:
            for g in re.findall(r'\n\s*(\d)\s{2,}.*?([\d  \xa0]{3,})\s*€', sect.group(1)):
                lot_max[g[0]] = frnum(g[1])
        names = {}
        for g in re.finditer(r'\n\s*(\d)\s{3,}(Prestations[^\n]+)', t):
            names.setdefault(g.group(1), g.group(2).strip())
        if lot_est or lot_max:
            for lno in sorted(set(lot_est) | set(lot_max)):
                amounts = []
                if lno in lot_est:
                    amounts.append(amt('estimate', lot_est[lno], 'HT'))
                if lno in lot_max:
                    amounts.append(amt('ceiling', lot_max[lno], 'HT'))
                out.append(record(**common, lot_no=lno, lot_title=names.get(lno), amounts=amounts))
        else:
            e = re.search(r'montant estimatif[^.]*?est de ([\d  \xa0]+)\s*€\s*HT', t)
            mx = re.search(r'montant maximum en valeur\s+de ([\d  \xa0]+)\s*€\s*HT', t)
            amounts = ([amt('estimate', frnum(e.group(1)), 'HT')] if e else []) + ([amt('ceiling', frnum(mx.group(1)), 'HT')] if mx else [])
            out.append(record(**common, amounts=amounts))
    return out


# ------------------------------------------------------------------------------------------------ derived_csv
def siret_from(s):
    m = re.search(r'SIRET\s*(\d{14})', s or '')
    return m.group(1) if m else None


def parse_derived(data, docs):
    recs, lines = [], []
    cp = os.path.join(data, 'construction_public')
    for r in csv.DictReader(open(os.path.join(cp, 'awards.csv'))):
        if r['source'] != 'Deliberation':
            continue
        doc = docs.cited('derived_csv', r['url'], f"Deliberation {r['source_id']} (PDF, transcribed)")
        names = [n.strip() for n in [r['winner_name']] if n.strip()]
        amounts = [amt(r['amount_kind'], float(r['amount_eur']))] if r['amount_kind'] in ('award', 'ceiling') and r['amount_eur'] else []
        ml = re.search(r'(?i)\blot\s*(?:n\s*[°o]?\s*)?0*(\d{1,2})\b', r['object'])
        recs.append(record(source='derived_csv', source_id=r['source_id'], lot_no=r['lot'] or (ml.group(1) if ml else ''), stage='awarded', notice_type='deliberation',
                           feed='comstbarth_deliberation', buyer=dict(name=r['buyer'], id_raw=r['buyer_siret'] or None),
                           buyer_ref=r['ref'] or None, object=r['object'], cpv=r['cpv'] or None, notified_on=r['date'] or None,
                           url=r['url'], document_key=doc,
                           holders=[dict(name=n, id_raw=r['winner_siret'] or None) for n in names], amounts=amounts))
    occ = collections.Counter()

    def add_line(src_id, key, sub, period, amount, buyer, status, note, url):
        k = (src_id, key, sub, period)
        occ[k] += 1
        doc = docs.cited('derived_csv', url, f'{src_id} (PDF, transcribed)')
        lines.append(dict(source='derived_csv', source_id=src_id, line_key=key, sub_kind=sub, period_label=period, occurrence=occ[k],
                          period_year=int(period) if re.match(r'^\d{4}$', period) else None,
                          buyer=dict(name=re.sub(r'\s*\(SIRET.*', '', buyer), id_raw=siret_from(buyer)),
                          amount_eur=round(amount, 2), basis='unknown', status_note=status or None, note=note or None, url=url, document_key=doc))

    skipped = 0
    for r in csv.DictReader(open(os.path.join(cp, 'deliberations_comstbarth.csv'))):
        if r['amount_kind'] != 'authorisation':
            continue
        try:
            a = float(r['amount_eur'])
        except ValueError:
            skipped += 1
            continue
        add_line(r['source_id'], r['object'], 'ap_total', (r['date'] or '')[:4], a, r['buyer'], 'authorisation created/revised by deliberation', None, r['url'])
    sub = {'realise': 'spent', 'budget_line': 'voted', 'cp_year': 'cp_scheduled', 'ap_total': 'ap_total', 'estimate': 'estimate'}
    for r in csv.DictReader(open(os.path.join(cp, 'pipeline_comstbarth.csv'))):
        try:
            a = float(r['amount_eur'])
        except ValueError:
            skipped += 1
            continue
        period = '' if r['year'] in ('', 'unknown') else r['year']
        add_line(r['source_doc'], r['project'], sub[r['amount_kind']], period, a, r['buyer'], r['status'], r['notes'], r['url'])
    return recs, lines, skipped


# ------------------------------------------------------------------------------------------------ landing
def rpc(origin, key, fn, payload):
    req = urllib.request.Request(f'{origin}/rest/v1/rpc/{fn}', data=json.dumps({'p': payload}).encode(), method='POST',
                                 headers={'apikey': key, 'Authorization': f'Bearer {key}', 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            return json.loads(resp.read() or b'null')
    except urllib.error.HTTPError as e:
        raise SystemExit(f'{fn} failed: HTTP {e.code} {e.read()[:500]!r}')


def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    data = os.path.abspath(args[0])
    dry = args[2] if len(args) > 2 and args[1] == '--dry-run' else None
    cp = os.path.join(data, 'construction_public/raw')
    docs = Docs()
    by_src = collections.OrderedDict()
    by_src['decp'] = parse_decp(os.path.join(cp, 'decp_sbh.json'), docs, os.path.join(cp, 'decp.parquet'))
    by_src['boamp'] = parse_boamp(os.path.join(cp, 'boamp_sbh.json'), docs)
    by_src['ted'] = parse_ted(os.path.join(cp, 'ted'), docs)
    by_src['marches_securises'] = parse_ms(data, docs)
    by_src['place'] = parse_place(data, docs)
    derived, lines, skipped = parse_derived(data, docs)
    by_src['derived_csv'] = derived
    records = [r for rs in by_src.values() for r in rs]
    keys = collections.Counter((r['source'], r['source_id'], r['lot_no']) for r in records)
    dup = [k for k, v in keys.items() if v > 1]
    if dup:
        raise SystemExit(f'duplicate (source, source_id, lot_no) in parse: {dup[:5]}')

    summary = collections.Counter()
    for r in records:
        summary[(r['source'], r['stage'], 'records')] += 1
        for a in r['amounts']:
            summary[(r['source'], r['stage'], 'amount:' + a['kind'])] += 1
    for l in lines:
        summary[('derived_csv', 'budget_line', l['sub_kind'])] += 1

    if dry:
        json.dump(dict(documents=docs.by_key, records=records, budget_lines=lines), open(dry, 'w'), ensure_ascii=False, default=str)
        print(f'dry run: {len(docs.by_key)} documents, {len(records)} records, {len(lines)} budget lines, {skipped} lines without amount -> {dry}')
    else:
        origin = os.environ.get('VITE_SUPABASE_URL', '').rstrip('/')
        key = os.environ.get('SUPABASE_SERVICE_ROLE_KEY', '')
        if not origin or not key:
            raise SystemExit('run under dotenvx: VITE_SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required')
        ids = {k: rpc(origin, key, 'civic_land_document', v) for k, v in docs.by_key.items()}
        tot = collections.Counter()
        for r in records:
            r['document_id'] = ids[r.pop('document_key')]
        for l in lines:
            l['document_id'] = ids[l.pop('document_key')]
        for i in range(0, len(records), BATCH):
            tot.update(rpc(origin, key, 'civic_land_record', records[i:i + BATCH]))
        for i in range(0, len(lines), BATCH):
            tot.update(rpc(origin, key, 'civic_land_budget_line', lines[i:i + BATCH]))
        print(f'landed: {len(ids)} documents; ' + ', '.join(f'{k}={v}' for k, v in sorted(tot.items())) + f'; {skipped} lines without amount skipped')
    for k in sorted(summary):
        print('  {:<18} {:<12} {:<22} {:>6}'.format(*k, summary[k]))


if __name__ == '__main__':
    main()
