"""The photos of a villa come from its own gallery on the stored page, in the page's order, and a changed page is noticed.

  python3 -m unittest discover -s scripts/island -p 'test_land_stbarth_photos.py'
"""
import contextlib
import hashlib
import io
import json
import tempfile
import unittest
from pathlib import Path

from land_stbarth_island import land_photos, photos_of

SIBARTH = [{'data': 1}, {'villa-x': 2}, {'data': 3}, {'Villas': 4}, {'docs': 5}, [6], {'cover': 7, 'photos': 8, 'rooms': 9},
           {'url': 10, 'width': 11, 'height': 12}, [13], [14, 15], 'https://cms.example/a.jpg', 3000, 2000, {'url': 16, 'width': 11, 'height': 12},
           {'name': 17, 'photos': 18}, {'name': 19, 'photos': 20}, 'https://cms.example/b.jpg', 'Terrace', [7], 'Bedroom 1', [21],
           {'url': 22, 'width': 12, 'height': 11}, 'https://cms.example/c.jpg']
LEBARTH = {'props': {'pageProps': {'currentVilla': {'images': [
    {'id': 9, 'isMainImage': False, 'order': 1, 'galleryCategory': None, 'image': {'url': '/uploads/d.jpg', 'width': 900, 'height': 600}},
    {'id': 8, 'isMainImage': False, 'order': 1, 'galleryCategory': {'name': 'Kitchen'}, 'image': {'url': '/uploads/c.jpg', 'width': 900, 'height': 600}},
    {'isMainImage': True, 'order': 5, 'galleryCategory': None, 'image': {'url': '/uploads/b.jpg', 'width': 3000, 'height': 2000}},
    {'isMainImage': True, 'order': 2, 'galleryCategory': {'name': 'Outdoor'}, 'image': {'url': '/uploads/a.jpg', 'width': 3000, 'height': 2000}},
    {'isMainImage': False, 'order': 3, 'galleryCategory': None, 'image': None}]}}}}
PAGES = {
    'lebarth': f'<img src="/uploads/another_villa.jpg"><script id="__NEXT_DATA__" type="application/json">{json.dumps(LEBARTH)}</script>',
    'sibarth': f'<script type="application/json" id="__NUXT_DATA__">{json.dumps(SIBARTH)}</script>',
    'myvilla': '"image": [ "https://cdn2.myvillainstbarth.com/12/VILLA-X-POOL-&amp;-TERRACE_1.jpg?class=fullhd" ]'
               '<img src="https://cdn2.myvillainstbarth.com/12/VILLA-X-POOL-&amp;-TERRACE_1.jpg?class=hd">'
               '<img src="https://cdn2.myvillainstbarth.com/12/VILLA-X-CUISINE-D\'ÉTÉ_2.jpg?class=hd">'
               '<img src="https://cdn2.myvillainstbarth.com/99/ANOTHER-VILLA_1.jpg?class=rentals">',
    'elan': '"image":["https://media.elanvillarental.com/static/villas/x/1/conversions/A-gallery_preview.webp",'
            '"https://media.elanvillarental.com/static/villas/x/2/conversions/B-gallery_preview.webp"]'
            '<img src="https://media.elanvillarental.com/static/villas/other/9/conversions/C-preview.webp">',
    'corcoran': '<div data-image-src="/uploads/villa/pictures/3/3_Villa X_1.webp"></div><div data-image-src="/uploads/villa/pictures/3/2.webp"></div>'
                '<img src="https://www.corcoranstbarth.com/media/cache/villa_thumb/uploads/villa/pictures/4/1.webp">',
    'marlavillas': '<a data-fancybox="group" data-type="image" href= "https://static.marlavillas.com/icache/size/1340c767/themes/marla/images/catalog/product/x-pool.jpg">'
                   '<img src="https://static.marlavillas.com/icache/size/400c252/themes/marla/images/catalog/product/other.jpg">',
    'bucketlistvilla': '<a  href="https://www.booking.bucketlistvilla.com/vacation/fotos/2/ab/1.jpg"\n id="ft_0" data-size="1920x1080" data-index="0">'
                       '<img src="https://img.avantio.com/fotos/2/cd/big9.jpg">',
    'terredestbarth': '<meta property="og:image" content="https://terredestbarth.com/wp-content/uploads/2021/01/X-022.jpg" />\n'
                      '<meta property="og:image:width" content="1470" />\n<meta property="og:image:height" content="980" />',
}


class OwnGallery(unittest.TestCase):
    def names(self, host):
        return [p['url'].rsplit('/', 1)[-1] for p in photos_of(host, PAGES[host])]

    def test_sibarth_rooms_name_the_photos_and_give_their_size(self):
        self.assertEqual([(p['url'][-5:], p['label'], p['width'], p['height']) for p in photos_of('sibarth', PAGES['sibarth'])],
                         [('a.jpg', 'Terrace', 3000, 2000), ('b.jpg', None, 3000, 2000), ('c.jpg', 'Bedroom 1', 2000, 3000)])

    def test_le_barth_opens_with_its_slider_and_the_id_settles_repeated_order_numbers(self):
        self.assertEqual([(p['url'], p['label'], p['width'], p['cover']) for p in photos_of('lebarth', PAGES['lebarth'])],
                         [('https://backend.lebarthvillas.com/uploads/a.jpg', 'Outdoor', 3000, True), ('https://backend.lebarthvillas.com/uploads/b.jpg', None, 3000, True),
                          ('https://backend.lebarthvillas.com/uploads/c.jpg', 'Kitchen', 900, False), ('https://backend.lebarthvillas.com/uploads/d.jpg', None, 900, False)])
        self.assertNotIn('cover', photos_of('corcoran', PAGES['corcoran'])[0])

    def test_only_the_villas_own_pictures(self):
        self.assertEqual(self.names('myvilla'), ['VILLA-X-POOL-&-TERRACE_1.jpg', "VILLA-X-CUISINE-D'%C3%89T%C3%89_2.jpg"])
        self.assertEqual(self.names('elan'), ['A-gallery_preview.webp', 'B-gallery_preview.webp'])
        self.assertEqual(photos_of('corcoran', PAGES['corcoran'])[0]['url'], 'https://www.corcoranstbarth.com/uploads/villa/pictures/3/3_Villa%20X_1.webp')
        self.assertEqual(self.names('corcoran'), ['3_Villa%20X_1.webp', '2.webp'])
        self.assertEqual(self.names('marlavillas'), ['x-pool.jpg'])

    def test_sizes_written_on_the_page(self):
        for host, size in (('bucketlistvilla', (1920, 1080)), ('terredestbarth', (1470, 980))):
            self.assertEqual([(p['width'], p['height']) for p in photos_of(host, PAGES[host])], [size])

    def test_a_page_without_the_gallery_gives_nothing(self):
        for host in PAGES:
            self.assertEqual(photos_of(host, '<html><img src="logo.png"></html>'), [], host)


class Api:
    def __init__(self, urls):
        self.urls, self.landed, self.calls = urls, [], []

    def call(self, fn, p):
        self.calls.append(fn)
        if fn == 'island_fold_villa_photos':
            return dict(villas=1)
        if not p:
            return {'wanted': [dict(property_id=str(i), host=h, url=u) for i, (h, u) in enumerate(self.urls)]}
        self.landed += p['listings']
        return dict(listings=len(p['listings']), refused=[])


class Landing(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def store(self, host, url, page, day='2026-12-30', status='200'):
        folder = self.root / 'availability' / 'raw_cal' / day / host
        folder.mkdir(parents=True, exist_ok=True)
        with (folder / 'index.tsv').open('a') as f:
            f.write(f'2026-12-30T06:00:00\tGET\t{status}\t{len(page)}\t0\t{url}\n')
        (folder / (hashlib.sha1(f'GET {url}'.encode()).hexdigest()[:20] + '.html')).write_text(page)

    def land(self, api):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            land_photos(api, str(self.root), '2026-12-30')
        return out.getvalue()

    def test_lands_the_wanted_listings_of_the_day(self):
        self.store('marlavillas', 'https://fr.marlavillas.example/x.html', PAGES['marlavillas'])
        self.store('marlavillas', 'https://fr.marlavillas.example/not-wanted.html', PAGES['marlavillas'])
        self.store('elan', 'https://www.elan.example/gone/', PAGES['elan'], status='404')
        api = Api([('marlavillas', 'http://www.fr.marlavillas.example/x.html/'), ('elan', 'https://elan.example/gone'), ('sibarth', 'https://sibarth.example/unread')])
        self.assertIn('wanted=3 pages=1', self.land(api))
        self.assertEqual([(x['property_id'], len(x['photos'])) for x in api.landed], [('0', 1)])
        self.assertEqual(api.calls, ['island_land_listing_photos'] * 2 + ['island_fold_villa_photos'])

    def test_one_odd_page_does_not_stop_the_others(self):
        self.store('lebarth', 'https://lebarth.example/odd', '<script id="__NEXT_DATA__" type="application/json">{"props": {"pageProps": {}}}</script>')
        self.store('marlavillas', 'https://marla.example/1', PAGES['marlavillas'])
        api = Api([('lebarth', 'https://lebarth.example/odd'), ('marlavillas', 'https://marla.example/1')])
        with self.assertRaises(SystemExit) as stop:  # the only page of Le Barth has no photo, which is said after the rest landed
            self.land(api)
        self.assertIn('lebarth 1 of 1', str(stop.exception))
        self.assertEqual([x['property_id'] for x in api.landed], ['1'])

    def test_an_older_day_does_not_bring_back_its_photos(self):
        for url in ('https://marla.example/1', 'https://marla.example/2'):
            self.store('marlavillas', url, PAGES['marlavillas'])
        self.store('marlavillas', 'https://marla.example/1', PAGES['marlavillas'], '2026-12-31')
        api = Api([('marlavillas', 'https://marla.example/1'), ('marlavillas', 'https://marla.example/2')])
        self.assertIn('pages=1 read again later=1', self.land(api))
        self.assertEqual([x['property_id'] for x in api.landed], ['1'])  # only the listing that was not read again

    def test_a_day_without_pages_changes_nothing(self):
        api = Api([('elan', 'https://elan.example/x')])
        self.assertIn('pages=0', self.land(api))
        self.assertEqual(api.calls, ['island_land_listing_photos'])

    def test_a_changed_page_is_noticed_after_the_others_landed(self):
        self.store('marlavillas', 'https://a.example/1', PAGES['marlavillas'])
        for n in range(3):
            self.store('corcoran', f'https://b.example/{n}', '<html>a new layout</html>')
        api = Api([('marlavillas', 'https://a.example/1')] + [('corcoran', f'https://b.example/{n}') for n in range(3)])
        with self.assertRaisesRegex(SystemExit, 'corcoran 3 of 3'):
            self.land(api)
        self.assertEqual(len(api.landed), 1)


if __name__ == '__main__':
    unittest.main()
