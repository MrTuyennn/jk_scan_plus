# jk_camera_scan_plus (workspace)

Melos workspace for the `jk_camera_scan_plus` federated Flutter plugin — live camera QR/barcode
scanning (CameraX+MLKit on Android, AVFoundation+Vision on iOS) plus gallery image decoding.

This is the monorepo root; it is not published. See
[`packages/jk_camera_scan_plus/README.md`](packages/jk_camera_scan_plus/README.md) for the
actual package documentation and usage instructions.

## Packages

| Package | Purpose |
|---|---|
| `jk_camera_scan_plus` | Public Dart API — the only package apps depend on. |
| `jk_camera_scan_plus_platform_interface` | Pigeon-generated contract + abstract platform interface. |
| `jk_camera_scan_plus_android` | Android implementation (Kotlin, CameraX + MLKit). |
| `jk_camera_scan_plus_ios` | iOS implementation (Swift, AVFoundation + Vision). |

See `PLAN.md` for the full architecture and design decisions.

## Development

This workspace uses [melos](https://melos.invertase.dev) and [fvm](https://fvm.app).

```sh
melos bootstrap
melos run analyze
melos run pigeon-gen
```
