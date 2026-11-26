# SubswapKit

Shared Swift 6 package providing Subswap schema v1 snapshot decoding, freshness calculation, and concentric quota ring SwiftUI views for iOS 17+ and macOS 14+.

- **Products**: `SubswapQuotaCore` (DTOs, codec, presentation & ordering) and `SubswapQuotaUI` (`SubswapQuotaBoardView`, `SubswapQuotaGrid`, `SubswapQuotaPlaceholderView`, `RingProviderCard`, `QuotaRingsView`).
- **Localization**: Simplified Chinese and English string catalogs (`Bundle.module`).

## Installation

Add `SubswapKit` via Swift Package Manager:

```swift
.package(url: "https://github.com/x0c/subswap-kit-swift.git", from: "0.1.0")
```

## Minimal Usage

```swift
import SubswapQuotaCore
import SubswapQuotaUI

let snapshot = try SnapshotCodec.decode(SubswapSnapshot.self, from: data)
SubswapQuotaBoardView(snapshot: snapshot, interaction: .readOnly)
```

For Chinese documentation, see [README.zh-CN.md](README.zh-CN.md).
