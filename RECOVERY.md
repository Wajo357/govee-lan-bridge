# Recovery & Maintenance Guide — `govee-lan-bridge`

## Key Identifiers
- **GitHub Repository:** `https://github.com`
- **SmartThings Channel:** `Wajo357 LAN Edge Drivers` (`9ad14999-5920-49e0-a3ee-38141d82f5d6`)
- **Edge Driver Name / ID:** `Govee LAN Lights` (`444f863c-959c-4bef-8ed3-e3dcb67e29cf`)
- **SmartThings Hub ID:** `1435dbde-0263-4972-ae15-a193c69ac9bd`
- **Pi Relay Ports:**
  - `UDP 4001` (outbound Govee multicast scan)
  - `UDP 4002` (inbound Govee scan & `devStatus` listener)
  - `UDP 4003` (outbound Govee unicast commands & status queries)
  - `TCP 5056` (HTTP JSON API `/api/devices` & `/api/scan` for SmartThings Hub)
  - `UDP 5057` (auto-discovery beacon `GOVEE_RELAY_DISCOVER` -> `GOVEE_RELAY_HERE`)

## Service Management on Raspberry Pi
```bash
sudo systemctl status govee-relay.service
sudo systemctl restart govee-relay.service
sudo journalctl -u govee-relay.service -f
```

## Lint, Package & Deploy Updated Edge Driver
```bash
~/luacheck-env/bin/luacheck ~/govee-lan-bridge/edge-driver/src/init.lua --globals st cosock socket json http ltn12 --no-max-line-length
cd ~/govee-lan-bridge/edge-driver
VER=\$(smartthings edge:drivers:package . -j | python3 -c "import sys,json; print(json.load(sys.stdin)['version'])")
smartthings edge:channels:assign 444f863c-959c-4bef-8ed3-e3dcb67e29cf \$VER --channel 9ad14999-5920-49e0-a3ee-38141d82f5d6
smartthings edge:drivers:install 444f863c-959c-4bef-8ed3-e3dcb67e29cf --channel 9ad14999-5920-49e0-a3ee-38141d82f5d6 --hub 1435dbde-0263-4972-ae15-a193c69ac9bd
```
