# TelloVR

A native iPhone app (Swift / SwiftUI + Metal, iOS 17+) that flies a **DJI / Ryze Tello** with an
**Xbox controller** and shows the live camera as a **side-by-side VR view** for a phone headset.

- Official Tello SDK over UDP (commands 8889, state 8890, H.264 video 11111)
- Low-latency video: UDP → H.264 NAL reassembly → VideoToolbox hardware decode → Metal, no buffering
- **VR built to avoid motion sickness:** a head-tracked cinema screen in a still room (120 Hz on
  iPhone 15 Pro), horizon lock, comfort vignette, smooth acceleration, snap turns, fades instead of
  freezes, comfort presets and an after-flight "how do you feel?" check
- Headset setup wizard you can do inside the headset with the controller
- Game-style controls by default (left stick moves, right stick turns, triggers climb), fully remappable
- HUD in both eyes plus **voice callouts**; record flights to Photos with the **Share** button
- Safety: pre-flight checks, height limit, overheat / position-hold / wind / weak-signal warnings,
  low-battery warning at 20 %, auto-land at 10 %, controller-loss failsafe, emergency stop
- Set the drone's Wi-Fi password from the app; auto-find the drone through a Wi-Fi extender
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
5. [Connect to the Tello](#5-connect-to-the-tello) (and [second-hand drone & extender](#second-hand-drone--wi-fi-extender))
6. [Controls](#6-controls)
7. [First-flight checklist](#7-first-flight-checklist)
8. [VR headset setup & avoiding motion sickness](#8-vr-headset-setup--avoiding-motion-sickness)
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

The drone IP is `192.168.10.1` by default. If nothing answers there, **auto-find** (⚙︎ → Connection,
on by default) scans your Wi-Fi network for the drone after 3 seconds and remembers where it found it.
To set the IP by hand (e.g. for the mock server), open ⚙︎ and **tap "Version" 5 times**. A hidden
**Debug** section appears with the IP field.

### Second-hand drone & Wi-Fi extender

Do these once when you get a used Tello:

1. **Update the firmware** with the official **Tello** app from the App Store (connect, and it offers
   the update). TelloVR uses the official SDK, which works best on current firmware.
2. **Clear the previous owner's Wi-Fi password** if the network asks for one: switch the drone on and
   **hold the power button for about 5 seconds** until it restarts. This resets the Wi-Fi name and
   password to factory settings (open network `TELLO-XXXXXX`).
3. **Set your own password** so nobody else can connect: TelloVR ⚙︎ → **Drone Wi-Fi name & password**.
   No spaces; at least 8 characters. Turn the drone off and on, then join the new network.
   TelloVR doesn't store the password.
4. **Check every battery:** no swelling (it should lie flat on a table without rocking), no damage.
   Write **A, B, C** on them and set the count in ⚙︎ → **Battery fitted** → Batteries. The app logs
   flight time and drain per battery and flags one that drains 25 % faster than the others.

**Wi-Fi extender (range extender / repeater):** set it up following its own instructions so it
repeats the `TELLO-XXXXXX` network, then join the **extender's** network on the phone. Most extenders
pass the drone through at `192.168.10.1` and TelloVR just connects. If yours gives the drone a different
address, auto-find locates it (the HUD says *Found the drone at …*). Place the extender **high up and
in the open**, not in your pocket.

---

## 6. Controls

**Default: "Game – triggers climb"** (like a video game: left stick moves, right stick turns).
Change it in ⚙︎ → **Buttons & sticks** (presets, or remap anything).

| Control | Action |
|---|---|
| Left stick ↑ / ↓ | Fly forward / back |
| Left stick ← / → | Fly sideways (strafe) |
| Right stick ← / → | Turn left / right (with **Snap turns only** on: flick to snap turn) |
| **RT / LT** | Climb / descend (pressure sensitive) |
| **A** | Take off (only when the pre-flight checks have no red items) |
| **B** | Land |
| **X** | Take a photo (saved to Photos) |
| **Y** | Switch VR (side-by-side) ↔ normal view |
| **LB** | **Slow mode**, 40 % max (**default when the app starts**) |
| **RB** | Normal mode, 100 % |
| **Share** | Start / stop recording (saved to Photos) |
| **R3** (click right stick) | Re-centre the VR view (look straight ahead first) |
| **L3** (click left stick) | Speak status (battery, height, signal, flight time) |
| D-pad ↑ | Shot: fly back and up ("dronie") |
| D-pad ← | Shot: orbit |
| D-pad → | Shot: 360° spin |
| **Tap View ⧉** | Cycle HUD: full → minimal → warnings only (fixed) |
| **Hold View ⧉ + Menu ☰ together for 1 s** | **EMERGENCY STOP**: motors cut instantly and the drone **falls**. Only for real emergencies. Fixed: can't be remapped. |

**Other presets:** *Game – right stick climbs* (right stick ↑↓ climbs), *Drone Mode 2* (the classic
drone layout: left stick climbs + turns, right stick moves) and *Drone Mode 1*. In the presets without
trigger climbing, LT/RT are snap turn left/right. Every action (including the four **flips**, which are
not on any button by default) can be put on any button: tap the action, then press the button. Any
stick can drive any axis and be inverted. Save your own layouts under **My profiles**.

**Shots** only run while flying (not below 0.8 m or 25 % battery). Moving any stick or pressing any
button cancels them instantly. In VR they switch to the cinema view while they run.

On screen in normal mode there are also **VR**, **Checks**, **record** and **LAND** buttons, and the ⚙︎
settings panel.

**Settings (⚙︎), saved automatically:**
- **Deadzone** (default 0.10): stick movement smaller than this is ignored. Increase it if the drone
  creeps with the sticks released.
- **Expo** (default 0.30): softens the stick around the centre for fine control. Full stick still
  gives full output.
- **Sensitivity** (default 1.00): scales all stick output.
- **Stick calibration / drift check:** live raw X/Y values for both sticks, the deadzone drawn as an
  orange square, the `rc` command your layout produces, button states, and advice. With your thumbs off
  the sticks, every value should be inside the deadzone.
- **Height limit** (default 5 m, 2–30 m): the app stops climbing just below it (right trigger buzzes,
  voice says "Height limit") and gently brings the drone down if it ends up above.
- **Beginner mode:** 40 % speed only, 3 m height limit, no flips.
- **Voice callouts:** spoken warnings and battery every 10 % below 60 %. **HUD:** full / minimal / warnings only.

**Safety behaviour:**
- **Pre-flight checks** (⚙︎ → Before you fly, or the **Checks** button): drone link, battery, temperature,
  Wi-Fi signal, controller + its battery, video, light level. **Red = take-off refused**, yellow = warning.
  The HUD shows *READY TO FLY* / *NOT READY: …* while you're on the ground.
- **Overheat:** the Tello heats up when it sits switched on without flying. Warning at **80 °C**, "land now /
  switch off" at **86 °C** (my estimates; Ryze doesn't publish limits). Take-off is refused when too hot.
- **Position hold:** the Tello holds still using a camera and sensor underneath. When the sensor is out of
  range (too high, over water) or the picture is very dark, the HUD and voice warn that it may drift.
- **Wind:** if the drone keeps moving or leaning while you're not touching the sticks, *DRIFTING – not holding position* (wind outdoors, or position hold not working indoors).
- **Weak signal:** a signal score from Wi-Fi strength, video frame rate and gaps in the data. At *WEAK* the
  left trigger pulses and the voice says "Signal weak. Turn back." — before the link drops, not after.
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
- [ ] HUD shows **LINK** (green), battery %, live video, and **READY TO FLY** (or open **Checks**).
- [ ] Turn on **Beginner mode** for your first few batteries.
- [ ] **Slow mode** active (HUD shows `SLOW 40%`; press LB if not).
- [ ] Press **A**. The drone takes off and hovers at about 1 m. **Let go of both sticks** and check it
      holds position for 30 seconds without drifting away.
- [ ] Try small, gentle movements on each stick and the triggers. Press **B** to land.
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

## 8. VR headset setup & avoiding motion sickness

The app is designed so that VR causes as little motion sickness as possible. Nothing can promise
zero, but this gets close. Motion sickness comes from your eyes seeing movement your body doesn't feel.

**One-time headset setup (do it with the phone in the headset):** ⚙︎ → VR comfort → **Headset setup
wizard**. It shows a grid fixed in space and uses the controller (D-pad ◀ ▶ to adjust, **A** next,
**B** back):
1. Look straight ahead, press A.
2. **Eye spacing:** adjust until the grid lines are single, not doubled.
3. **Straight lines:** adjust the lens correction until the grid lines look straight at the edges.
4. **Field of view:** turn your head slowly. If the grid follows your head press ◀, if it rushes the
   other way press ▶. When it stays perfectly still, everything you see has its true size and moves
   exactly with your head, which is the single biggest comfort win.
5. **Screen size** for cinema mode. Smaller is more comfortable.

**Comfort level** (⚙︎ → VR comfort), start on **Comfortable**:

| | Comfortable | Medium | Full immersion |
|---|---|---|---|
| View | Cinema: big screen in a still, dark room | Immersive: real-size picture, fills your view | Immersive |
| Tunnel vision while moving | strong | medium | light |
| Smooth starts & stops | 0.8 s to full speed | 0.5 s | 0.25 s |
| Max turn speed | 40 % | 60 % | 100 % |
| Turning | **snap turns only** | smooth | smooth |

All of them keep horizon lock on. Changing any single option makes it *Custom*.

What each comfort feature does:
- **Head tracking at 120 Hz:** in cinema and immersive views the picture is fixed in space, not to
  your face. Turning your head looks around the room with no lag, even though the drone only sends 30
  frames a second (the phone redraws 120 times a second with your newest head position, predicting
  ~20 ms ahead). Press **R3** to re-centre.
- **Cinema view:** the room around the screen stays still, giving your balance sense something stable.
- **Horizon lock:** the Tello's camera has no gimbal, so the picture tilts whenever it leans to fly.
  The app rotates and shifts the picture back level using the drone's tilt readings.
- **Tunnel vision (vignette):** the edges of your view darken while the drone moves or turns.
- **Smooth acceleration and a turn-speed cap:** sudden starts, stops and spins are the strongest triggers.
- **Snap turns:** flick the turn stick: the view fades out, the drone turns 45°, and it fades back
  in. Like snap turning on a Quest. If you'd rather turn smoothly, switch off ⚙︎ → Comfort details →
  **Snap turns only**.
- **Fade instead of freeze:** if the video stutters, the picture fades rather than freezing while your
  head moves. Flips also blank the view.
- **Fixed frame:** a thin frame around the picture that never moves.
- **Dynamic Island:** the same thin strip at the outer edge of both eyes is blanked so the island never
  covers one eye's picture only.
- **"How do you feel?"** after each VR flight of 30 s or more: **A** fine, **X** a bit off, **B** queasy.
  Two "fine" in a row offers the next level (press **Y**); "queasy" steps down automatically and tells
  you to take a break.

**Habits that help:** fly sitting down, have a fan blowing on your face, stop at the *first* hint of
queasiness (it builds up across the day), and do your first flights on the phone screen.

The barrel distortion and all lens settings are also in ⚙︎ → VR comfort → **Lens & screen**. All
settings are saved; the controller does everything in flight, so you never need to touch the screen.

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
4. TelloVR's **auto-find** finds the mock by itself within ~5 s (phone and PC on the same home
   network, /22 or smaller). If it doesn't: ⚙︎ → tap **Version** 5 times → **Debug** → type the PC's
   IP → **Apply & reconnect**.
5. Within a couple of seconds you should see **LINK**, telemetry, and the moving test pattern. The
   mock console logs every command and the rc rate (about 20 Hz).
6. Press **A** to "take off": the HUD height rises to about 0.8 m. RT/LT change it. Moving the sticks
   makes the mock "lean", so you can watch the horizon lock work. Snap turns and shots work too.

**Things to type into the mock console while it runs:**

| Type | What happens |
|---|---|
| `bat 19` | battery 19 %: red warning and rumble |
| `bat 9` | battery 9 %: auto-land (if "flying") |
| `drop 5` | mock goes silent for 5 s: app shows LINK LOST, then reconnects |
| `temp 84` | drone temperature 84 °C: overheat warning (it also heats up slowly by itself on the ground) |
| `wind on` / `wind off` | drift while hovering: DRIFTING warning |
| `tof off` / `tof on` | height sensor out of range: POSITION HOLD LOST (also happens above 10 m) |
| `imu off` / `imu on` | drone refuses move/flip commands with "No valid imu" and drifts, like a Tello that can't hold position |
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

When you're done, set the Debug IP back with **Reset to Tello (192.168.10.1)** (with auto-find on,
the app also finds the real drone again by itself).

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
| Take-off does nothing | Open **Checks**: a red item blocks take-off (no controller, battery ≤ 15 %, drone too hot, no link). |
| Drifts around in random directions, "No valid imu" | The drone's position hold isn't working. It needs **good light** (daytime or bright room lights), a **matte, patterned floor** (a rug with a pattern is ideal; plain, shiny or very dark floors are bad), clean sensors underneath (wipe the little camera and sensor window gently), and propellers that are undamaged and on the right motors. Then calibrate it in the official **Tello** app: Settings → More → **Calibrate IMU** (follow the on-screen flips of the drone), and **Centre of gravity calibration**. Test hover in the Tello app: if it drifts there too, it's the drone or the room, not TelloVR. |
| Head tracking moves the wrong way | ⚙︎ → tap Version 5× → Debug → **Invert head tracking**. Then press R3 to re-centre. |
| Horizon lock tilts the picture *more* | Debug → **Invert horizon lock (roll)** and/or **(pitch)**. |
| The room slowly drifts sideways | Normal gyro drift: press **R3** to re-centre. |
| Share button takes a screenshot | Update iOS; TelloVR claims the button while it is open. You can also map recording to another button. |
| Video wasn't saved to Photos | Allow Photos access (Settings → TelloVR → Photos → Add Photos Only). Unsaved videos stay in **Files → On My iPhone → TelloVR → Recordings**. |
| No voice | Turn the volume up; check ⚙︎ → Voice callouts. |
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
- **Take-off is refused** when any pre-flight check is red: no controller, battery ≤ 15 %, drone
  ≥ 86 °C, not connected.
- **Default controls** are the game-style preset with trigger climbing (you asked for left stick =
  move, right stick = look; the camera can't tilt, so "look up/down" became climb on the triggers,
  which also separates vertical motion from turning for comfort). **View+Menu** stays the fixed
  emergency stop, and a **tap of View** cycles the HUD, so neither can be remapped by accident.
- **Default VR view is Cinema** (Comfortable preset), because comfort is the top priority.
- **Head tracking** uses gyro + gravity only (no compass), so magnets in the drone or controller can't
  make the view jump; slow drift is fixed with R3. The quaternion convention and the Tello's sign of
  roll/pitch couldn't be checked without hardware, so there are hidden **invert** switches in Debug.
  The Tello's pitch is assumed positive = nose up, roll positive = right side down.
- **Tello camera field of view:** Ryze quotes 82.6°; it's treated as the diagonal of the 4:3 picture
  (≈ 70° wide). Immersive view uses this for true-size display.
- **Thresholds that are estimates** (not published by Ryze): overheat 80 / 86 °C, height sensor out of
  range at `tof` ≥ 1000 cm (it reports 6553 when it can't measure), "too dark" at average brightness
  < 10 %, drifting = sticks idle but speed ≥ 3 (vgx/vgy units) or lean ≥ 6° for 1.5 s, weak signal = score < 35.
- **Snap turns** are driven with `rc` yaw while the view is faded out, stopping when the yaw
  telemetry shows the snap angle (a 6° allowance for telemetry lag; a timeout if there's no
  telemetry). The SDK's `cw` / `ccw` would be more exact, but the Tello refuses them with
  "No valid imu" whenever its position hold isn't working, which left you unable to turn at all.
  When the drone answers any command with "No valid imu", the HUD shows *DRONE CAN'T HOLD
  POSITION* for 20 s. **Shots** are scripted `rc` sequences (spin and orbit stop after
  360° using the yaw telemetry, or a timeout).
- **Recording** writes the drone's H.264 straight into an `.mp4` (AVAssetWriter pass-through: no
  re-encode, no quality loss), starting at the next keyframe, then adds it to Photos (add-only
  permission) and deletes the temp file unless "Keep a copy in Files" is on. Photos are a 960×720 frame
  from the video (the 5 MP camera photos need the official app's private protocol).
- **Auto-find** only scans private /22-or-smaller Wi-Fi subnets (at most ~1000 addresses), sending a
  single `command` to each, every 8 s while connecting.
- **Drone Wi-Fi password:** sent with the SDK `wifi ssid pass` command; never stored by the app.
- **Battery labels:** the Tello can't tell batteries apart, so you pick A/B/C. After a reconnect with
  a much fuller battery, the app guesses the least-recently-used one.
- **Auto-land at 10 %** triggers only while flying. During auto-land the sticks are ignored
  (hover + land). If the land command fails, the sticks are handed back and the land is retried.
- **"Flying" detection:** set by a successful `takeoff`. It's also inferred if telemetry shows the
  drone ≥ 30 cm up (e.g. the app was restarted mid-flight), so the failsafes still protect it.
- **Flips** are disabled by default and not on any button; enable them in ⚙︎ and map them in Buttons &
  sticks. They need ≥ 50 % battery and ≥ 1 m height, and are blocked in beginner mode.
- **Rumble:** low battery (3 pulses), failsafe / link lost / controller reconnected after failsafe
  (2 long pulses), emergency stop (1 long), overheat (long low buzz), speed change (short tap). On
  Xbox controllers the **trigger motors** are used too: right trigger ticks at the height limit, left
  trigger pulses when the signal gets weak, both triggers for wind / position-hold warnings. You can't
  rumble a controller that has disconnected, so the failsafe rumble plays when it reconnects.
- **HUD in VR** is drawn per eye by SwiftUI, shifted with the eye spacing, fixed to your face and kept
  small. The barrel distortion is applied to the video only, not the HUD text, to keep the text sharp.
  The heading tape's 0° is the direction the drone faced at power-on (the Tello has no compass).
- **Hidden debug setting:** tap *Version* 5 times in Settings.
- **Info.plist:** `NSLocalNetworkUsageDescription` (needed for UDP to 192.168.10.1 / LAN),
  `NSPhotoLibraryAddUsageDescription` (saving videos/photos), Files-app sharing for recordings, and
  `CADisableMinimumFrameDurationOnPhone` (120 Hz). No Bonjour or ATS entries are needed for raw UDP.
  Landscape only, status bar hidden, full screen.
- Tested only against the mock server in CI/locally. The Tello EDU / RoboMaster TT use the same SDK
  and should work, but haven't been tried.

### Project layout

```
project.yml                 XcodeGen spec (CI generates TelloVR.xcodeproj)
.github/workflows/build.yml CI: tests on simulator → unsigned IPA → artifact
TelloVR/
  App/          TelloVRApp (entry), AppModel (+Actions: flight logic, failsafes, shots, wizard), VoiceAnnouncer
  Core/         StickMath, RCCommand, ControlMapping (presets/remap), MotionSmoother, SafetyLogic
                (link quality, pre-flight, overheat, drift, subnet scan…), Comfort, HeadMath,
                BatteryTracker, TelloState parser, AppSettings
  Network/      UDPSocket (BSD sockets), TelloClient (SDK protocol + auto-find), NetworkInterfaces
  Video/        H264Assembler, H264Decoder (VideoToolbox), FrameStore, FlightRecorder, HeadTracker,
                VideoRenderer + Shaders.metal (cinema / immersive / classic views, comfort effects)
  Controller/   ControllerManager (GameController, grip + trigger haptics)
  UI/           FlightView, HUDView, SettingsPanel (+ comfort/lens/Wi-Fi/battery pages), ControlsView, CalibrationView
TelloVRTests/   Unit tests: stick maths, rc, layouts, smoothing, safety rules, comfort advice, head maths, batteries
tools/          mock_tello.py (PC mock drone), make_icon.py (app icon generator)
```
