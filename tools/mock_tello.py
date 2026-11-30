#!/usr/bin/env python3
"""
Mock Tello drone for testing TelloVR on your home Wi-Fi (Windows, macOS or Linux).

  * Listens for SDK commands on UDP 8889 and answers like a Tello ("ok", "error", values).
  * After "command", sends fake telemetry to <phone>:8890 at 10 Hz.
  * After "streamon", streams live H.264 test video to <phone>:11111 using ffmpeg,
    packetised exactly like a Tello (1460-byte UDP packets, short packet ends each frame).
  * Simulates take-off / land / height / battery drain and the 15 s no-command auto-land.
  * Also: cw/ccw turns (snap turns), lean angles from the sticks (horizon lock), the drone
    heating up while it sits switched on, the height sensor going out of range above 10 m,
    wind drift, and `wifi ssid pass`.
  * Answers "command" sent to the PC from the app's auto-find scan, so with auto-find on the
    app finds the mock by itself (phone and PC on the same Wi-Fi).

Standard library only. Needs ffmpeg on PATH for video (winget install Gyan.FFmpeg).

Usage (from the repo folder):
    py tools\\mock_tello.py                      # test pattern video
    py tools\\mock_tello.py --battery 25         # start near the low-battery warning
    py tools\\mock_tello.py --video file --file clip.mp4
    py tools\\mock_tello.py --video webcam --webcam "Integrated Camera"
    py tools\\mock_tello.py --video none         # telemetry only

While running, type into the console:
    bat 15      set battery to 15 %
    drop 5      go silent (no replies/state/video) for 5 s to test link-lost handling
    temp 84     set the drone temperature to 84 °C (overheat warnings)
    wind on     simulate wind drift (wind off to stop)
    tof off     height sensor out of range (tof on to restore)
    imu off     position hold broken: move/turn/flip commands answer "error No valid imu",
                and the drone drifts (imu on to restore)
    quit
"""
import argparse
import os
import random
import shutil
import socket
import subprocess
import sys
import threading
import time

CMD_PORT = 8889
STATE_PORT = 8890
VIDEO_PORT = 11111
PACKET = 1460


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, flush=True)


def local_ips():
    ips = set()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))  # no packets are sent; just picks the outgoing interface
        ips.add(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ips.add(info[4][0])
    except OSError:
        pass
    return sorted(ip for ip in ips if not ip.startswith("127."))


def find_ffmpeg():
    exe = shutil.which("ffmpeg")
    if exe:
        return exe
    # winget installs a shim here; PATH may not be refreshed in an old terminal.
    local = os.environ.get("LOCALAPPDATA", "")
    candidate = os.path.join(local, "Microsoft", "WinGet", "Links", "ffmpeg.exe")
    return candidate if os.path.isfile(candidate) else None


class Drone:
    def __init__(self, args):
        self.args = args
        self.lock = threading.Lock()
        self.phone = None            # phone IP (learned from first packet)
        self.sdk = False
        self.flying = False
        self.height = 0.0            # cm
        self.target_height = 0.0
        self.battery = float(args.battery)
        self.yaw = 0.0
        self.rc = (0, 0, 0, 0)
        self.last_cmd = time.time()
        self.motor_time = 0.0
        self.silent_until = 0.0
        self.rc_count = 0
        self.streaming = False
        self.video_thread = None
        self.ffmpeg = None
        self.running = True
        self.temp = 62.0             # °C (temph)
        self.wind = False
        self.tof_broken = False
        self.imu_broken = False
        self.turning = 0.0           # deg/s while a cw/ccw command runs

        self.cmd_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.cmd_sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.cmd_sock.bind(("0.0.0.0", CMD_PORT))
        self.out_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.out_sock.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4 * 1024 * 1024)

    # ------------------------------------------------------------------ helpers
    def silent(self):
        return time.time() < self.silent_until

    def reply(self, text, addr):
        if self.silent():
            return
        self.cmd_sock.sendto(text.encode(), addr)

    # ------------------------------------------------------------------ commands
    def command_loop(self):
        while self.running:
            try:
                data, addr = self.cmd_sock.recvfrom(2048)
            except OSError:
                continue
            if self.silent():
                continue
            text = data.decode(errors="replace").strip()
            with self.lock:
                if self.phone != addr[0]:
                    self.phone = addr[0]
                    log(f"phone is {addr[0]} (replying to port {addr[1]})")
                self.last_cmd = time.time()
            self.handle(text, addr)

    def handle(self, text, addr):
        parts = text.split()
        if not parts:
            return
        cmd = parts[0].lower()

        if cmd == "rc":
            try:
                vals = tuple(max(-100, min(100, int(v))) for v in parts[1:5])
                if len(vals) == 4:
                    with self.lock:
                        self.rc = vals
                        self.rc_count += 1
            except ValueError:
                pass
            return  # the real Tello does not answer rc

        log(f"<- {text}")
        if cmd == "command":
            with self.lock:
                first = not self.sdk
                self.sdk = True
            if first:
                log("SDK mode on: sending state to phone:8890")
            self.reply("ok", addr)
        elif not self.sdk:
            self.reply("error Not in SDK mode", addr)
        elif cmd == "streamon":
            self.start_video()
            self.reply("ok", addr)
        elif cmd == "streamoff":
            self.stop_video()
            self.reply("ok", addr)
        elif cmd == "takeoff":
            if self.battery < 10:
                self.reply("error Not enough battery", addr)
                return

            def done():
                time.sleep(2.0)
                with self.lock:
                    self.flying = True
                    self.target_height = 80
                self.reply("ok", addr)
                log("-> ok (airborne)")
            threading.Thread(target=done, daemon=True).start()
        elif cmd == "land":
            def done():
                with self.lock:
                    self.target_height = 0
                time.sleep(1.5)
                with self.lock:
                    self.flying = False
                    self.height = 0
                self.reply("ok", addr)
                log("-> ok (landed)")
            threading.Thread(target=done, daemon=True).start()
        elif cmd == "emergency":
            with self.lock:
                self.flying = False
                self.height = 0
                self.target_height = 0
            log("!!! EMERGENCY: motors stopped")
            self.reply("ok", addr)
        elif cmd == "flip":
            with self.lock:
                ok = self.flying and self.battery >= 50
            self.reply("ok" if ok else "error", addr)
        elif self.imu_broken and cmd in ("cw", "ccw", "flip", "up", "down", "left", "right",
                                         "forward", "back", "go", "curve"):
            self.reply("error No valid imu", addr)
        elif cmd in ("cw", "ccw") and len(parts) == 2:
            try:
                angle = max(1, min(360, int(parts[1])))
            except ValueError:
                self.reply("error", addr)
                return
            if not self.flying:
                self.reply("error Not flying", addr)
                return
            rate = 90.0 if cmd == "cw" else -90.0

            def turn():
                with self.lock:
                    self.turning = rate
                time.sleep(angle / 90.0)
                with self.lock:
                    self.turning = 0.0
                self.reply("ok", addr)
                log(f"-> ok (turned {cmd} {angle})")
            threading.Thread(target=turn, daemon=True).start()
        elif cmd == "wifi" and len(parts) == 3:
            log(f"*** Wi-Fi would change to SSID {parts[1]!r} with a new password (not really changed)")
            self.reply("ok", addr)
        elif cmd == "wifi?":
            self.reply(str(random.randint(80, 95)), addr)
        elif cmd == "battery?":
            self.reply(str(int(self.battery)), addr)
        elif cmd == "height?":
            self.reply(f"{int(self.height / 10)}dm", addr)
        elif cmd == "time?":
            self.reply(f"{int(self.motor_time)}s", addr)
        elif cmd == "speed?":
            self.reply("100.0", addr)
        elif cmd.endswith("?"):
            self.reply("ok", addr)
        else:
            self.reply("ok", addr)

    # ------------------------------------------------------------------ physics + state
    def state_loop(self):
        last = time.time()
        last_rc_log = time.time()
        while self.running:
            time.sleep(0.1)
            now = time.time()
            dt = now - last
            last = now
            with self.lock:
                if self.flying:
                    self.motor_time += dt
                    self.battery = max(0.0, self.battery - dt * self.args.drain / 60.0)
                    roll, pitch, thr, yaw = self.rc
                    self.target_height = max(20.0, min(3000.0, self.target_height + thr * 0.6 * dt))
                    self.yaw = (self.yaw + (yaw * 0.9 + self.turning) * dt + 180) % 360 - 180
                    self.temp = max(55.0, self.temp - dt * 0.05)   # airflow cools it
                else:
                    if self.sdk:
                        self.temp = min(95.0, self.temp + dt * 0.05)  # heats up sitting still
                    if now - self.last_cmd > 15:
                        log("no command for 15 s -> auto-landing (like a real Tello)")
                        self.target_height = 0
                        self.flying = False
                # ease height toward target
                self.height += (self.target_height - self.height) * min(1.0, dt * 2.5)
                if not self.flying and self.target_height == 0 and self.height < 1:
                    self.height = 0
                phone, sdk = self.phone, self.sdk
                roll, pitch, thr, yaw = self.rc if self.flying else (0, 0, 0, 0)
                # Lean angles: forward stick = nose down (negative pitch), right = right side down.
                att_pitch = -pitch / 8
                att_roll = roll / 8
                vgx, vgy = pitch / 5, roll / 5
                if self.imu_broken and self.flying:
                    vgx += random.choice((-4, 4))
                    vgy += random.choice((-4, 4))
                if self.wind and self.flying:
                    vgx += 5
                    att_pitch += 7
                tof = 6553 if (self.tof_broken or self.height > 1000) else int(self.height) + 10
                state = (
                    f"pitch:{int(att_pitch)};roll:{int(att_roll)};yaw:{int(self.yaw)};"
                    f"vgx:{int(vgx)};vgy:{int(vgy)};vgz:{int(-thr / 5)};"
                    f"templ:{int(self.temp) - 3};temph:{int(self.temp)};"
                    f"tof:{tof};h:{int(round(self.height))};bat:{int(self.battery)};"
                    f"baro:{self.height / 100:.2f};time:{int(self.motor_time)};"
                    f"agx:0.00;agy:0.00;agz:-1000.00;\r\n"
                )
                rc_count = self.rc_count
            if phone and sdk and not self.silent():
                try:
                    self.out_sock.sendto(state.encode(), (phone, STATE_PORT))
                except OSError as e:
                    log("state send failed:", e)
            if now - last_rc_log >= 5:
                rate = rc_count / (now - last_rc_log)
                with self.lock:
                    self.rc_count = 0
                    r = self.rc
                if sdk:
                    log(f"rc {rate:.0f} Hz, last rc {r[0]} {r[1]} {r[2]} {r[3]} | "
                        f"h={int(self.height)}cm bat={int(self.battery)}% flying={self.flying}")
                last_rc_log = now

    # ------------------------------------------------------------------ video
    def ffmpeg_cmd(self, exe):
        a = self.args
        enc = ["-an", "-vf", "scale=960:720,format=yuv420p", "-c:v", "libx264",
               "-preset", "ultrafast", "-tune", "zerolatency", "-profile:v", "main",
               "-g", str(a.fps), "-bf", "0", "-b:v", "2M", "-maxrate", "2.5M", "-bufsize", "1M",
               "-bsf:v", "h264_metadata=aud=insert", "-f", "h264", "pipe:1"]
        if a.video == "test":
            src = ["-re", "-f", "lavfi", "-i", f"testsrc2=size=960x720:rate={a.fps}"]
        elif a.video == "file":
            src = ["-re", "-stream_loop", "-1", "-i", a.file, "-r", str(a.fps)]
        else:  # webcam (DirectShow on Windows)
            src = ["-f", "dshow", "-framerate", str(a.fps), "-i", f"video={a.webcam}"]
        return [exe, "-hide_banner", "-loglevel", "error"] + src + enc

    def start_video(self):
        if self.args.video == "none":
            return
        with self.lock:
            if self.streaming:
                return
            self.streaming = True
        self.video_thread = threading.Thread(target=self.video_loop, daemon=True)
        self.video_thread.start()

    def stop_video(self):
        with self.lock:
            self.streaming = False
            proc = self.ffmpeg
        if proc:
            proc.kill()

    def video_loop(self):
        exe = find_ffmpeg()
        if not exe:
            log("ffmpeg not found - no video. Install it with:  winget install Gyan.FFmpeg  "
                "(then open a NEW terminal)")
            with self.lock:
                self.streaming = False
            return
        cmd = self.ffmpeg_cmd(exe)
        log("starting video:", " ".join(cmd[1:6]), "...")
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=sys.stderr, bufsize=0)
        with self.lock:
            self.ffmpeg = proc
        buf = bytearray()
        frames = 0
        last_log = time.time()
        aud = b"\x00\x00\x01\x09"
        try:
            while self.running:
                with self.lock:
                    if not self.streaming:
                        break
                    phone = self.phone
                chunk = proc.stdout.read(65536)
                if not chunk:
                    log("ffmpeg ended")
                    break
                buf += chunk
                # Each access unit (frame) starts with an AUD NAL; send every complete frame.
                while True:
                    first = buf.find(aud)
                    if first < 0:
                        break
                    nxt = buf.find(aud, first + 4)
                    if nxt < 0:
                        break
                    start = first - 1 if first > 0 and buf[first - 1] == 0 else first
                    end = nxt - 1 if buf[nxt - 1] == 0 else nxt
                    frame = bytes(buf[start:end])
                    del buf[:end]
                    if phone and not self.silent():
                        self.send_frame(frame, phone)
                        frames += 1
                if time.time() - last_log >= 5:
                    log(f"video: {frames / (time.time() - last_log):.0f} fps -> {phone}:{VIDEO_PORT}")
                    frames = 0
                    last_log = time.time()
        finally:
            proc.kill()
            with self.lock:
                self.ffmpeg = None
                self.streaming = False
            log("video stopped")

    def send_frame(self, frame, phone):
        # Tello style: 1460-byte packets, the last (short) packet marks the end of the frame.
        # If the frame is an exact multiple of 1460, the app finds the end at the next start code.
        for i in range(0, len(frame), PACKET):
            try:
                self.out_sock.sendto(frame[i:i + PACKET], (phone, VIDEO_PORT))
            except OSError as e:
                log("video send failed:", e)
                return

    # ------------------------------------------------------------------ console
    def console_loop(self):
        for line in sys.stdin:
            parts = line.strip().split()
            if not parts:
                continue
            if parts[0] == "bat" and len(parts) == 2:
                with self.lock:
                    self.battery = float(parts[1])
                log(f"battery set to {parts[1]}%")
            elif parts[0] == "drop" and len(parts) == 2:
                self.silent_until = time.time() + float(parts[1])
                log(f"going silent for {parts[1]} s")
            elif parts[0] == "temp" and len(parts) == 2:
                with self.lock:
                    self.temp = float(parts[1])
                log(f"temperature set to {parts[1]} C")
            elif parts[0] == "wind" and len(parts) == 2:
                self.wind = parts[1] == "on"
                log(f"wind {'on' if self.wind else 'off'}")
            elif parts[0] == "imu" and len(parts) == 2:
                self.imu_broken = parts[1] == "off"
                log(f"position hold {'BROKEN (No valid imu)' if self.imu_broken else 'normal'}")
            elif parts[0] == "tof" and len(parts) == 2:
                self.tof_broken = parts[1] == "off"
                log(f"height sensor {'out of range' if self.tof_broken else 'normal'}")
            elif parts[0] in ("quit", "exit", "q"):
                self.running = False
                self.stop_video()
                os._exit(0)
            else:
                log("commands: bat <percent> | drop <seconds> | temp <C> | wind on|off | tof on|off | imu on|off | quit")


def main():
    p = argparse.ArgumentParser(description="Mock Tello drone for TelloVR")
    p.add_argument("--video", choices=["test", "file", "webcam", "none"], default="test")
    p.add_argument("--file", help="video file for --video file")
    p.add_argument("--webcam", help='DirectShow camera name for --video webcam '
                                    '(list them: ffmpeg -list_devices true -f dshow -i dummy)')
    p.add_argument("--fps", type=int, default=30)
    p.add_argument("--battery", type=float, default=100, help="starting battery %%")
    p.add_argument("--drain", type=float, default=3.0, help="battery %% lost per minute of flight")
    args = p.parse_args()
    if args.video == "file" and not args.file:
        p.error("--video file needs --file PATH")
    if args.video == "webcam" and not args.webcam:
        p.error("--video webcam needs --webcam NAME")

    try:
        drone = Drone(args)
    except OSError as e:
        sys.exit(f"Could not open UDP {CMD_PORT}: {e}\nIs another mock already running?")

    print("=" * 64)
    print(" Mock Tello running. With auto-find on, TelloVR finds it by itself;")
    print(" otherwise set the debug Drone IP to one of:")
    for ip in local_ips() or ["(could not detect - run ipconfig)"]:
        print(f"     {ip}")
    print(f" Listening on UDP {CMD_PORT}. Video: {args.video}. Ctrl+C or 'quit' to stop.")
    print("=" * 64, flush=True)

    threading.Thread(target=drone.command_loop, daemon=True).start()
    threading.Thread(target=drone.state_loop, daemon=True).start()
    threading.Thread(target=drone.console_loop, daemon=True).start()
    try:
        while drone.running:
            time.sleep(0.5)
    except KeyboardInterrupt:
        pass
    drone.running = False
    drone.stop_video()
    log("bye")


if __name__ == "__main__":
    main()
