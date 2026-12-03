# Glow Control
Independent native SwiftUI controller for owner-authorized Govee H7025 lights. Uses the official HTTPS developer API for device discovery, status, power, brightness and RGB. Static color presets, not animated Govee scenes. Internet access required.

## Build
The GitHub Actions workflow builds an unsigned IPA on macOS. Download GlowControl-IPA from the Actions run, extract GlowControl.ipa and sign/install using Sideloadly.

## Connect
Obtain an owner-authorized Govee API key using https://developer.govee.com/reference/apply-you-govee-api-key . API keys may have account-wide permissions. Enter the key in the app, never in the repository. Select the H7025 returned by the API. Key is kept only in memory. Refresh device state to verify commands. No LAN scanning or bypassing pairing.

iOS compilation and physical-device testing are separate checks. No credentials included.
