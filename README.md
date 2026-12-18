# Zuri v25 (sign-in, shared marketplace, admin)

Static web app plus Supabase. Same setup style as GearLink.

## Files (upload all of them to the repository root, no folders)
index.html, config.js, sw.js, manifest.webmanifest, icon-192.png, icon-512.png, apple-touch-icon.png, logo.jpg, supabase_zuri.sql, README.md

## Setup, in this order
1. **Database.** Supabase dashboard > SQL Editor > New query. Paste all of `supabase_zuri.sql` and press Run. It only adds tables and functions that start with `zuri_`, so GearLink is not touched. It is safe to run twice.
2. **Allow the site address.** Supabase > Authentication > URL Configuration. Add `https://zuri-fleet.github.io/Zuri/` to Redirect URLs (keep GearLink's address there too). Google sign-in is already switched on in that project.
3. **Admin.** Zuri uses GearLink's admin check (`is_admin()`). If you are already GearLink admin you are Zuri admin. Otherwise run the last commented line in the SQL file with your email.
4. **Your WhatsApp number.** Open `config.js` and fill `wa:""` (for example `"256700000000"`).
5. **GitHub.** Upload the files to the repository, then Settings > Pages > Deploy from a branch > main > / (root).

## What each person can do
- Visitors: browse vehicles, see ratings, plans and badges.
- Signed in: book, list and edit vehicles, block dates, rate trips, request a plan, download quote and voucher PDFs (Gold and Platinum vehicles).
- Admin (Profile > Open admin dashboard): confirm paid plans, verify or remove vehicles, see members and bookings, and see totals.

## Rules the database enforces
Prices and dates are checked on the server. Nobody can double book a vehicle, confirm a booking that is not theirs, rate twice, or mark their own vehicle Verified. Bookings and phone numbers are visible only to the renter, the owner and admins.

## Not included
Real payments (needs a licensed provider) and WhatsApp sending without a tap (needs the WhatsApp Business API).
