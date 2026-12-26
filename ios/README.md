# Photo Optimizer for iOS

Native SwiftUI app (iOS 17+, iPhone and iPad, English and German). It has no dependencies and works offline.

1. Choose the target app and, if you like, a format.
2. Pick photos. They are optimized right away.
3. Save all of them or share them.

Tap a photo to compare it with the original, rotate it or move the crop. The app also adds an **Optimize Photos**
action to Shortcuts, so photos can be optimized without opening the app.

## Formats

**Auto** keeps the aspect ratio and only crops if the target app does not support it. Photos are never enlarged.

| App | Largest size | Byte limit used | Formats besides Auto |
|---|---|---|---|
| Instagram | 1440 px wide | 8 MB | 4:5, 3:4, 1:1, 4:3, 3:2, 16:9, 1.91:1, Story |
| Threads | 1440 px wide | 8 MB | 4:5, 3:4, 1:1, 4:3, 16:9 |
| Facebook | 2048 px | 4 MB | 4:5, 1:1, 1.91:1, Story |
| X | 4096 px | 5 MB and 1 byte per pixel | 16:9, 1:1, 3:4 |
| TikTok | 1080 × 1920 | 20 MB | 9:16, 3:4, 1:1 |
| LinkedIn | 2048 px wide | 5 MB | 4:5, 1:1, 1.91:1 |
| Pinterest | 2000 px wide | 20 MB | 2:3, 1:1 |
| Snapchat | 1080 × 1920 | 5 MB | 9:16 |
| WhatsApp | 4096 px | 16 MB | 9:16 |
| Bluesky | 4000 px | 2 MB | 16:9, 1:1, 4:5 |
| Original size | unchanged | none | – |

- Published by the platform: [Instagram](https://developers.facebook.com/documentation/instagram-platform/instagram-graph-api/reference/ig-user/media)
  and [Threads](https://developers.facebook.com/documentation/threads/posts) width and bytes,
  [TikTok](https://developers.tiktok.com/docs/en/content-posting-api-media-transfer-guide),
  [LinkedIn](https://www.linkedin.com/help/linkedin/answer/a527229) bytes and ratio,
  [Pinterest](https://help.pinterest.com/en/article/review-pin-specs) bytes and ratio.
- X described in 2019 when its website [keeps a JPEG as uploaded](https://devcommunity.x.com/t/upcoming-changes-to-png-image-support/118695).
- Bluesky: [press report, April 2026](https://techcrunch.com/2026/04/23/bluesky-now-supports-better-quality-photos/).
- Best practice without a published limit: Facebook, Snapchat, WhatsApp, the pixel widths for LinkedIn and Pinterest,
  and Instagram 3:4 (offered in the app; the API documentation still lists 4:5 as the tallest ratio).

## How quality is kept

- One Lanczos resize in linear light, straight from the original to the final size.
- sRGB JPEG at the highest quality that fits the limit. If quality 70 % is still too large, the size is reduced instead.
- The finished file is saved as it is, without a second compression.

Except for X on the web, platforms compress every upload again. Matching their size avoids a second resize, but the last
compression step cannot be prevented by any app. In Instagram, also turn on "Upload at highest quality".

## Build

Open `PhotoOptimizer.xcodeproj` in Xcode 16 or later. For an unsigned IPA run:

```bash
./build-ipa.sh
```

The iOS workflow in GitHub Actions runs the tests and uploads the same IPA as an artifact.

## TestFlight

The TestFlight workflow archives, signs and uploads the app. It needs an app in App Store Connect with the bundle ID
`io.github.mozorianer.photooptimizer` and these repository secrets (Settings → Secrets and variables → Actions):

| Secret | Value |
|---|---|
| `APPLE_TEAM_ID` | Team ID from the membership page of the developer account |
| `ASC_KEY_ID` | Key ID of an App Store Connect team API key with the Admin role |
| `ASC_ISSUER_ID` | Issuer ID shown above the list of keys |
| `ASC_KEY_P8` | Full text of the downloaded `.p8` file |

Changing `ios/Config/testflight-release.txt` starts an upload.
