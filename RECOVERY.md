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

- Enable LAN Control in the Govee Home app for every supported light.
- Keep the light and hub on the same LAN. Allow UDP multicast to `239.255.255.250:4001`; the driver receives discovery and status replies on local UDP port `4002` and sends commands/status requests to device UDP port `4003`.
- If multicast stops finding a device, set **Static Light IP Override** in its preferences.
- Existing devices move to `govee-rgbic-light-v2` during initialization; do not delete them just to update their profile.
- For model-specific Curtain Light and RGBIC effects, set **Custom Scene Payload JSON** or pass `rawJson` to `setScene`. Accepted raw command names are `scene` and `ptReal`.
- Connection Status goes Offline if the status packet is not answered; verify light power, LAN Control, IP override, and firewall rules.

## GitHub

The Pi does not have the `gh` CLI installed, so the public GitHub repository was not created. The local `origin` is preconfigured as `https://github.com/Wajo357/govee-lan-bridge.git`. After creating that repository and authenticating Git, push with:

```sh
git push -u origin main
```
