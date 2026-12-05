// VehicleWorkNowFixtures.swift — vehicle_work_now_read as the owner reads it on a car with a live lot (shape of
// migration 20261204201500). Used by the fixture backend and VehicleWorkNowTests.

enum VehicleWorkNowFixtures {
    static let owner = #"""
    {"vehicle_id":"20d21fb0-4651-4469-a0ba-e751309a1e54","as_of":"2026-12-04T20:30:00.123456+00:00","viewer_is_insider":true,
     "state":"live_listing",
     "listings":[{"event_id":"fade4a22-20a2-4cf8-822c-16ffb49966d1","platform":"bat","url":"https://bringatrailer.com/listing/1973-pontiac-firebird-26",
       "status":"active","high_bid":28000,"bid_count":5,"comment_count":50,"watcher_count":null,"view_count":null,
       "starts_at":null,"ends_at":"2026-12-07T19:44:00+00:00","as_of":"2026-12-04T19:57:33.063+00:00"}],
     "questions":{"auction_event_id":"20f5a874-7ab5-465d-80b3-8fdc5bbf8e0b","total":10,"answered":9,
       "open":[{"comment_id":"c4","bat_comment_id":4,"author":"pontvtt","posted_at":"2026-12-01T17:12:35+00:00",
         "question":"Concerned with fitment of fender's, hood, front-end panel and door gaps. Can you please explain?",
         "comment_url":"https://bringatrailer.com/listing/1973-pontiac-firebird-26#comment-4","topics":["body"],
         "confidence":"needs_owner","draft":null,"citations":[],"needs_owner":[],"gallery_photo_refs":[]}],
       "last_seller_reply_at":"2026-12-04T18:25:50+00:00","newest_comment_at":"2026-12-04T18:38:16+00:00","basis":"x"},
     "work_days":[{"session_id":"s1","date":"2026-12-04","start_time":"2026-12-04T15:00:00+00:00","end_time":"2026-12-04T18:11:00+00:00",
       "duration_minutes":191,"image_count":42,"title":null,"description":null,"session_type":"capture_derived","confirmed_at":null,
       "covers":["https://x.invalid/1.jpg","https://x.invalid/2.jpg","https://x.invalid/3.jpg","https://x.invalid/4.jpg"]}],
     "work_day_total":31,"work_orders":{"open":0,"total":0,"newest_update_at":null},
     "clocks":{"newest_capture_at":"2026-12-04T18:11:00+00:00","newest_work_day_derived_at":"2026-12-04T18:19:00+00:00"},
     "basis":{}}
    """#

}
