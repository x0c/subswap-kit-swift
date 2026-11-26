# SubswapKit

适用于 iOS 17+ 与 macOS 14+ 的共享 Swift 6 组件包，提供 Subswap schema v1 配额快照解码、新鲜度计算以及同心圆环额度展示组件。

- **产物**：`SubswapQuotaCore`（数据模型、编解码、展示排序与新鲜度计算）与 `SubswapQuotaUI`（`SubswapQuotaBoardView`、`SubswapQuotaGrid`、`SubswapQuotaPlaceholderView`、`RingProviderCard`、`QuotaRingsView`）。
- **本地化**：内置英文与简体中文词表（`Bundle.module`）。

## 安装

通过 Swift Package Manager 添加依赖：

```swift
.package(url: "https://github.com/x0c/subswap-kit-swift.git", from: "0.1.0")
```

## 最简用法

```swift
import SubswapQuotaCore
import SubswapQuotaUI

let snapshot = try SnapshotCodec.decode(SubswapSnapshot.self, from: data)
SubswapQuotaBoardView(snapshot: snapshot, interaction: .readOnly)
```
