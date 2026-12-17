# Twinie PWA and Owner sale alerts — setup

This feature is additive. The migration does not delete or reset `erp_state`, sales, stock, profiles, or Auth users.

## 1. Apply the database migration

From the repository root, with Supabase CLI linked to project `rnhkmbthminsyscaxtbr`:

```sh
supabase db push
```

This creates `owner_push_subscriptions` and updates `save_erp_state` so newly appended cashier sales are attributed to the authenticated cashier. Existing sale records are not rewritten.

## 2. Create VAPID keys

Generate a Web Push key pair locally:

```sh
npx web-push generate-vapid-keys
```

Keep the private key secret. Do not commit either key to GitHub.

## 3. Set Edge Function secrets and deploy

In Supabase Dashboard → Project Settings → Edge Functions → Secrets, add:

- `VAPID_PUBLIC_KEY`: generated public key
- `VAPID_PRIVATE_KEY`: generated private key

Then deploy:

```sh
supabase functions deploy notify-owner-sale
```

The function uses Supabase's built-in `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` environment values. Never expose the service-role key in browser code.

## 4. Enable alerts on the Owner's devices

After the app is deployed, sign in as Owner on each device, open Settings → Arifa za mauzo, and select **Washa arifa za mauzo kwenye kifaa hiki**. Allow browser notifications. Repeat on each device where the Owner wants to receive alerts.

The app must be installed/opened from the Home Screen on iOS/iPadOS (iOS 16.4 or newer) for Web Push. On desktop, use a browser that supports PWA installation and Web Push, such as Chrome or Edge. Firefox desktop does not expose the PWA install prompt; open the app in Chrome or Edge to install it.

## 5. Install Twinie

Once the site is deployed over HTTPS, tap/click the logo three times quickly. Supported browsers show their native install confirmation. On iPhone/iPad Safari, use Share → Add to Home Screen.

## Notification behavior

A notification is requested only after a cashier's sale has been successfully saved. The Edge Function verifies the caller is a Cashier and verifies the sale's `sellerId` against the authenticated user before sending a push to registered Owner devices. If push delivery is unavailable, the sale remains saved and the cashier sees a notice that the alert could not be sent.
