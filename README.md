# Govee LAN Lights for SmartThings Edge

A community SmartThings Edge driver for Govee Wi-Fi lights that support Govee LAN Control. Device discovery and control use local UDP; cloud services are not used by the driver.

## Requirements

- A SmartThings hub running Edge drivers.
- Govee Wi-Fi lights with LAN Control support, on the same LAN/subnet as the hub.
- LAN Control enabled for each light in the Govee Home app. Open the device settings and enable **LAN Control**; the available menu path varies by model/app version.
- UDP multicast and local UDP traffic allowed between the hub and lights.

## Install

1. Enroll the hub in the SmartThings Edge channel `9ad14999-5920-49e0-a3ee-38141d82f5d6`.
2. Install driver `444f863c-959c-4bef-8ed3-e3dcb67e29cf` from the channel, or package and assign it using the recovery commands in [RECOVERY.md](RECOVERY.md).
3. In SmartThings, scan for nearby devices. Discovered device names use `Govee <SKU>`; the profile main component is labeled `Govee Light`.
4. If multicast discovery fails, enter the light's address in **Static Light IP Override** in device preferences.

## Controls

The `main` component exposes standard SmartThings `switch`, `switchLevel` (brightness 1-100%), `colorControl`, `colorTemperature` (2000K-9000K), and `refresh` capabilities. Scene codes and connection reachability are provided by `yellowdrum27443.goveeScene` and `yellowdrum27443.connectionStatus`.

The **Set Govee Scene / Effect** Routine action offers scene codes 1-10 and **Custom payload**. To use the custom choice, set **Custom Scene Payload JSON** in device preferences to a Govee LAN packet such as `{"msg":{"cmd":"ptReal","data":{"command":"scene","value":1}}}` or a `scene` command packet. The `setScene` capability command can also receive a `rawJson` argument. These raw payload options support model-specific Curtain Light and RGBIC effects.

The driver sends `devStatus` to the light on UDP port 4003 and listens for replies on local UDP port 4002. Connection Status is `Online` when a valid response arrives, otherwise `Offline`. Status is polled on initialization, refresh, after commands, and every 30 seconds.

## Sample SmartThings Routine Ideas

- **Evening Accent Scene:** At sunset, turn on `Govee Light`, set brightness to 35%, then run a Govee Scene / Effect code supported by your model.
- **Custom RGBIC or Curtain Effect:** When a motion sensor activates, run the **Custom payload** scene action after configuring the device's raw scene JSON preference.
- **LAN Reachability Alert:** If `Connection Status` changes to `Offline`, send a phone notification to check power, Wi-Fi, or LAN Control.
- **Bedtime Lighting:** At bedtime, set `Color Temperature` to 2700K and brightness to 15%, then turn the light off after a delay.
- **Away Lighting:** When SmartThings changes to Away, turn the Govee light off; turn it back on with a low brightness when the home becomes occupied.

## Development

The driver project is in `edge-driver/`. Custom capability definitions and presentations are kept in `capabilities/`. Run Luacheck before packaging; see [RECOVERY.md](RECOVERY.md) for commands and identifiers.
