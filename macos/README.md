# Native sources

The Swift sources, one folder per binary that uses them, so that the folder a file sits in says where it
runs. `scripts/build.sh` builds each binary from whole folders and `Package.swift` tests every folder, so a
new file needs no source list.

| Folder | Holds | Built into |
| --- | --- | --- |
| `Shared/` | Code the app, the helper and the command share: sockets and framing, the recovery policy, validation, the version | all three |
| `Helper/` | The root helper, its network layer, the transport sandbox profile `Transport.sb` and its entry point `HelperMain.swift` | `AutoKVPNHelper` |
| `App/` | The menu app: controller, sign-in, path checks, statistics, Activity, views, the icon `AppIcon.icns` and its entry point `MenuApp.swift` | `AutoKVPN` |
| `Client/` | The `auto-kvpn` command | `auto-kvpn` |
| `RenderViews/` | The developer tool that draws the app's views to PNG files for review (`scripts/render-views.sh`) | `RenderViews`, never installed |

A resource sits in the folder of the binary that ships it, and the build copies it from there.
[The building block view](../docs/architecture/05-building-block-view.md) explains how the parts work together.
