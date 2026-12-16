"""Select the images to OCR: images of vehicles whose listing text names an engine (labels.json), minus duplicates,
superseded images, people photos and fbcdn (expiring) URLs. Optional per-vehicle cap (ordered by image id).

  python select_ocr_set.py engine_bay_images.json ocr_set_engine_bay.json          # 12,050 images / 1,423 vehicles on 2026-12-15
  python select_ocr_set.py ocr_set_badge.json ocr_set_badge6.json 6                # badge zone, <= 6 per vehicle (4,551 images)
"""
import sys, json, collections
src, dst = sys.argv[1], sys.argv[2]; cap = int(sys.argv[3]) if len(sys.argv) > 3 else None
labels = json.load(open('labels.json'))
labelled = {v for v, l in labels.items() if (l.get('spec') or {}).get('engine')}
by = collections.defaultdict(list)
for i in json.load(open(src)):
    if i['vehicle_id'] in labelled and not i.get('is_duplicate') and not i.get('people_present') \
            and not i.get('is_superseded') and 'fbcdn' not in i['image_url']:
        by[i['vehicle_id']].append(i)
out = []
for v, l in by.items():
    l.sort(key=lambda x: x['id']); out += l[:cap] if cap else l
json.dump(out, open(dst, 'w')); print(len(out), 'images', len(by), 'vehicles')
