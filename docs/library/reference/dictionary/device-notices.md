# Notices on a phone

Migration `20261230121500_device_notices.sql`, contract `supabase/sql/test_device_notices.sql`, sender `supabase/functions/device-notices`.

| Term | Grain | Meaning |
|---|---|---|
| `device_notice_phones` | one phone that said yes | The app (`ag.nuke.capture` or `ag.nuke.lofficiel`), the account or the guest's own id, and Apple's push token once it has one. Nobody can read it. `gone_at` is when Apple said the token is gone. |
| `device_notices` | one event on one phone | What a lock screen may show: a title and a subject, never the message. Written by triggers on `concierge_messages`, `concierge_inquiries.status` and `user_notifications`. Kept 30 days. |
| `device_notices.id` | one notice | Its name in both layers: Apple's `apns-collapse-id`, and the identifier the app uses when it posts the notice itself. That is why a notice is shown once. |
| `outcome` | one notice | Empty while it waits. `sent`: Apple took it. `fetched`: the phone took it. `refused`: Apple never will, and the phone still may. `replaced`: a newer notice about the same thing came before either took it. |
| Layer A | — | The sender pushes through Apple. It needs the secrets `APNS_KEY_P8` and `APNS_KEY_ID`. |
| Layer B | — | The phone asks `device_notice_fetch` in iOS background refresh and posts the notice itself. iOS chooses when, so it can be hours late. |
| A day old | — | After 24 hours a notice leaves by neither layer. |
