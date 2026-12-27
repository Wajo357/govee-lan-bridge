# Recovery & Maintenance Guide — `govee-lan-bridge`

## Key Identifiers
- **GitHub Repository:** `https://github.com/Wajo357/govee-lan-bridge`
- **SmartThings Channel:** `Wajo357 LAN Edge Drivers` (`9ad14999-5920-49e0-a3ee-38141d82f5d6`)
- **Edge Driver Name / ID:** `Govee LAN Lights` (`444f863c-959c-4bef-8ed3-e3dcb67e29cf`)
- **Local Secrets File (Git-Ignored):** `~/govee-lan-bridge/govee_secrets.json` (`chmod 600`)
- **Network Ports:**
  - `UDP 4001` (outbound Govee multicast scan)
  - `UDP 4002` (inbound Govee scan & `devStatus` listener)
  - `UDP 4003` (outbound Govee unicast commands)
  - `TCP 5056` (Web Scene Browser UI + JSON API `/api/devices`, `/api/scan`, `/api/scenes`, `/api/scene`)
  - `UDP 5057` (auto-discovery beacon `GOVEE_RELAY_DISCOVER` -> `GOVEE_RELAY_HERE`)

## Service Management on Raspberry Pi
```bash
sudo systemctl status govee-relay.service
sudo systemctl restart govee-relay.service
sudo journalctl -u govee-relay.service -f
```
