# NinebotDebug iOS

九号车辆的 iOS 蓝牙诊断工具。当前工程版本为 1.0（Build 6），最低系统要求为 iOS 16.0。

## 构建

准备一台装有 Xcode 和 iOS SDK 的 Mac。仓库已包含 Xcode 工程，可以直接打开。

```sh
git clone https://github.com/huajiaoshu520/NinebotDebug-iOS.git
cd NinebotDebug-iOS
open NinebotDebugIOS.xcodeproj
```

- **模拟器**：选择 `NinebotDebugIOS` scheme 和一个 iPhone 模拟器，按 ⌘R。模拟器适合检查构建和界面，车辆蓝牙认证和刷写需要 iPhone 与实车。
- **iPhone**：在 `NinebotDebugIOS` target 的 **Signing & Capabilities** 中选择自己的 Team。如有签名冲突，换成自己的 Bundle Identifier。连接 iPhone，选择该设备作为运行目标，再按 ⌘R。
- **归档**：选择 **Any iOS Device (arm64)**，执行 **Product → Archive**，再在 Organizer 中按签名和分发方式导出。

也可以在仓库根目录通过命令行构建模拟器版本：

```sh
xcodebuild -project NinebotDebugIOS.xcodeproj \
  -scheme NinebotDebugIOS \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/NinebotDebugIOS-build \
  CODE_SIGNING_ALLOWED=NO build
```

## 固件资源

公开源码可以直接构建。Git 仓库未内置四份 DIS 固件。如果你已持有这四份文件，构建前将其放入仓库根目录的 `Firmware/`，保留以下文件名。Xcode 工程会将该目录一起打包。

- `MMAX2_110P_stock.bin`
- `MMAX2_110P_speed.bin`
- `MZMIX25_stock.bin`
- `MZMIX25_speed.bin`

固件校验按工程登记的 SHA-256 匹配车型和目标板。Build 6 的 MMAX2 110P 蓝牙认证已观察到失败或超时，实车刷写、恢复和自动重启仍待验证。
