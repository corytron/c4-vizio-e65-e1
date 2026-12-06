## {version} "{codename}" (build {build})

{codename_note}

Released {date}.

Install every `.c4z` file of the release through Driver ▸ "Add or Update Driver or Agent…" in Composer Pro, updating every VIZIO SmartCast TV device in place; never delete and re-add one (that loses its pairing with the TV, its settings and every connection and programming line that names it). When the changes below say the driver's capabilities changed, reboot the controller from System Manager afterwards: on OS 3.x, Composer's "Restart Director?" does not load them.

### New in build {build}

{this_build}

### What you get

- **VIZIO SmartCast TV** driver: controls a VIZIO SmartCast TV over its local network API and follows what the TV does. What it does in detail, its properties, its actions and what it needs set on the TV are in the owner's manual on its Documentation tab.

The driver's Documentation tab ends with the full list of releases.

### Requirements

- A Control4 controller on OS 3.3.0 or newer, managed with Composer Pro; OS 4.x has not been tried.
- A VIZIO SmartCast TV on the controller's network, paired once with the PIN it shows; the Documentation tab lists the rest. The driver talks to the TV directly: no internet access and no VIZIO account are needed.

### Verify a download

```sh
sha256sum -c SHA256SUMS.txt
for f in *.c4z; do gh attestation verify "$f" --repo corytron/c4-vizio-smartcast --signer-workflow corytron/c4-vizio-smartcast/.github/workflows/release.yml; done
```

`gh` 2.102.0 or newer, in the folder that holds every file of the release. `manifest.json` names the build, the commit and each package's sha256.

### Earlier builds of {version}

{history}

Every release so far: [CHANGELOG.md](https://github.com/corytron/c4-vizio-smartcast/blob/main/CHANGELOG.md).

### License

Apache License 2.0 (LICENSE and NOTICE travel inside each `.c4z`). VIZIO and SmartCast are trademarks of VIZIO, Inc.; Control4, Composer and DriverWorks are trademarks of Snap One, LLC. This project is not affiliated with, endorsed by or supported by VIZIO or Snap One.
