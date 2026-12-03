# Glow Control 1.1 — local Wi-Fi
Native iPhone controller for owner-authorized Govee H7025 lights. Uses the official LAN API and direct Wi-Fi UDP, with no cloud or API key. The previous cloud implementation remains in source but is not the active interface.

## Setup
Have the owner enable LAN Control for the H7025 in Govee Home and supply its local IPv4 address. Connect the phone to the same Wi-Fi network. Enter the address and grant iOS Local Network permission. Test power, brightness and color. The app does not discover devices automatically and UDP send completion is not a device acknowledgement. No live state or animated scenes in this version. Use only the address of the authorized device.

## Build
GitHub Actions generates an unsigned IPA on macOS. Download GlowControl-IPA from the run, extract GlowControl.ipa and sign/install with Sideloadly.

Protocol documentation: https://app-h5.govee.com/user-manual/wlan-guide
