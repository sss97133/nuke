import re
# Cited displacement dictionary (cubic inches -> litres, as marketed). Source: manufacturer-published displacements; see docs table.
CI={283:4.6,289:4.7,302:5.0,305:5.0,307:5.0,327:5.4,340:5.6,350:5.7,351:5.8,360:5.9,383:6.3,390:6.4,396:6.5,400:6.6,401:6.6,402:6.6,409:6.7,413:6.8,426:7.0,427:7.0,428:7.0,429:7.0,440:7.2,454:7.4,455:7.5,460:7.5,318:5.2,273:4.5,225:3.7,231:3.8,250:4.1,258:4.2,292:4.8,235:3.9,262:4.3,265:4.3,304:5.0,
      }
# first-pass 'famous' subset where a bare 3-digit number on an air-cleaner/valve cover is overwhelmingly displacement
FAMOUS={283,289,302,305,327,340,350,351,360,383,396,400,402,426,427,428,429,440,454,455,460,318}
KW={'HEMI':('kw','HEMI'),'SUPERDUTY':('kw','SD'),'RAMAIR':('kw','RA'),'COBRAJET':('kw','CJ'),'TURBO':('kw','TURBO')}
def extract(texts):
    """texts: list of OCR lines (conf>=0.4). returns list of (tier, kind, value)"""
    out=[]
    for t in texts:
        u=t.upper().strip(); c=re.sub(r'[^A-Z0-9.]','',u)
        for m in re.finditer(r'(?<!\d)(\d{3})\s?(?:CID|CU\.? ?IN|C\.?I\.?D?|CUBIC ?INCH(?:ES)?)(?![A-Z])',u):
            n=int(m.group(1))
            if n in CI: out.append((1,'L',CI[n]))
        for m in re.finditer(r'(?<![\d.])([1-9]\.\d)\s?-?(?:L|LITRE|LITER|LTR)(?![A-Z])',u):
            out.append((1,'L',float(m.group(1))))
        for m in re.finditer(r'\bV\s?-?(8|6|12|10)\b',u): out.append((1,'cfg','V'+m.group(1)))
        if re.fullmatch(r'\d{3}',c) and int(c) in FAMOUS: out.append((2,'L',CI[int(c)]))
        for m in re.finditer(r'(?<!\d)(\d{3})(?!\d)\s?(?:V-?8|HP)?',u):
            pass
        for k,v in KW.items():
            if k in c: out.append((1,v[0],v[1]))
        m=re.fullmatch(r'([1-9]\.\d)',c)
        if m: out.append((3,'L',float(m.group(1))))
    return out
