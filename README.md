# StrattonKit

Conversion tracking for native iOS/macOS apps. Reports purchases, sign-ups, and
other funnel events to your Stratton pixel — offline-durable, batched, and
HMAC-signed.

## Install (Swift Package Manager)

In Xcode: **File → Add Package Dependencies…** → enter:

```text
https://github.com/Straton-Labs-LLC/stratton-ios-sdk
```

Pick the latest version, add **StrattonKit** to your app target.

## Setup

In your `AppDelegate` (or `App.init`):

```swift
import StrattonKit

Stratton.shared.configure(
    publicKey: "px_live_…",   // your iOS pixel's public key
    secret: "sk_live_…"       // the secret shown once when you created the pixel
)
```

Create the iOS pixel in the Stratton dashboard (**Tracking → Pixels → New**,
kind **iOS**). The `secret` is shown exactly once — store it in your build
config / secrets manager and pass it to `configure`.

## Track conversions

```swift
// On a successful purchase:
Stratton.shared.track(
    StrattonEventName.purchase,
    valueCents: 4995,
    currency: "USD",
    externalId: order.id          // your order id — used for dedupe
)

// Associate a stable user once they log in:
Stratton.shared.identify(externalId: "user_123")

// Any standard or custom event:
Stratton.shared.track(StrattonEventName.addToCart, valueCents: 1999, currency: "USD")
Stratton.shared.track("WatchedTrailer", metadata: ["video_id": "abc"])
```

Events are queued and uploaded in the background (batched ≤50), automatically
retried, and persisted across app launches if the device is offline.

## Attribution (linking an event to a video)

If your app is opened from a Stratton tracked link (`?_sl=<click_id>` in a deep
link), pass that id once so conversions attribute to the originating video:

```swift
Stratton.shared.track(StrattonEventName.purchase, valueCents: 4995, currency: "USD",
                      externalId: order.id, clickId: deepLinkClickId)
```

## Security model — read this

The `secret` you ship in the app is a **client token**, not a true server
secret. Anyone who extracts your app binary can read it. It provides request
**integrity** (events can't be tampered in transit), **rate-limiting**, and
**revocability** — not confidentiality.

- Use a **dedicated iOS pixel** per app (don't reuse a CAPI/server pixel's secret).
- If you suspect abuse, **rotate** the secret in the dashboard (old token stops
  working immediately) and ship an app update.
- For server-side events (your backend confirming a paid order), use the **CAPI**
  endpoint with a secret kept only on your server — never in the app.

## Requirements

iOS 15+ / macOS 12+. No third-party dependencies.
