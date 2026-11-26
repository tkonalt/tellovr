# TelloVR

A native iPhone app (Swift / SwiftUI + Metal, iOS 17+) that flies a **DJI / Ryze Tello** with an
**Xbox controller** and shows the live camera as a **side-by-side VR view** for a phone headset.

- Official Tello SDK over UDP (commands 8889, state 8890, H.264 video 11111)
- Low-latency video: UDP → H.264 NAL reassembly → VideoToolbox hardware decode → Metal, no buffering
- VR mode with eye spacing, zoom and optional barrel-distortion correction; normal full-screen mode
- HUD in both eyes: battery, height, flight time, Wi-Fi signal, link status, speed mode
- Safety: low-battery warning at 20 %, auto-land at 10 %, controller-loss failsafe, emergency stop
- No third-party dependencies. Built in the cloud by GitHub Actions, so **no Mac needed**

> ⚠️ **Safety first.** You fly this drone at your own risk. In the UK, flying "FPV" (with a headset
> on, so you can't see the drone directly) is only allowed with a **spotter standing right next to
> you** who keeps the drone in direct sight the whole time and can warn you. Read the
> [first-flight checklist](#7-first-flight-checklist) before you fly.

---

## Contents

1. [Get the app file (IPA)](#1-get-the-app-file-ipa)
2. [Install it with Sideloadly](#2-install-it-on-your-iphone-with-sideloadly)
3. [Beat the 7-day limit: auto-refresh](#3-the-7-day-limit-and-sideloadly-auto-refresh)
4. [Pair the Xbox controller](#4-pair-the-xbox-controller)
5. [Connect to the Tello](#5-connect-to-the-tello)
6. [Controls](#6-controls)
7. [First-flight checklist](#7-first-flight-checklist)
8. [VR headset setup](#8-vr-headset-setup)
9. [Test at home with the mock Tello (no drone)](#9-test-at-home-with-the-mock-tello-no-drone)
10. [Troubleshooting](#10-troubleshooting)
11. [How it works & decisions made](#11-how-it-works--decisions-made)

---

## 1. Get the app file (IPA)

Every push to this repo runs the **Build TelloVR** workflow on a macOS runner. It runs the unit tests,
builds an **unsigned** `TelloVR.ipa` and attaches it to the run as an artifact called
`TelloVR-ipa`. Sideloadly signs it with your own Apple ID when you install it.

### Download the latest build (PowerShell)

```powershell
gh run download --repo tkonalt/tellovr --name TelloVR-ipa --dir "$env:USERPROFILE\Desktop\TelloVR"
```

That puts `TelloVR.ipa` in a **TelloVR** folder on your Desktop. Or use the website: open the repo →
**Actions** → the newest green run → scroll to **Artifacts** → click **TelloVR-ipa** (it downloads as
a zip; unzip it to get `TelloVR.ipa`).

### Trigger a new build without changing code

```powershell
gh workflow run build.yml --repo tkonalt/tellovr
```

Then watch it:

```powershell
gh run watch --repo tkonalt/tellovr
```

Or on the website: **Actions** → **Build TelloVR** → **Run workflow** → **Run workflow**.
A build takes about 5–10 minutes. Artifacts are kept for 30 days.

---

## 2. Install it on your iPhone with Sideloadly

You need: a Windows PC, a USB cable, your iPhone, and an Apple ID (a free one is fine).

1. **Install Apple's iTunes and iCloud from apple.com, not the Microsoft Store.** Sideloadly
   does not work with the Store versions. If you have the Store versions, uninstall them first.
   - iTunes: https://www.apple.com/itunes/download/win64 (the "Windows" download, not the Store link)
   - iCloud: https://support.apple.com/en-gb/103232 (look for the direct download)
2. **Install Sideloadly** from https://sideloadly.io and open it.
3. Plug the iPhone in with USB. On the phone tap **Trust** and enter your passcode.
   Your phone's name should appear in Sideloadly's **iDevice** box.
4. Drag `Desktop\TelloVR\TelloVR.ipa` onto the IPA icon in Sideloadly (top left).
5. Type your **Apple ID** email in the Apple account box.
6. Make sure the **automatic refresh** option is ticked (in current versions it's under
   **Advanced options**; see section 3). Leave the
   bundle ID as is (`com.kai.tellovr`). Sideloadly may add a suffix for free accounts, which is fine.
7. Click **Start**. Enter your Apple ID password, and the 2-factor code if asked.
   Sideloadly signs the app with your Apple ID and installs it. Wait for **Done**.
8. **Turn on Developer Mode** (iOS 16 and later; you only do this once):
   - iPhone **Settings → Privacy & Security → Developer Mode** (scroll to the bottom). This option only
     appears *after* a sideloaded app has been installed.
   - Switch it **on**, tap **Restart**. After the restart, tap **Turn On** and enter your passcode.
9. **Trust your Apple ID** (once per Apple ID):
   - iPhone **Settings → General → VPN & Device Management**.
   - Under **Developer App**, tap your Apple ID email → **Trust "your email"** → **Trust**.
10. Open **TelloVR**. When it asks for **Local Network** access, tap **Allow**. The app needs this to
    talk to the drone. If you tapped Don't Allow, turn it on later in **Settings → Privacy & Security →
    Local Network → TelloVR**.

**To install a new build:** download the new IPA (section 1) and repeat steps 3–7 with the same
Apple ID. Your settings are kept.

---

## 3. The 7-day limit and Sideloadly auto-refresh

Apps signed with a **free** Apple ID stop opening after **7 days**. Re-installing (or "refreshing")
resets the clock. Sideloadly can do this for you automatically:

- Check **Enable automatic refresh** under Advanced options when you install (step 6 above). If you
  forgot, install again with the same Apple ID and the box checked.
- Auto-refresh is done by the **Sideloadly Daemon**, which runs in the Windows system tray. It must be
  running, so leave Sideloadly set to start with Windows.
- The PC must be able to reach the phone, by USB or by Wi-Fi on the same network. To allow Wi-Fi, plug the
  phone in once, open **iTunes** → click the phone icon → **Summary** → tick **"Sync with this iPhone
  over Wi-Fi"** → **Apply**.
- Sideloadly refreshes the app before the 7 days run out. If a refresh fails 3 times it shows a
  notification. Then plug in by USB and press Start again.
- Free accounts can have **3 sideloaded apps** installed at once.

---

## 4. Pair the Xbox controller

Works with the **Xbox Wireless Controller with Bluetooth** (Xbox One S style, model 1708, and the Xbox
Series X|S controller). The original 2013 Xbox One controller has no Bluetooth and won't work.

1. iPhone **Settings → Bluetooth** → make sure it's on.
2. Turn the controller on (press the Xbox button).
3. Hold the small **pair button** on the top edge of the controller (next to the USB port) for 3 seconds,
   until the Xbox logo **flashes quickly**.
4. Tap **Xbox Wireless Controller** in the list under *Other Devices*.
5. Open TelloVR → ⚙︎ → **Stick calibration / drift check** to see live stick values (section 6).

If it won't pair, update the controller's firmware using the **Xbox Accessories** app on Windows or
an Xbox, then try again.

---

## 5. Connect to the Tello

1. Put a charged battery in the Tello and switch it on (side button). Wait until the light **blinks
   yellow quickly**.
2. iPhone **Settings → Wi-Fi** → join **TELLO-XXXXXX**. iOS will say *"No Internet Connection"*. That's
   expected: stay connected.
3. Recommended: **Settings → Mobile Data → Wi-Fi Assist → off**, so iOS doesn't move away from the
   drone's Wi-Fi. Also turn on **Do Not Disturb** so calls don't cover the video.
4. Open **TelloVR**. The HUD shows **CONNECTING**, then **LINK** (green). Video appears within a second
   or two.
5. If the link drops, the app reconnects automatically (**LINK LOST** in red while it tries). The Tello
   itself lands if it gets no commands for 15 seconds.

The drone IP is `192.168.10.1` by default. To change it (e.g. for the mock server), open ⚙︎ and
**tap "Version" 5 times**. A hidden **Debug** section appears with the IP field.

---

## 6. Controls

**Mode 2** (left stick = throttle + yaw, right stick = pitch + roll).

| Control | Action |
|---|---|
| Left stick ↑ / ↓ | Climb / descend |
| Left stick ← / → | Rotate (yaw) left / right |
| Right stick ↑ / ↓ | Fly forward / back |
| Right stick ← / → | Fly left / right |
| **A** | Take off (only with a controller connected and battery > 15 %) |
| **B** | Land |
| **Y** | Switch VR (side-by-side) ↔ normal view |
| **LB** | **Slow mode**, 40 % max stick output (**default when the app starts**) |
| **RB** | Normal mode, 100 % |
| **Hold View ⧉ + Menu ☰ together for 1 s** | **EMERGENCY STOP**: motors cut instantly and the drone **falls**. Only for real emergencies. |
| D-pad | Flips (forward/back/left/right). **Off by default**; enable in ⚙︎ → Flight. Needs ≥ 50 % battery. |

On screen in normal mode there are also **VR** and **LAND** buttons, and the ⚙︎ settings panel.

**Settings (⚙︎), saved automatically:**
- **Deadzone** (default 0.10): stick movement smaller than this is ignored. Increase it if the drone
  creeps with the sticks released.
- **Expo** (default 0.30): softens the stick around the centre for fine control. Full stick still
  gives full output.
- **Sensitivity** (default 1.00): scales all stick output.
- **Stick calibration / drift check:** live raw X/Y values for both sticks, the deadzone drawn as an
  orange square, the exact `rc` command being sent, button states, and advice. With your thumbs off
  the sticks, every value should be inside the deadzone.

**Safety behaviour:**
- **Low battery:** at **20 %** a big red warning appears in the HUD (in both eyes) and the
  controller rumbles. At **10 %** the app **lands automatically**.
- **Controller disconnects in flight:** the app instantly sends `rc 0 0 0 0` (hover), shows a
  countdown and **lands after 3 s** unless the controller reconnects. The controller rumbles when it
  reconnects.
- **Drone link lost:** the controller rumbles, the app keeps trying to reconnect, and the Tello
  lands itself after 15 s without commands.
- The screen never sleeps while connected.

---

## 7. First-flight checklist

Do your first flights **without the headset**, in normal (full-screen) view.

- [ ] Indoors, in a clear room at least 3 × 3 m, with no people, pets or ceiling fans. A matte, patterned
      floor helps (the Tello's downward camera can't hold position over shiny or plain floors).
- [ ] Propeller guards fitted, props undamaged, battery **above 50 %**.
- [ ] Controller paired. In **Stick calibration**, all four axes read inside the deadzone with your
      thumbs off.
- [ ] HUD shows **LINK** (green), battery %, and live video.
- [ ] **Slow mode** active (HUD shows `SLOW 40%`; press LB if not).
- [ ] Press **A**. The drone takes off and hovers at about 1 m. **Let go of both sticks** and check it
      holds position for 30 seconds without drifting away.
- [ ] Try small, gentle movements on each stick. Press **B** to land.
- [ ] Practise once: hold **View + Menu**. A red bar fills up. Let go before 1 s so it doesn't trigger
      (while on the ground the motors are off anyway).
- [ ] Only when all of that feels easy: try **VR mode** (press **Y**), still indoors and still in
      slow mode, with your **spotter standing next to you**.

**UK rules reminder:** when you wear a headset, a **spotter must stand right next to you**, keep the
drone in direct sight at all times, and be able to warn you. Also follow the Drone Code (the Tello is
under 250 g, but height limits, staying away from people, and other rules still apply). If you fly
outdoors you may need a **Flyer ID** from the CAA, and an **Operator ID** if the drone has a camera.
Check https://register-drones.caa.co.uk.

---

## 8. VR headset setup

1. Press **Y** (or the **VR** button) for side-by-side view. The same frame is shown to each eye.
2. Open ⚙︎ before putting the phone in the headset. The video stays visible next to the panel, so
   you see changes live:
   - **Eye spacing:** moves the two images apart (+) or together (−). Adjust until the picture is
     comfortable and you don't see double.
   - **Zoom:** makes the image bigger or smaller in each eye.
   - **Lens distortion correction:** for cheap plastic-lens headsets. Turn it on and raise **k1** if
     straight lines bow outwards near the edges. k2 fine-tunes the corners.
3. All settings are saved. Your controller does everything in flight, so you don't need to touch the
   screen once the phone is in the headset.

---

## 9. Test at home with the mock Tello (no drone)

`tools/mock_tello.py` pretends to be a Tello on your PC. It answers commands, sends fake telemetry to
port 8890, and streams a live H.264 test pattern to port 11111 using ffmpeg. It simulates take-off,
land, height, battery drain and the 15 s auto-land.

**One-time setup (PowerShell):**

```powershell
winget install Python.Python.3.12
```

```powershell
winget install Gyan.FFmpeg
```

Close and reopen PowerShell afterwards so `python` and `ffmpeg` are on your PATH. Check:

```powershell
ffmpeg -version
```

**Get the code** (if you haven't already):

```powershell
gh repo clone tkonalt/tellovr "$env:USERPROFILE\Desktop\tellovr-src"
```

**Run the mock:**

```powershell
cd "$env:USERPROFILE\Desktop\tellovr-src"
```

```powershell
python tools\mock_tello.py
```

1. The first time, **Windows Firewall** asks about Python: tick **Private networks** and click
   **Allow access**. Without this the phone can't reach the mock.
2. The mock prints your PC's IP, e.g. `192.168.1.23`. (Or run `ipconfig` and use the *IPv4 Address*
   of your Wi-Fi/Ethernet adapter.)
3. On the iPhone, stay on your **home Wi-Fi** (same network as the PC).
4. In TelloVR: ⚙︎ → tap **Version** 5 times → **Debug** → type the PC's IP → **Apply & reconnect**.
5. Within a couple of seconds you should see **LINK**, telemetry, and the moving test pattern. The
   mock console logs every command and the rc rate (about 20 Hz).
6. Press **A** to "take off": the HUD height rises to about 0.8 m. Left stick up/down changes it.

**Things to type into the mock console while it runs:**

| Type | What happens |
|---|---|
| `bat 19` | battery 19 %: red warning and rumble |
| `bat 9` | battery 9 %: auto-land (if "flying") |
| `drop 5` | mock goes silent for 5 s: app shows LINK LOST, then reconnects |
| `quit` | stop |

**Other options:**

```powershell
python tools\mock_tello.py --battery 25
```

```powershell
python tools\mock_tello.py --video file --file C:\path\to\clip.mp4
```

```powershell
python tools\mock_tello.py --video webcam --webcam "Integrated Camera"
```

(List camera names with `ffmpeg -list_devices true -f dshow -i dummy`.) The webcam mode is a handy
way to judge end-to-end latency: wave at the camera and watch the phone. Note that the mock adds
about one frame (≈33 ms) of its own delay, because it waits for each frame to finish encoding.

When you're done, set the Debug IP back with **Reset to Tello (192.168.10.1)**.

---

## 10. Troubleshooting

| Problem | Fix |
|---|---|
| Stuck on **CONNECTING** | Are you on the TELLO-XXXXXX Wi-Fi (or home Wi-Fi for the mock)? Is **Local Network** allowed for TelloVR (Settings → Privacy & Security → Local Network)? Is the debug IP right? |
| "Can't reach …" message | Same as above. With the mock, also check Windows Firewall allowed Python on Private networks. |
| Connected but no video | Restart the drone. With the mock, make sure `ffmpeg -version` works in the same terminal. |
| App won't open after a week | The 7-day free signing expired: re-install with Sideloadly or enable auto-refresh (section 3). |
| "Untrusted Developer" | Settings → General → VPN & Device Management → trust your Apple ID. |
| No Developer Mode option | Install the app with Sideloadly first. The option appears after that. |
| Drone creeps with sticks released | Open Stick calibration. If a released stick reads above the deadzone, raise the deadzone. |
| Take-off does nothing | The controller must be connected and the battery above 15 %. Look at the HUD message. |
| Video is choppy outdoors | The Tello's Wi-Fi has short range (tens of metres). Stay close, away from other Wi-Fi. |

---

## 11. How it works & decisions made

The spec was followed as written. Where it left something open, I chose the safest sensible option:

- **Project generation:** the Xcode project is generated in CI by **XcodeGen** from `project.yml`
  (more reliable than a hand-written `.pbxproj`). Swift 5 language mode, iOS 17.0 minimum, iPhone only.
- **Unsigned build:** `CODE_SIGNING_ALLOWED=NO`, then `Payload/TelloVR.app` is zipped to
  `TelloVR.ipa`. Unit tests run first on an iOS simulator; if they fail, no IPA is produced.
- **Networking:** plain BSD UDP sockets on dedicated high-priority threads (lowest latency, no
  dependencies). The app sends `command` once a second until the drone answers, then `streamon`.
  `rc` is sent at 20 Hz while connected and doubles as the keep-alive. Commands that expect a reply
  are sent one at a time (Tello replies carry no IDs). `land` jumps the queue. `emergency` bypasses
  everything and is sent twice.
- **Link loss:** no packets of any kind (state, replies or video) for 3 s → *LINK LOST* →
  automatic reconnect. If video stops for 2.5 s while connected, `streamon` is re-sent.
- **Wi-Fi signal:** not in the Tello state stream, so the app asks `wifi?` every 5 s and shows the
  returned SNR (higher is better, about 80–95 close up).
- **Video latency:** packets are reassembled by start codes, and the Tello's short last-packet-of-frame
  is used as an instant end-of-frame signal (so we don't wait for the next frame). Each frame
  is decoded **synchronously** by VideoToolbox in real-time mode and written to a single-slot
  "latest frame" store. Metal draws as soon as a frame arrives. Old frames are overwritten, never
  queued. If decoding fails, the app waits for the next keyframe instead of showing garbage.
- **Deadzone:** per axis, rescaled so output rises smoothly from 0 at the deadzone edge (no jump).
  **Expo:** `(1-e)·x + e·x³`. Then sensitivity, then speed mode (40 % / 100 %), then ×100 → `rc`.
- **Slow mode is the default** at every app start (safer for beginners). Press RB for 100 %.
- **Take-off is refused** without a connected controller, or with battery ≤ 15 %.
- **Auto-land at 10 %** triggers only while flying. During auto-land the sticks are ignored
  (hover + land). If the land command fails, the sticks are handed back and the land is retried.
- **"Flying" detection:** set by a successful `takeoff`. It's also inferred if telemetry shows the
  drone ≥ 30 cm up (e.g. the app was restarted mid-flight), so the failsafes still protect it.
- **Flips** are on the D-pad and disabled by default.
- **Rumble:** low battery (3 pulses), failsafe / link lost / controller reconnected after failsafe
  (2 long pulses), emergency stop (1 long), speed change (short tap). You can't rumble a controller
  that has disconnected, so the failsafe rumble plays when it reconnects.
- **HUD in VR** is drawn per eye by SwiftUI, shifted with the eye spacing. The barrel distortion is
  applied to the video only, not the HUD text, to keep the text sharp.
- **Hidden debug setting:** tap *Version* 5 times in Settings.
- **Info.plist:** `NSLocalNetworkUsageDescription` (needed for UDP to 192.168.10.1 / LAN). No
  Bonjour or ATS entries are needed for raw UDP. Landscape only, status bar hidden, full screen.
- Tested only against the mock server in CI/locally. The Tello EDU / RoboMaster TT use the same SDK
  and should work, but haven't been tried.

### Project layout

```
project.yml                 XcodeGen spec (CI generates TelloVR.xcodeproj)
.github/workflows/build.yml CI: tests on simulator → unsigned IPA → artifact
TelloVR/
  App/          TelloVRApp (entry), AppModel (flight logic, failsafes)
  Core/         StickMath, RCCommand, TelloState parser, AppSettings
  Network/      UDPSocket (BSD sockets), TelloClient (SDK protocol)
  Video/        H264Assembler, H264Decoder (VideoToolbox), FrameStore, VideoRenderer + Shaders.metal
  Controller/   ControllerManager (GameController + haptics)
  UI/           FlightView, HUDView, SettingsPanel, CalibrationView
TelloVRTests/   Unit tests: deadzone/expo maths, rc formatting, state parsing, NAL assembly
tools/          mock_tello.py (PC mock drone), make_icon.py (app icon generator)
```
