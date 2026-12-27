# Govee LAN Lights — SmartThings Edge Driver & Zero-Config Relay

Control Wi-Fi **Govee Lights** (Curtain Lights `H70B1`, RGBIC Strips, Glide, Floor Lamps, and Wi-Fi Bulbs with **LAN Control** enabled) inside Samsung SmartThings with **local LAN speed**, **automatic device discovery**, **two-way Govee Home app sync**, **hub-native alert flash effects**, and **full Govee Scene & DIY animation support**.

---

- **Automatic Offline/Online Health Sync:** Marks lights **Offline** in SmartThings after 3 missed checks if unplugged or switched off at the wall, and restores **Online** immediately when powered back on.

## Three Flexible Operating Modes
Your device's **Connection Status** tile in SmartThings automatically shows which mode is active:

1. **`Basic LAN (1-Way)` — Pure SmartThings Hub-Only (No Raspberry Pi Needed):**
   - Runs 100% locally on your SmartThings Hub over direct unicast UDP port `4003`.
   - Supports **On/Off**, **Brightness Dimmer** (with optional smooth fade transitions up to 10s), **RGB Color Wheel**, **Color Temperature** (2000K–9000K), and **Hub-Native Alert Flash Effects** (`flash_green`, `flash_red_blue`, `color_cycle`).
   - Enter your light's local IPv4 under **`[Basic LAN] Static Light IP`** (and comma-separated IPs under **`[Basic LAN] Extra Light IPs`**) in device Settings.

2. **`2-Way Pi Sync (<IP>:5056)` — Zero-Config Raspberry Pi / Linux Relay:**
   - Runs a lightweight (~12 MB RAM, Python 3 standard library only—no `pip` packages required) relay (`govee_relay.py`) that listens on UDP port `4002` and answers SmartThings Hub discovery broadcasts on UDP port `5057`.
   - Automatically discovers all LAN-enabled Govee lights on your network with real SKU names and syncs changes made in the Govee Home app (or physical remotes) back into SmartThings every 5 seconds.

3. **`Full API + Scenes (<IP>:5056)` — Built-In Scenes & Custom DIY Animations:**
   - Adds an optional free Govee Developer API key (saved locally on your Pi in `govee_secrets.json` via the built-in web browser UI at `http://<Relay-IP>:5056`).
   - Unlocks all built-in Govee dynamic scenes (like `Sunset`, `Sunrise`, `Rainbow Swirl`, `Moonlight`) plus **5 customizable DIY / Scene slots** (`Custom Scene / DIY 1–5`) triggerable directly from the SmartThings device screen or inside **SmartThings Routines**.

---

## Prerequisites
1. **Govee Wi-Fi Light(s) with LAN Control:**
   - Open the **Govee Home** app → select each Wi-Fi light → tap **Settings (`⚙`)** → toggle **LAN Control** to **ON**.
2. **SmartThings Hub (v2, v3, Aeotec, or Station)** on the same local network.
3. *(Optional for `2-Way Pi Sync` and `Full API + Scenes`)* Any always-on Raspberry Pi or Linux host with Python 3.7+.

---

## Quick Setup

### Step 1: Enroll Your Hub & Install the Edge Driver
1. Open the **[[Wajo357 SmartThings Edge Drivers](https://bestow-regional.api.smartthings.com/invite/o3jVLzv53R2V) Channel Invite](https://bestow-regional.api.smartthings.com/invite/o3jVLzv53R2V)** (or open the **`[Wajo357 SmartThings Edge Drivers](https://bestow-regional.api.smartthings.com/invite/o3jVLzv53R2V)`** channel).
2. Click **Enroll**, select your SmartThings Hub, click **Available Drivers**, and click **Install** next to **Govee LAN Lights**.

### Step 2A: `2-Way Pi Sync` & `Full API + Scenes` Setup (Recommended)
Run these three commands on your Raspberry Pi or Linux server:
```bash
git clone https://github.com/Wajo357/govee-lan-bridge
cd govee-lan-bridge
./install.sh
```
1. Open the **SmartThings app** → tap **`+`** → **Add device** → **Scan for nearby devices**. Your SmartThings Hub automatically discovers your Pi relay over UDP `5057` and adds all Govee lights with **Connection Status** showing `2-Way Pi Sync (<IP>:5056)`.
2. *(Optional for `Full API + Scenes`)* Open **`http://<Relay-IP>:5056`** (the exact address shown on your light's **Connection Status** tile) in any browser, paste your free Govee API key (from **Govee Home app → My Profile → Settings (`⚙`) → Apply for API Key**), and click **Save Key**.
3. Search all of your Govee Scenes and custom DIY animations on that web page, click **Copy** next to any name, and paste it into SmartThings **Settings → `[Full API] Custom Scene / DIY 1–5`**.

### Step 2B: `Basic LAN (1-Way)` Setup (Without a Raspberry Pi)
1. Open the **SmartThings app** → tap **`+`** → **Add device** → **Scan for nearby devices** to create `Govee LAN Light 1`.
2. Open **Govee LAN Light 1** → tap **three dots (`⋮`) → Settings** → enter your light's local IPv4 under **`[Basic LAN] Static Light IP`** (and any additional light IPs separated by commas under **`[Basic LAN] Extra Light IPs`**, then scan once more to create them).

---

## Sample SmartThings Routines

1. **Laundry Finished Visual Alert (Pairs with GE Washer / Dryer Bridge):**
   - **If:** `GE Washer` (or `GE Dryer`) `Cycle Status` = `Finished` **AND** `Clothing Inside` = `Yes`
   - **Then:** `Govee Light` → **Scene / Effect** → `Alert Flash (Green)` (pulses bright green 5 times and automatically restores your previous light state).
2. **Gentle Morning Sunrise Wake-Up:**
   - **Settings:** Set **Brightness Fade Seconds** to `10`.
   - **If:** Time is `7:00 AM` (Weekdays)
   - **Then:** Turn **ON** `Govee Light`, set **Color Temperature** to `2200K`, and set **Dimmer** to `80%`.
3. **Evening Curtain Light DIY / Scene at Sunset:**
   - **If:** Sunset
   - **Then:** `Govee Light` → **Scene / Effect** → `Sunset` or `Custom Scene / DIY 1`.
4. **All Lights Off at Bedtime / Away Mode:**
   - **If:** Location Mode changes to `Night` or `Away`
   - **Then:** Turn **OFF** all Govee Lights.

---

## Troubleshooting
- **Light not discovered during Scan:** Verify **LAN Control** is toggled **ON** in the Govee Home app for that device, and open `http://<Relay-IP>:5056` (or run `curl -s localhost:5056/api/scan` on your Pi) to confirm the light responds on your subnet.
- **Finding your Scene Browser URL:** Check the **Connection Status** tile on your Govee light inside SmartThings—it displays the exact `<Relay-IP>:5056` address to open in your phone or PC browser.

---

## License

This project is licensed under the **MIT License** — see the [LICENSE](LICENSE) file for details. Provided "as is", without warranty of any kind.
