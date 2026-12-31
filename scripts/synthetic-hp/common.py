import re, json, math
def engine_class(s):
    """normalise an engine string ('327ci V8', '5.7-Liter V8', '3.6L Flat-6', '1,600cc Dual-Port Flat-Four') to '5.4L V8'."""
    if not s: return None
    t=s.replace(',','')
    if re.search(r'rotary|wankel',t,re.I): cfg='Rotary'
    else: cfg=None
    L=None
    m=re.search(r'(\d\.\d)[ -]?(?:l|liter|litre)\b',t,re.I)
    if m: L=float(m.group(1))
    else:
        m=re.search(r'\b(\d{2,3}) ?(?:ci|cid|cu\.? ?in|cubic[ -]inch)',t,re.I)
        if m: L=int(m.group(1))*0.016387
        else:
            m=re.search(r'\b(\d{3,4}) ?cc\b',t,re.I)
            if m: L=int(m.group(1))/1000
    if L is None: return None
    if cfg is None:
        m=re.search(r'\bV[ -]?(4|6|8|10|12|16)\b',t,re.I)
        if m: cfg='V'+m.group(1)
        else:
            m=re.search(r'flat[ -]?(four|six|eight|4|6|8)',t,re.I)
            if m: cfg='Flat-'+{'four':'4','six':'6','eight':'8'}.get(m.group(1).lower(),m.group(1))
            else:
                m=re.search(r'(?:inline|straight|i)[ -]?(three|four|five|six|eight|3|4|5|6|8)\b',t,re.I)
                if m: cfg='Inline-'+{'three':'3','four':'4','five':'5','six':'6','eight':'8'}.get(m.group(1).lower(),m.group(1))
    if cfg is None: return None
    return f"{L:.1f}L {cfg}"
