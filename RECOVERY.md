# Govee LAN Lights - Recovery & Deployment

## Identifiers

- Driver ID: `444f863c-959c-4bef-8ed3-e3dcb67e29cf`
- Channel ID: `9ad14999-5920-49e0-a3ee-38141d82f5d6`
- Hub ID: `1435dbde-0263-4972-ae15-a193c69ac9bd`
- GitHub remote: `https://github.com/Wajo357/govee-lan-bridge.git`

## Rebuild and Install

Run commands on the Pi. From the repository root:

```sh
~/luacheck-env/bin/luacheck ~/govee-lan-bridge/edge-driver/src/init.lua --globals st cosock socket json --no-max-line-length
smartthings edge:drivers:package ~/govee-lan-bridge/edge-driver
```

Capture the returned `version` and assign that version to the channel, then install on the hub:

```sh
smartthings edge:channels:assign 444f863c-959c-4bef-8ed3-e3dcb67e29cf <VERSION> --channel 9ad14999-5920-49e0-a3ee-38141d82f5d6
smartthings edge:drivers:install 444f863c-959c-4bef-8ed3-e3dcb67e29cf --channel 9ad14999-5920-49e0-a3ee-38141d82f5d6 --hub 1435dbde-0263-4972-ae15-a193c69ac9bd
```

## Recovery Notes

- Enable LAN Control in the Govee Home app for every supported light; no Raspberry Pi helper service is required.
- Keep the light and hub on the same LAN and reserve each light's DHCP address. Scan creates `Govee LAN Light 1` on the hub without multicast. Set its IP under **Static Light IP Override** in SmartThings device Settings.
- For additional lights, put comma-separated addresses in **Extra Light IPs** on any existing Govee device; the driver creates `govee-light-2`, `govee-light-3`, and so on.
- Commands and status requests go to device UDP port `4003` using an ephemeral hub port. Tested H70B1 firmware sends `devStatus` replies only to fixed port `4002`, which SmartThings Edge forbids binding; its Connection Status may stay Offline and external status changes may not sync. Commands still update the app optimistically.
- Existing devices move to `govee-rgbic-light-v2` during initialization; do not delete them just to update their profile.
- For model-specific Curtain Light and RGBIC effects, set **Custom Scene Payload JSON** or pass `rawJson` to `setScene`. Accepted raw command names are `scene` and `ptReal`.
- If commands do not reach a light, verify its IP override, DHCP reservation, LAN Control, and local UDP access.

## GitHub

The Pi does not have the `gh` CLI installed, so the public GitHub repository was not created. The local `origin` is preconfigured as `https://github.com/Wajo357/govee-lan-bridge.git`. After creating that repository and authenticating Git, push with:

```sh
git push -u origin main
```
