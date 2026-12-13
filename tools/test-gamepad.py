#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Unit-Tests fuer USB-Controller-Power-Management, Reset-Helfer und evdev-Reconnect."""
from __future__ import annotations

import errno
import importlib.machinery
import importlib.util
import os
import selectors
import struct
import subprocess
import sys
import tempfile
import threading
import time
import types
import unittest
from pathlib import Path
from typing import Any
from unittest import mock

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "launcher"))
sys.path.insert(0, str(REPO / "launcher" / "qt"))

import launcher  # noqa: E402
import vscommon  # noqa: E402


def _load_gamepad_helper() -> Any:
    path = REPO / "launcher" / "voidstation-gamepad"
    loader = importlib.machinery.SourceFileLoader("voidstation_gamepad", str(path))
    spec = importlib.util.spec_from_loader("voidstation_gamepad", loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


gp = _load_gamepad_helper()


def _key_mask_hex(codes: list[int]) -> str:
    bits = struct.calcsize("l") * 8
    mask = 0
    for c in codes:
        mask |= 1 << c
    if mask == 0:
        return "0"
    words: list[str] = []
    word_mask = (1 << bits) - 1
    while mask:
        words.append(f"{mask & word_mask:x}")
        mask >>= bits
    return " ".join(reversed(words))


def _make_usb_dev(
    root: Path,
    name: str,
    vid: str,
    pid: str,
    product: str = "",
    manufacturer: str = "",
    b_dev_class: str = "00",
    control: str = "auto",
    wakeup: str = "enabled",
    authorized: str | None = "1",
    b_cfg: str = "1",
    ifaces: list[dict[str, Any]] | None = None,
) -> Path:
    dev = root / "sys" / "bus" / "usb" / "devices" / name
    dev.mkdir(parents=True, exist_ok=True)
    (dev / "idVendor").write_text(vid + "\n", encoding="utf-8")
    (dev / "idProduct").write_text(pid + "\n", encoding="utf-8")
    (dev / "bDeviceClass").write_text(b_dev_class + "\n", encoding="utf-8")
    (dev / "bConfigurationValue").write_text(b_cfg + "\n", encoding="utf-8")
    if product:
        (dev / "product").write_text(product + "\n", encoding="utf-8")
    if manufacturer:
        (dev / "manufacturer").write_text(manufacturer + "\n", encoding="utf-8")
    pwr = dev / "power"
    pwr.mkdir(exist_ok=True)
    (pwr / "control").write_text(control + "\n", encoding="utf-8")
    (pwr / "wakeup").write_text(wakeup + "\n", encoding="utf-8")
    if authorized is not None:
        (dev / "authorized").write_text(authorized + "\n", encoding="utf-8")

    for idx, ic in enumerate(ifaces or []):
        iname = f"{name}:1.{idx}"
        idir = dev / iname
        idir.mkdir(exist_ok=True)
        (idir / "bInterfaceClass").write_text(ic.get("cls", "03") + "\n", encoding="utf-8")
        (idir / "bInterfaceSubClass").write_text(ic.get("sub", "00") + "\n", encoding="utf-8")
        (idir / "bInterfaceProtocol").write_text(ic.get("proto", "00") + "\n", encoding="utf-8")
        drv = ic.get("driver")
        if drv:
            drv_dir = root / "sys" / "bus" / "usb" / "drivers" / drv
            drv_dir.mkdir(parents=True, exist_ok=True)
            (drv_dir / "unbind").write_text("", encoding="utf-8")
            (drv_dir / "bind").write_text("", encoding="utf-8")
            os.symlink(drv_dir, idir / "driver")
        for inp_idx, inp in enumerate(ic.get("inputs", [])):
            inp_dir = idir / "input" / f"input{idx}_{inp_idx}"
            (inp_dir / "capabilities").mkdir(parents=True, exist_ok=True)
            key_codes = inp.get("keys", [])
            (inp_dir / "capabilities" / "key").write_text(_key_mask_hex(key_codes) + "\n", encoding="utf-8")
            if inp.get("js"):
                (inp_dir / f"js{inp_idx}").mkdir(exist_ok=True)
            if inp.get("event"):
                (inp_dir / f"event{inp_idx}").mkdir(exist_ok=True)
    return dev


class TestGamepadHelper(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.env_patch = mock.patch.dict(
            os.environ,
            {"VS_GAMEPAD_ROOT": str(self.root), "VS_GAMEPAD_DELAY_MS": "0"},
        )
        self.env_patch.start()

    def tearDown(self) -> None:
        self.env_patch.stop()
        self.tmp.cleanup()

    def test_classification_positive_and_exclusions(self) -> None:
        # Positive: XInput 360 bound + unbound
        x360 = _make_usb_dev(
            self.root, "1-1", "045e", "028e", product="RivalPlay PC Controller",
            ifaces=[{"cls": "ff", "sub": "5d", "proto": "01", "driver": "xpad"}],
        )
        x360_unbound = _make_usb_dev(
            self.root, "1-2", "2dc8", "3106", product="RivalPlay PC Controller",
            ifaces=[{"cls": "ff", "sub": "5d", "proto": "01"}],
        )
        # Positive: XInput One
        xone = _make_usb_dev(
            self.root, "1-3", "045e", "02ea", product="Xbox One Controller",
            ifaces=[{"cls": "ff", "sub": "47", "proto": "d0", "driver": "xone_wired"}],
        )
        # Positive: HID gamepad with BTN_SOUTH and js0
        hid_south = _make_usb_dev(
            self.root, "1-4", "0079", "0006", product="Generic USB Gamepad",
            ifaces=[{
                "cls": "03", "sub": "00", "proto": "00", "driver": "usbhid",
                "inputs": [{"keys": [304, 305], "js": True, "event": True}],
            }],
        )
        # Positive: HID gamepad with BTN_TRIGGER
        hid_trig = _make_usb_dev(
            self.root, "1-5", "0810", "0001", product="Twin USB Joystick",
            ifaces=[{
                "cls": "03", "sub": "00", "proto": "00", "driver": "usbhid",
                "inputs": [{"keys": [288, 289], "event": True}],
            }],
        )
        # Positive: Unbound RivalPlay HID gamepad
        rival_unbound = _make_usb_dev(
            self.root, "1-6", "1234", "5678", product="RivalPlay PC Controller",
            ifaces=[{"cls": "03", "sub": "00", "proto": "00"}],
        )
        # Positive: DualSense with audio interface (01) + hid-playstation
        dualsense = _make_usb_dev(
            self.root, "1-7", "054c", "0ce6", product="DualSense Wireless Controller",
            ifaces=[
                {"cls": "01", "sub": "01", "proto": "00", "driver": "snd-usb-audio"},
                {"cls": "03", "sub": "00", "proto": "00", "driver": "hid-playstation",
                 "inputs": [{"keys": [304], "js": True}]},
            ],
        )

        # Excluded: Keyboard (boot + _KBD_KEYS), mouse, IR remote, hub, storage, Bluetooth, Wi-Fi, combo kbd+pad
        kbd = _make_usb_dev(
            self.root, "1-8", "046d", "c31c", product="USB Keyboard",
            ifaces=[{"cls": "03", "sub": "01", "proto": "01", "driver": "usbhid",
                     "inputs": [{"keys": gp._KBD_KEYS}]}],
        )
        mouse = _make_usb_dev(
            self.root, "1-9", "046d", "c077", product="USB Optical Mouse",
            ifaces=[{"cls": "03", "sub": "01", "proto": "02", "driver": "usbhid"}],
        )
        remote = _make_usb_dev(
            self.root, "1-10", "1934", "5168", product="MCE IR Receiver",
            ifaces=[{"cls": "03", "sub": "00", "proto": "00", "driver": "usbhid",
                     "inputs": [{"keys": [116, 115, 114]}]}],
        )
        hub = _make_usb_dev(self.root, "1-11", "1d6b", "0002", b_dev_class="09")
        storage = _make_usb_dev(
            self.root, "1-12", "0781", "5581", product="Ultra USB Drive",
            ifaces=[{"cls": "08", "sub": "06", "proto": "50", "driver": "usb-storage"}],
        )
        bt = _make_usb_dev(
            self.root, "1-13", "8087", "0026", product="Intel Bluetooth",
            ifaces=[{"cls": "e0", "sub": "01", "proto": "01", "driver": "btusb"}],
        )
        wifi = _make_usb_dev(
            self.root, "1-14", "0bda", "8812", product="802.11ac WLAN",
            ifaces=[{"cls": "ff", "sub": "ff", "proto": "ff", "driver": "rtl88xxau"}],
        )
        combo = _make_usb_dev(
            self.root, "1-15", "1234", "9999", product="Keyboard Combo",
            ifaces=[{"cls": "03", "sub": "00", "proto": "00", "driver": "usbhid",
                     "inputs": [{"keys": gp._KBD_KEYS + [304]}]}],
        )

        for d in (x360, x360_unbound, xone, hid_south, hid_trig, rival_unbound, dualsense):
            ok, reason = gp.is_usb_gamepad(d)
            self.assertTrue(ok, f"{d.name} should be detected as gamepad (got {reason})")

        for d in (kbd, mouse, remote, hub, storage, bt, wifi, combo):
            ok, reason = gp.is_usb_gamepad(d)
            self.assertFalse(ok, f"{d.name} must NOT be detected as gamepad (got {reason})")

    def test_power_and_power_syspath_only_touch_gamepads(self) -> None:
        pad = _make_usb_dev(
            self.root, "1-1", "045e", "028e", product="RivalPlay PC Controller",
            control="auto", wakeup="enabled",
            ifaces=[{"cls": "ff", "sub": "5d", "proto": "01", "driver": "xpad",
                     "inputs": [{"keys": [304], "event": True}]}],
        )
        kbd = _make_usb_dev(
            self.root, "1-2", "046d", "c31c", product="USB Keyboard",
            control="auto", wakeup="enabled",
            ifaces=[{"cls": "03", "sub": "01", "proto": "01", "driver": "usbhid",
                     "inputs": [{"keys": gp._KBD_KEYS, "event": True}]}],
        )

        self.assertEqual(gp.cmd_power(), 0)
        self.assertEqual((pad / "power" / "control").read_text().strip(), "on")
        self.assertEqual((pad / "power" / "wakeup").read_text().strip(), "disabled")
        self.assertEqual((kbd / "power" / "control").read_text().strip(), "auto")
        self.assertEqual((kbd / "power" / "wakeup").read_text().strip(), "enabled")

        (pad / "power" / "control").write_text("auto\n", encoding="utf-8")
        (pad / "power" / "wakeup").write_text("enabled\n", encoding="utf-8")
        gp.cmd_power_syspath("/sys/bus/usb/devices/1-1/1-1:1.0/input/input0_0/event0")
        gp.cmd_power_syspath("/sys/bus/usb/devices/1-2/1-2:1.0/input/input0_0/event0")
        self.assertEqual((pad / "power" / "control").read_text().strip(), "on")
        self.assertEqual((pad / "power" / "wakeup").read_text().strip(), "disabled")
        self.assertEqual((kbd / "power" / "wakeup").read_text().strip(), "enabled")

    def test_reset_authorized_rebind_debounce_and_toggle(self) -> None:
        pad = _make_usb_dev(
            self.root, "1-1", "045e", "028e", product="RivalPlay PC Controller",
            control="auto", wakeup="enabled", authorized="1",
            ifaces=[{"cls": "ff", "sub": "5d", "proto": "01", "driver": "xpad"}],
        )
        pad_no_auth = _make_usb_dev(
            self.root, "1-2", "0079", "0006", product="Generic USB Gamepad",
            control="auto", wakeup="enabled", authorized=None,
            ifaces=[{"cls": "03", "sub": "00", "proto": "00", "driver": "usbhid",
                     "inputs": [{"keys": [304]}]}],
        )

        writes: list[tuple[str, str]] = []
        orig_write = gp._write

        def spy_write(path: Path, value: str) -> bool:
            writes.append((str(path), value))
            return orig_write(path, value)

        with mock.patch.object(gp, "_write", side_effect=spy_write):
            self.assertEqual(gp.cmd_reset("boot", False), 0)

        self.assertIn((str(pad / "authorized"), "0"), writes)
        self.assertIn((str(pad / "authorized"), "1"), writes)
        unbind_p = str(self.root / "sys" / "bus" / "usb" / "drivers" / "usbhid" / "unbind")
        bind_p = str(self.root / "sys" / "bus" / "usb" / "drivers" / "usbhid" / "bind")
        self.assertIn((unbind_p, "1-2:1.0"), writes)
        self.assertIn((bind_p, "1-2:1.0"), writes)
        self.assertEqual((pad / "power" / "control").read_text().strip(), "on")
        self.assertEqual((pad_no_auth / "power" / "wakeup").read_text().strip(), "disabled")

        paths = gp._paths()
        self.assertTrue(paths["stamp"].is_file())
        self.assertTrue(paths["log"].is_file())

        # Debounce skips duplicate resume reset within 15s unless --force
        writes.clear()
        with mock.patch.object(gp, "_write", side_effect=spy_write):
            self.assertEqual(gp.cmd_reset("resume", False), 0)
        self.assertNotIn((str(pad / "authorized"), "0"), writes)

        writes.clear()
        with mock.patch.object(gp, "_write", side_effect=spy_write):
            self.assertEqual(gp.cmd_reset("resume", True), 0)
        self.assertIn((str(pad / "authorized"), "0"), writes)

        # Toggle off disables auto-reset (still enforces power rules)
        self.assertEqual(gp.cmd_toggle(False), 0)
        (pad / "power" / "control").write_text("auto\n", encoding="utf-8")
        writes.clear()
        with mock.patch.object(gp, "_write", side_effect=spy_write):
            self.assertEqual(gp.cmd_reset("boot", False), 0)
        self.assertNotIn((str(pad / "authorized"), "0"), writes)
        self.assertEqual((pad / "power" / "control").read_text().strip(), "on")
        self.assertEqual(gp.cmd_toggle(True), 0)

    def test_cli_status_subprocess(self) -> None:
        _make_usb_dev(
            self.root, "1-1", "045e", "028e", product="RivalPlay PC Controller",
            control="on", wakeup="disabled",
            ifaces=[{"cls": "ff", "sub": "5d", "proto": "01", "driver": "xpad",
                     "inputs": [{"keys": [304], "event": True, "js": True}]}],
        )
        r = subprocess.run(
            [sys.executable, str(REPO / "launcher" / "voidstation-gamepad"), "status"],
            capture_output=True, text=True, env={**os.environ, "VS_GAMEPAD_ROOT": str(self.root)},
            check=False,
        )
        self.assertEqual(r.returncode, 0)
        self.assertIn("RivalPlay PC Controller", r.stdout)
        self.assertIn("power/control=on", r.stdout)
        self.assertIn("power/wakeup=disabled", r.stdout)


class _FakeDev:
    def __init__(self, path: str, fd: int, name: str = "RivalPlay PC Controller", reads: list[Any] | None = None) -> None:
        self.path = path
        self.fd = fd
        self.name = name
        self.info = types.SimpleNamespace(vendor=0x045E, product=0x028E)
        self.closed = False
        self.grabbed = False
        self.reads = list(reads or [])
        self.alive = True

    def fileno(self) -> int:
        return self.fd

    def capabilities(self) -> dict[int, Any]:
        return {1: [304, 305], 3: [(0, types.SimpleNamespace(value=0, min=-32768, max=32767))]}

    def active_keys(self) -> list[int]:
        if not self.alive:
            raise OSError(errno.ENODEV, "No such device")
        return []

    def read(self) -> list[Any]:
        if not self.reads:
            raise OSError(errno.EAGAIN, "Resource temporarily unavailable")
        nxt = self.reads.pop(0)
        if isinstance(nxt, BaseException):
            raise nxt
        return nxt

    def grab(self) -> None:
        self.grabbed = True

    def ungrab(self) -> None:
        self.grabbed = False

    def close(self) -> None:
        self.closed = True
        if self.fd >= 0:
            try:
                os.close(self.fd)
            except OSError:
                pass
            self.fd = -1


class TestEvdevHelpers(unittest.TestCase):
    def test_evdev_alive_detects_replaced_or_dead_device(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "event0"
            p.write_text("a", encoding="utf-8")
            fd = os.open(p, os.O_RDONLY)
            dev = _FakeDev(str(p), fd)
            try:
                self.assertTrue(vscommon._evdev_alive(str(p), dev))
                self.assertTrue(launcher._evdev_alive(str(p), dev))

                # Replace file at same path -> different inode -> stale
                p2 = Path(td) / "event0.new"
                p2.write_text("b", encoding="utf-8")
                os.replace(p2, p)
                self.assertFalse(vscommon._evdev_alive(str(p), dev))
                self.assertFalse(launcher._evdev_alive(str(p), dev))
            finally:
                dev.close()

            fd2 = os.open(p, os.O_RDONLY)
            dev2 = _FakeDev(str(p), fd2)
            try:
                dev2.alive = False
                self.assertFalse(vscommon._evdev_alive(str(p), dev2))
                self.assertFalse(launcher._evdev_alive(str(p), dev2))
            finally:
                dev2.close()

    def test_launcher_gamepad_reset_recent(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            stamp = Path(td) / "gamepad-reset-ts"
            self.assertFalse(launcher._gamepad_reset_recent(15.0, stamp))
            now = time.clock_gettime(time.CLOCK_BOOTTIME)
            stamp.write_text(f"{now - 2.0:.3f}\n", encoding="utf-8")
            self.assertTrue(launcher._gamepad_reset_recent(15.0, stamp))
            stamp.write_text(f"{now - 25.0:.3f}\n", encoding="utf-8")
            self.assertFalse(launcher._gamepad_reset_recent(15.0, stamp))
            stamp.write_text("invalid\n", encoding="utf-8")
            self.assertFalse(launcher._gamepad_reset_recent(15.0, stamp))

    def test_vscommon_gamepad_eagain_drop_and_wake_reopen(self) -> None:
        class _StopLoop(BaseException):
            pass

        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "event0"
            p.write_text("x", encoding="utf-8")
            dev1 = _FakeDev(str(p), os.open(p, os.O_RDONLY), reads=[
                OSError(errno.EAGAIN, "try again"),
                OSError(errno.ENODEV, "gone"),
            ])
            dev2 = _FakeDev(str(p), os.open(p, os.O_RDONLY), reads=[])
            dev3 = _FakeDev(str(p), os.open(p, os.O_RDONLY), reads=[])
            created = [dev1, dev2, dev3]

            pad = object.__new__(vscommon.Gamepad)
            pad.devs = {}
            pad.state = {}
            pad.lock = threading.Lock()
            pad.names = []
            pad.trig = set()
            pad.raw = {}
            pad.lstick = {}
            pad.lstick_dir = {}
            pad.taps = []
            pad.rx_dev = set()
            pad.generic = set()
            pad.styles = {}
            pad.last_style = ""
            pad._grabbed = False
            pad.listeners = []
            pad.changed = threading.Event()

            # Test grab tracking
            pad.grab(True)
            self.assertTrue(pad._grabbed)

            fake_evdev = types.SimpleNamespace(
                list_devices=lambda: [str(p)],
                InputDevice=lambda _path: created.pop(0),
                ecodes=types.SimpleNamespace(
                    EV_KEY=1, EV_ABS=3, BTN_SOUTH=304, BTN_TRIGGER=288, BTN_TOUCH=330,
                    BTN_TOOL_PEN=320, BTN_STYLUS=331, BTN_TOOL_FINGER=325, BTN_0=256,
                    ABS_X=0, ABS_Y=1, ABS_RX=3, ABS_RY=4, ABS_Z=2, ABS_RZ=5,
                    ABS_HAT0X=16, ABS_HAT0Y=17, ABS_THROTTLE=6, ABS_RUDDER=7,
                    BTN_THUMBR=318, BTN_THUMBL=317, BTN_BASE6=299, BTN_BASE5=298,
                ),
            )

            class _FakeSel:
                def __init__(self) -> None:
                    self.devs: list[Any] = []
                    self.calls = 0

                def register(self, d: Any, _events: Any) -> None:
                    self.devs.append(d)

                def unregister(self, d: Any) -> None:
                    if d in self.devs:
                        self.devs.remove(d)

                def select(self, timeout: float = 1.0) -> list[tuple[Any, int]]:
                    self.calls += 1
                    if self.calls in (1, 2):
                        return [(types.SimpleNamespace(fileobj=d), 1) for d in list(self.devs)]
                    if self.calls >= 5:
                        raise _StopLoop()
                    return []

            gaps = iter([0.0, 0.0, 0.0, 0.0, 12.0, 12.0])
            monos = iter([10.0, 11.0, 14.5, 18.0, 19.0, 20.0])

            def next_mono() -> float:
                try:
                    return next(monos)
                except StopIteration:
                    return 25.0

            def next_gap() -> float:
                try:
                    return next(gaps)
                except StopIteration:
                    return 12.0

            with (
                mock.patch.dict(sys.modules, {"evdev": fake_evdev}),
                mock.patch.object(selectors, "DefaultSelector", _FakeSel),
                mock.patch.object(vscommon, "_boottime_gap", side_effect=next_gap),
                mock.patch.object(vscommon.time, "monotonic", side_effect=next_mono),
            ):
                with self.assertRaises(_StopLoop):
                    pad._run()

            # dev1 saw EAGAIN (not dropped), then ENODEV -> dropped & closed; dev2 opened then dropped on wake; dev3 reopened & grabbed
            self.assertTrue(dev1.closed)
            self.assertTrue(dev1.grabbed)
            self.assertTrue(dev2.closed)
            self.assertFalse(dev3.closed)
            self.assertTrue(dev3.grabbed)
            self.assertEqual(pad.devs[str(p)][0], dev3)
            dev3.close()
            # 1st toast for dev1, 2nd toast for dev2 after ENODEV reconnect; dev3 after wake is suppressed
            self.assertEqual(pad.names, ["RivalPlay PC Controller", "RivalPlay PC Controller"])


def _bare_pad() -> Any:
    """Gamepad ohne Geraete-Thread (nur Zustand und Rueckrufe)."""
    pad = object.__new__(vscommon.Gamepad)
    pad.state, pad.lock, pad.names, pad.styles, pad.last_style = {}, threading.Lock(), [], {}, ""
    pad.listeners, pad.changed, pad.taps = [], threading.Event(), []
    pad.raw, pad.lstick, pad.lstick_dir, pad.trig, pad.rx_dev = {}, {}, {}, set(), set()
    return pad


class TestNavInput(unittest.TestCase):
    """Richtungen des linken Sticks, kurzes Tippen und Vorrang des Steuerkreuzes (PadPump)."""

    app: Any = None

    @classmethod
    def setUpClass(cls) -> None:
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        from PySide6.QtGui import QGuiApplication
        cls.app = QGuiApplication.instance() or QGuiApplication([])

    def test_stick_dir(self) -> None:
        d = vscommon.Gamepad.stick_dir
        self.assertEqual(d(0.3, 0.1), "")                      # Drift: nichts
        self.assertEqual(d(0.65, 0.0), "right")
        self.assertEqual(d(0.5, 0.0), "")                      # unter STICK_ON ohne laufende Richtung
        self.assertEqual(d(0.5, 0.0, "right"), "right")        # Hysterese: bleibt
        self.assertEqual(d(0.3, 0.0, "right"), "")             # unter STICK_OFF: los
        self.assertEqual(d(0.7, 0.65), "right")                # Diagonale: nur eine Richtung
        self.assertEqual(d(0.62, 0.7, "right"), "right")       # andere Achse nicht klar staerker: bleibt
        self.assertEqual(d(0.3, 0.9, "right"), "down")         # klar uebernommen: wechselt

    def _pump(self, pad: Any) -> tuple[Any, list[str]]:
        got: list[str] = []
        pump = vscommon.PadPump(pad, active=lambda: True)
        pump.key.connect(got.append)
        pump.tick()
        got.clear()
        return pump, got

    def test_quick_tap_not_lost(self) -> None:
        pad = _bare_pad()
        pump, got = self._pump(pad)
        pad._set("/dev/input/event9", "a", True)               # Druecken und Loslassen vor dem naechsten Durchlauf
        pad._set("/dev/input/event9", "a", False)
        pump.tick()
        self.assertEqual(got, ["a"])
        pump.tick()
        self.assertEqual(got, ["a"])                           # nicht doppelt

    def test_held_press_once(self) -> None:
        pad = _bare_pad()
        pump, got = self._pump(pad)
        pad._set("p", "a", True)
        pump.tick()
        pump.tick()
        self.assertEqual(got, ["a"])
        pad._set("p", "a", False)                              # los und gleich wieder gedrueckt, dazwischen kein Lauf
        pad._set("p", "a", True)
        pump.tick()
        self.assertEqual(got, ["a", "a"])

    def test_dpad_blocks_stick(self) -> None:
        pad = _bare_pad()
        pump, got = self._pump(pad)
        pad._set("p", "stickright", True)                      # Stick haengt leicht rechts, Steuerkreuz runter
        pad._set("p", "hatdown", True)
        pump.tick()
        self.assertEqual(got, ["down"])
        pad._set("p", "hatdown", False)
        pump.tick()
        self.assertEqual(got, ["down"])                        # Stick bleibt gesperrt, bis er zurueck ist
        pad._set("p", "stickright", False)
        pump.tick()
        pad._set("p", "stickright", True)
        pump.tick()
        self.assertEqual(got, ["down", "right"])
        pump.t.stop()


if __name__ == "__main__":
    unittest.main()
