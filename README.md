# Glow Control

Native SwiftUI control for owner-authorized Govee H7025 outdoor lights. The app talks directly to the light over local Wi-Fi using Govee’s documented UDP protocol. No Govee API key is required.

## Connect from iPhone

1. Switch on **LAN Control** for the H7025 in Govee Home. Connect the iPhone to the same local network as the light.
2. Install the unsigned **GlowControl.ipa** from the macOS build with Sideloadly. Open Glow Control and confirm you have permission to control the light.
3. For a standard Sideloadly installation, enter the light’s IPv4 address from your router’s connected-device list and choose **Connect by IP**. Grant iOS **Local Network** access when asked. With an Apple-approved multicast provisioning profile, use **Find nearby H7025 lights** and choose your device.

Connection is saved after a status reply. Glow Control polls while open and retries automatically. A device selected through multicast discovery can be rediscovered by its advertised ID after an address change, provided multicast is available. If you connect manually and DHCP changes the light’s address, reconnect using its new address. A DHCP reservation prevents that extra step. When controls time out, check LAN Control, app permission under **Settings → Privacy & Security → Local Network**, and whether the network isolates clients.

## First test

1. On the Windows PC, run `scripts/Test-GlowControlLAN.ps1`. The last two lines show the address for **Connect by IP** and the light's current power and brightness.
2. Open Glow Control, switch on **I have permission to control this light**, enter that address and tap **Connect by IP**. Tap **Allow** when iOS asks for Local Network access; the app keeps trying until you do.
3. The header shows power and brightness from the light, for example `Off · Brightness 100%`.
4. Tap **Blue** under **Quick colors**. If the string is off, Glow Control turns it on first, then sets blue, and the header follows the light's own status reply.

The brightness slider applies when you let go and otherwise follows the light's live brightness.

## App layout

- **Home**: a tile for the light with live status and a power button, plus **Add device**.
- **Device page**: big power button, a live drawing of the string, and four tabs:
  - **Color**: color wheel, quick colors and a brightness bar.
  - **White**: warm-to-cool white (2200–6500 K) with presets.
  - **Scenes**: still scenes (Sunset, Ocean, Reading…) and animated ones (Aurora, Rainbow, Festive, Party, Campfire) that run while the app is open.
  - **More**: off timer, favorites, device info and rename.
- **Scenes** (device page tab): featured scenes with smooth fades, plus **Make your own**: pick up to eight colors, fade or jump, speed and random order, try it live and save it.
- **Music** (device page tab): the lights react to sound from the iPhone microphone in Pulse, Beat, Spectrum or Party mode. Sound is analysed on the phone only.
- **Home**: quick scene shortcuts and a glow in the light's current color.
- **Wand** (device page tab): hold the circle and tilt the iPhone to paint colors and brightness live; shake for a random color or a flash burst.
- **App lock**: on first launch, choose a 4-digit passcode; Face ID then unlocks the app automatically each time it opens. Change it, lock now, or turn it off under **Me → App lock**. The passcode is kept in the iPhone's Keychain, never in the code; deleting and reinstalling the app resets it.
- **Clap control** (Home): two claps switch the lights, three pick a random color, while the app is open. Practice mode shows what it hears without changing the lights. `Tests/main.swift` checks the detector on generated claps, talking, music and other sounds during each build.
- **Siri & sunset** (Me tab): voice commands in English and Dutch, and Shortcuts actions for power, scenes, favorites, color and brightness. An automation can use them to turn the lights on at sunset. They run without opening the app, so the app passcode does not apply to them, and only still scenes are available.
- **Me**: connection help and the app version.

Glow Control is an independent app. It is not made by or affiliated with Govee.

## Features and limits

- Status, whole-string power, brightness, RGB and white color temperature (`colorwc` with `colorTemInKelvin`) use the official LAN commands. Command feedback compares a subsequent status reply with the requested setting. UDP itself provides no acknowledgement.
- Favorites save RGB and brightness on the iPhone. Animated scenes send successive whole-string RGB commands. The off timer and animated scenes run while Glow Control is open and are cleared when the app goes to the background.
- Govee documents Bluetooth and Matter support for the H7025. Adding it to Apple Home needs a home hub (Apple TV or HomePod) and is done in Apple’s Home app; a sideloaded build has no HomeKit entitlement, so Glow Control does not start Matter pairing itself. Govee does not document a public H7025 Bluetooth control protocol in its LAN guide, so the app does not send proprietary Bluetooth commands.
- The documented LAN commands cover the whole string. Use Govee Home for per-bulb controls and native scenes.
- Physical H7025 and iPhone installation testing requires access to the owner’s local network and setup code.

## Check the connection on Windows

Run `scripts/Test-GlowControlLAN.ps1` from PowerShell on the same Wi-Fi. It discovers H7025 devices and reads status without changing the lights. If automatic adapter selection fails, pass `-LocalIP <PC Wi-Fi IPv4>`. If multicast is blocked, add `-DeviceIP <light IPv4>` to query the authorized address directly.

## Build and provisioning

GitHub Actions generates an unsigned IPA on macOS. Download **GlowControl-IPA**, extract **GlowControl.ipa**, and supply that file to Sideloadly.

The IPA works with the documented unicast transport after iOS Local Network permission is granted. Multicast additionally needs an Apple-approved `com.apple.developer.networking.multicast` entitlement in both code signing and the matching provisioning profile. To build for a profile that grants it, set `CODE_SIGN_ENTITLEMENTS=Config/Multicast.entitlements` for the target during an Xcode signing build. The unsigned IPA workflow leaves this entitlement out so the app can be signed with a standard sideloading profile.

[Govee LAN API](https://app-h5.govee.com/user-manual/wlan-guide) · [Apple local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) · [Govee H7025 specifications](https://us.govee.com/products/govee-outdoor-clear-bulb-string-lights)
