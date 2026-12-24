# RouteVPN for iPhone and iPad

| Folder | What |
|---|---|
| `Core/` | Account, sign-in and connect logic in plain Swift, no UIKit or NetworkExtension |
| `CoreTests/` | Its tests: `swift test --package-path RouteVPN` |
| `App/` | The SwiftUI app: screens, Keychain, the VPN profile (`Platform/RouteTunnel.swift`), texts, icons |
| `scripts/` | `check-strings.py` (texts in both languages), `screenshots.sh` (demo mode in a simulator) |

The Xcode target `WireGuardiOS` (scheme `RouteVPN`) compiles `Core/` and `App/` together with the engine's configuration
parser; the tunnel itself is the extension target `WireGuardNetworkExtensioniOS`, taken from
amneziawg-apple. New files must be added to the target in Xcode. Go 1.27 is needed for the engine.

A build that runs on a phone needs the Team ID in `Sources/WireGuardApp/Config/Developer.xcconfig`,
the App IDs `com.rtlbd.ios` and `com.rtlbd.ios.network-extension` with the Network Extensions and
App Groups capabilities, and the group `group.com.rtlbd.ios`. Packet tunnels do not run in a
simulator: there, start the debug app with `-demo home` (see `App/Demo.swift`).

The flags are from [circle-flags](https://github.com/HatScripts/circle-flags) (MIT).
