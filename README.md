# Govee LAN Lights for SmartThings Edge

A community SmartThings Edge driver for Govee Wi-Fi lights that support Govee LAN Control. Device creation and control run entirely on the SmartThings hub; no Raspberry Pi helper service or cloud service is used.

## Requirements

- A SmartThings hub running Edge drivers.
- Govee Wi-Fi lights with LAN Control support, on the same LAN/subnet as the hub.
- LAN Control enabled for each light in the Govee Home app. Open the device settings and enable **LAN Control**; the available menu path varies by model/app version.
- Local UDP traffic allowed between the hub and lights. Reserve each light's DHCP address or set its IP in SmartThings device Settings.

## Install

1. Enroll the hub in the SmartThings Edge channel `9ad14999-5920-49e0-a3ee-38141d82f5d6`.
2. Install driver `444f863c-959c-4bef-8ed3-e3dcb67e29cf` from the channel, or package and assign it using the recovery commands in [RECOVERY.md](RECOVERY.md).
3. In SmartThings, scan for nearby devices. The scan creates `Govee LAN Light 1` without relying on multicast discovery.
4. Open the device's Settings and enter its reserved address in **Static Light IP Override**. To add multiple bulbs, enter their reserved IPs as a comma-separated list in **Extra Light IPs** on any existing Govee device (for example, `192.168.68.70,192.168.68.71`). Saving the preference or scanning creates a numbered device for each unique IP.

## Controls

The `main` component exposes standard SmartThings `switch`, `switchLevel` (brightness 1-100%), `colorControl`, `colorTemperature` (2000K-9000K), and `refresh` capabilities. Scene codes and connection reachability are provided by `yellowdrum27443.goveeScene` and `yellowdrum27443.connectionStatus`.

The **Set Govee Scene / Effect** Routine action offers scene codes 1-10 and **Custom payload**. To use the custom choice, set **Custom Scene Payload JSON** in device preferences to a Govee LAN packet such as `{"msg":{"cmd":"ptReal","data":{"command":"scene","value":1}}}` or a `scene` command packet. The `setScene` capability command can also receive a `rawJson` argument. These raw payload options support model-specific Curtain Light and RGBIC effects.

Connection Status reports `Online (UDP Ready)` when a valid configured IPv4 address allows a UDP send to port 4003 to succeed. It reports `Offline (Set IP in Settings)` when the IP is missing/invalid or the send fails. This confirms the hub can send UDP, not that the bulb replied; H70B1 status replies go to fixed port 4002, which SmartThings Edge cannot bind, so external state may not sync.

## Sample SmartThings Routine Ideas

- **Evening Accent Scene:** At sunset, turn on `Govee Light`, set brightness to 35%, then run a Govee Scene / Effect code supported by your model.
- **Custom RGBIC or Curtain Effect:** When a motion sensor activates, run the **Custom payload** scene action after configuring the device's raw scene JSON preference.
- **LAN Reachability Alert:** If `Connection Status` changes to `Offline`, check power, Wi-Fi, LAN Control, and whether the model returns status to the hub's ephemeral port.
- **Bedtime Lighting:** At bedtime, set `Color Temperature` to 2700K and brightness to 15%, then turn the light off after a delay.
- **Away Lighting:** When SmartThings changes to Away, turn the Govee light off; turn it back on with a low brightness when the home becomes occupied.
- **Washer Finished Alert:** If `GE Washer  Clothing Inside` is `Yes` **AND** `GE Washer  Cycle Status` is `Finished`, run a Govee scene/effect or flash the Govee light to remind everyone to move the wet load.
- **Dryer Finished Alert:** If `GE Dryer  Clothing Inside` is `Yes` **AND** `GE Dryer  Cycle Status` is `Finished`, run a Govee scene/effect or flash the Govee light to remind everyone to unload the dry load.

## Development

The driver project is in `edge-driver/`. Custom capability definitions and presentations are kept in `capabilities/`. Run Luacheck before packaging; see [RECOVERY.md](RECOVERY.md) for commands and identifiers.
