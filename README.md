# Govee LAN Lights — Local SmartThings Edge Driver & Zero-Config Relay

Control your Wi-Fi **Govee Lights** (Curtain Lights `H70B1`, RGBIC Strips, Glide, Bulbs, and Floor Lamps with **LAN Control** enabled) **100% locally** inside Samsung SmartThings—with **zero cloud polling delays**, **automatic device discovery**, **two-way Govee app sync**, and **hub-native alert effects**.

---

## Features
- **Full Local Lighting Controls:**
  - **On / Off** (`switch`)
  - **Brightness Dimmer** (`switchLevel`, 1–100% with optional smooth fade transitions up to 10s)
  - **RGB Color Wheel** (`colorControl`)
  - **Color Temperature** (`colorTemperature`, 2000K–9000K)
  - **Connection Status** (`Online (Pi Relay Sync)` or `Online (UDP Ready)`)
- **Hub-Native Visual Alert Effects & Custom Scenes (`goveeScene`):**
  - `flash_green` — Pulses bright green 5 times and automatically restores previous color/brightness (ideal for laundry or doorbell alerts).
  - `flash_red_blue` — Alternates red/blue 8 times and restores previous state.
  - `color_cycle` — Smooth continuous rainbow hue cycle until stopped or changed.
  - `custom` — Sends raw Govee `ptReal` or `scene` JSON payloads (configured in device Settings) for native Curtain Light (`H70B1`) and RGBIC animations.
- **Two Flexible Modes (Zero-Config Pi Relay OR Hub-Only):**
  - **Mode A — Zero-Config Raspberry Pi UDP Relay (Recommended):** Runs a lightweight (~8 MB RAM) Python 3 script (`govee_relay.py`, standard library only—no `pip` packages needed) that listens on UDP port `4002` and broadcasts a discovery beacon on UDP port `5057`. Tapping **Scan for nearby devices** in SmartThings automatically discovers every Govee light on your LAN with its real SKU name and syncs changes made in the Govee Home app back into SmartThings every 10 seconds.
  - **Mode B — Pure SmartThings Hub-Only (No Raspberry Pi Needed):** Works standalone on your SmartThings Hub over direct unicast UDP port `4003` by entering your light's static IP in **Settings** (or comma-separated IPs in **Extra Govee Light IPs**).

---

## Prerequisites
1. **Govee Wi-Fi Light(s) with LAN Control:**
   - Open the **Govee Home** app on your phone → select each Wi-Fi light → tap **Settings (`⚙`)** → toggle **LAN Control** to **ON**.
2. **SmartThings Hub (v2, v3, Aeotec, or Station)** on the same local subnet as your Govee lights.
3. **Optional Always-On Linux Host / Raspberry Pi** (any Python 3.7+ machine) if you want zero-config auto-discovery and two-way Govee app status sync.

---

## Quick Setup

### Step 1: Enroll Your Hub in the SmartThings Edge Channel
1. Open the **[Wajo357 LAN Edge Drivers Channel Invite](https://smartthings.com)** (or install **`Govee LAN Lights`** from the `Wajo357 LAN Edge Drivers` channel).
2. Click **Enroll**, select your SmartThings Hub, click **Available Drivers**, and click **Install** next to **Govee LAN Lights**.

### Step 2A: Zero-Config Pi Relay Setup (Recommended — Auto-Discovery + Two-Way Sync)
Run these three commands on your Raspberry Pi or Linux server:
```bash
git clone https://github.com
cd govee-lan-bridge
./install.sh
```
Then open the **SmartThings app** → tap **`+`** → **Add device** → **Scan for nearby devices**. Your SmartThings Hub automatically finds your Pi over UDP port `5057` and adds all Govee lights (`Govee H70B1`, etc.) with two-way sync already active!

### Step 2B: Hub-Only Setup (Without a Raspberry Pi)
1. Open the **SmartThings app** → tap **`+`** → **Add device** → **Scan for nearby devices** to create `Govee LAN Light 1`.
2. Open **Govee LAN Light 1** → tap **three dots (`⋮`) → Settings** → enter your light's local IP address under **Static Light IP Override** (and any additional light IPs separated by commas under **Extra Govee Light IPs**, then scan once more to create them).

---

## Sample SmartThings Routines

1. **Laundry Finished Visual Alert (Pairs with GE Washer / Dryer Bridge):**
   - **If:** `GE Washer` (or `GE Dryer`) `Cycle Status` = `Finished` **AND** `Clothing Inside` = `Yes`
   - **Then:** `Govee H70B1` → **Scene** → `flash_green` (pulses green 5 times and automatically restores your previous light state).
2. **Gentle Morning Sunrise Wake-Up:**
   - **Settings:** Set **Brightness Fade Duration** to `10` seconds on your bedroom/hallway Govee light.
   - **If:** Time is `7:00 AM` (Weekdays)
   - **Then:** Turn **ON** `Govee Light`, set **Color Temperature** to `2200K` (Warm White), and set **Dimmer** to `80%`.
3. **Evening Accent Lighting at Sunset:**
   - **If:** Sunset
   - **Then:** Turn **ON** `Govee H70B1`, set **Color** to `Warm Amber` or **Scene** to `color_cycle`, and set **Dimmer** to `60%`.
4. **All Lights Off at Bedtime / Away Mode:**
   - **If:** Location Mode changes to `Night` or `Away`
   - **Then:** Turn **OFF** all Govee Lights.

---

## Troubleshooting
- **Light not discovered during Scan:** Confirm **LAN Control** is toggled **ON** in the Govee Home app for that specific device, and check `curl -s localhost:5056/api/scan` on your Pi to verify the light responds to UDP `4001`/`4002` multicast on your router.
- **Changes made in the Govee app don't sync back to SmartThings:** Govee firmware sends `devStatus` replies exclusively to UDP port `4002` (which SmartThings' Edge sandbox blocks). Make sure `govee-relay.service` is running on your Pi (`sudo systemctl status govee-relay.service`) so **Connection Status** shows `Online (Pi Relay Sync)`.


## Govee Scenes & Custom DIY Animations (Optional)
1. Open **`http://raspberrypi.local:5056`** (or the exact `Relay: <IP>:5056` address shown on your light's **Connection Status** tile in SmartThings) in any phone or computer browser.
2. *(Optional)* Paste your free Govee API key (from **Govee Home app -> Profile -> Settings -> Apply for API Key**) at the top of that page—it is saved locally on your Pi (`govee_secrets.json`) and never uploaded anywhere.
3. Search all of your built-in Govee Scenes and custom DIY animations, click **Copy** next to any name, and paste it into SmartThings **Settings -> Custom Scene / DIY 1–5** to trigger it from the **Scene / Effect** dropdown or any SmartThings Routine.
