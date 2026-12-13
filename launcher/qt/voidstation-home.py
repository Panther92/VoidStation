#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""
VoidStation Home (Qt)
---------------------
Startseite als natives Programm: Python + Qt 6 (PySide6, QML), im Live-System mit Installer.

Aufgaben dieses Programms (alles andere steht in qml/):
  * Fenster im Vollbild, Fenstertitel "VoidStation" (danach sucht der Launcher)
  * Verbindung zum Launcher (HTTP-API auf http://127.0.0.1:8765)
  * Texte aus web/i18n/*.json und Farben aus web/themes/*.css (auch Launcher und Player lesen sie)
  * Gamepad ueber evdev (python3-evdev), Symbole als SVG
  * Controller als Maus in Programmen (uinput): rechter Stick Zeiger, A/B (✕/○) Klicks, linker Stick scrollt, R3 umschalten
  * Bildschirmtastatur ueber Programmen (L2 oder L3 oder Eingabefeld im Browser): tippt per XTest, s. vsx11.type_text

Darstellung: Qt Quick zeichnet mit OpenGL direkt auf der Grafikkarte (auch mit dem NVIDIA-Treiber).
Ohne Render-Schnittstelle (/dev/dri/renderD*) oder mit VS_QT_SOFTWARE=1 zeichnet Qt per Software.
Test ohne Geraet: VS_API=http://127.0.0.1:8766 python3 voidstation-home.py  (z. B. mit tools/qt-preview.py)
"""
import glob
import json
import math
import os
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

T0 = time.monotonic()
HERE = Path(__file__).resolve().parent
WEB = Path(os.environ.get("VS_WEB") or HERE.parent / "web")
API = os.environ.get("VS_API", "http://127.0.0.1:8765").rstrip("/")
TITLE = "VoidStation"                     # muss zum Fenstertitel passen, den der Launcher sucht

if not glob.glob("/dev/dri/renderD*") or os.environ.get("VS_QT_SOFTWARE") == "1":
    os.environ.setdefault("QT_QUICK_BACKEND", "software")
os.environ.setdefault("QT_QPA_PLATFORM", "xcb")
# 1 Pixel = 1 Bildpunkt: Groessen rechnet die Oberflaeche selbst (Skalierung × Bildschirmhoehe), Xft.dpi
# (vom Launcher fuer andere Programme gesetzt) wuerde sonst alles ein zweites Mal vergroessern
os.environ["QT_ENABLE_HIGHDPI_SCALING"] = "0"
os.environ.pop("QT_SCALE_FACTOR", None)

# Updates packen alle Dateien mit festem Zeitstempel (reproduzierbarer Build: tar --mtime). Python prueft
# seinen Bytecode nur gegen Zeitstempel und Groesse – darum fuer icons.py & Co. keinen Bytecode, alte weg.
import shutil  # noqa: E402

sys.dont_write_bytecode = True
shutil.rmtree(HERE / "__pycache__", ignore_errors=True)
sys.path.insert(0, str(HERE))
sys.path.append(str(HERE.parent))               # vsx11
import vsx11  # noqa: E402
import vscommon  # noqa: E402
from vscommon import Gamepad, PadPump, VsBase, drop_stale_qml_cache, limit_arenas, PADMOUSE_NAME  # noqa: E402,F401

from PySide6.QtCore import (QTimer, QUrl, Signal, Slot)  # noqa: E402
from PySide6.QtGui import QCursor, QFontDatabase, QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlApplicationEngine  # noqa: E402
from PySide6.QtQuick import QQuickWindow  # noqa: E402,F401  (macht Fenster aus QML zu QQuickWindow)


vscommon.LOG_PREFIX = "home"
log = vscommon.log


# ---------------------------------------------------------------------------
#  Controller als Maus
# ---------------------------------------------------------------------------
class PadMouse:
    """Controller als Maus, solange ein Programm vorn ist (nicht die Startseite): rechter Stick bewegt den Zeiger
    (je weiter, desto schneller), untere Taste (Xbox A, PlayStation ✕) = Linksklick (halten zieht), rechte Taste
    (Xbox B, PlayStation ○) = Rechtsklick, linker Stick hoch/runter scrollt, R3 schaltet fuer das Programm um.
    L2 oder L3 (linken Stick druecken), jede Taste fuer sich, oeffnet bzw. schliesst die Bildschirmtastatur ueber dem
    Programm (nur wo die Maus an ist).
    Die Startseite bekommt die Tasten in dieser Zeit nicht (PadPump nur, wenn sie vorn ist). Von selbst an oder aus je nach Kachel (/api/front: "mouse"; Spiele
    und Emulatoren aus), ganz aus mit Einstellungen -> System ("padmouse"). Virtuelle Maus ueber /dev/uinput
    (Gruppe input, sysfix.sh) – kein eigenes Programm, kein Dienst. Laeuft in einem eigenen Thread mit 100 Hz,
    solange am Controller etwas ausgelenkt oder gedrueckt ist; in Ruhe schlaeft er, bis sich etwas aendert
    (Gamepad.wait_change). Fenstermanager und Launcher fragt er nur, waehrend am Controller etwas passiert."""
    NAME = PADMOUSE_NAME
    DEAD = 0.20                    # Totzone der Sticks (driftende Sticks bewegen nichts), rund gemessen
    SCROLL_DEAD = 0.35
    # Tempo: Bildhoehen je Sekunde bei vollem Ausschlag (gleich empfunden bei 720p, 1080p und 4K). Die Kurve
    # (Ausschlag hoch CURVE) laesst kleine Ausschlaege sehr langsam, fuer Knoepfe; voll ausgelenkt startet der
    # Zeiger mit RAMP_MIN des Tempos und erreicht es erst nach RAMP_S Sekunden (zum Zielen nicht zu schnell,
    # fuer weite Wege trotzdem flott). R2 gehalten: Feinmodus mit FINE des Tempos.
    SPEED = 1.35
    CURVE = 2.6
    RAMP_MIN, RAMP_S, RAMP_FROM, RAMP_AT = 0.55, 0.6, 0.7, 0.9
    FINE = 0.35

    def __init__(self, pad, notify, keyboard=None):
        self.pad, self.notify = pad, notify     # notify(an: bool) – Hinweis ueber dem Programm (R3)
        self.keyboard = keyboard or (lambda: None)   # L2 oder L3: Bildschirmtastatur ueber dem Programm auf/zu
        self.kbd_prev = set()                          # davon im letzten Takt gehalten
        self.kbd_t = 0.0                               # letztes Auf/Zu: analoge L2-Achsen zittern an der Schwelle
        self.home_wins = set()     # Fenster der Startseite (setzt der Qt-Thread)
        self.screen_w = 1920       # Breite des Bildschirms (setzt der Qt-Thread)
        self.screen_h = 1080       # Hoehe des Bildschirms (setzt der Qt-Thread), bestimmt die Geschwindigkeit
        self.ramp = 0.0            # 0…1: wie lange der Stick schon voll ausgelenkt ist (Beschleunigung)
        self.ui: Any = None        # evdev.UInput, beim ersten Gebrauch angelegt
        self.broken = False
        self.override = {}         # Kachel (bzw. Fenster) -> per R3 gewaehlt, gilt bis zum Neustart der Startseite
        self.act, self.act_t = None, 0.0
        self.front, self.front_for, self.front_t = None, None, 0.0
        self.r3_prev = False
        self.last_on = True
        self.btn = {"left": False, "right": False}
        self.paused = False        # heisse Ecke oder Tastatur offen: Controller bedient sie, nicht die Maus
        # Tasten, die schon gedrueckt waren, bevor die Maus zustaendig wurde (z. B. A zum Starten der Kachel):
        # zaehlen erst nach dem Loslassen, sonst klickte der Start gleich ins Programm
        self.held_off = set()
        self.acc = [0.0, 0.0, 0.0]               # Reste fuer x, y, Rad (ganze Schritte gehen raus)
        try:
            import evdev  # noqa: F401
        except ImportError:
            return
        threading.Thread(target=self._run, daemon=True).start()

    @staticmethod
    def active_window():
        return vsx11.active_window()

    @staticmethod
    def fetch_front():
        try:
            with urllib.request.urlopen(API + "/api/front", timeout=3) as r:
                return json.loads(r.read().decode())
        except (OSError, ValueError):
            return None

    def decide(self, now):
        """(Schluessel, an) fuer das Programm vorn, None = Startseite vorn bzw. Controller-Maus ganz aus."""
        if now - self.act_t > (0.25 if self.last_on else 1.5):    # im Spiel (aus) seltener nachsehen
            self.act, self.act_t = self.active_window(), now
        if not self.act or self.act in self.home_wins:
            return None
        if self.front_for != self.act or now - self.front_t > 5:
            self.front, self.front_for, self.front_t = self.fetch_front(), self.act, now
        f = self.front or {}
        if f.get("padmouse") is False:
            return None
        key = f.get("id") or ("win", self.act)
        self.last_on = self.override.get(key, f.get("mouse", True) is not False)
        return key, self.last_on

    def _device(self):
        if self.ui is None and not self.broken:
            from evdev import UInput, ecodes as E
            try:
                self.ui = UInput({E.EV_KEY: [E.BTN_LEFT, E.BTN_RIGHT, E.BTN_MIDDLE],
                                  E.EV_REL: [E.REL_X, E.REL_Y, E.REL_WHEEL]}, name=self.NAME)
                log("Controller-Maus bereit")
            except OSError as e:
                self.broken = True
                log("Controller-Maus nicht moeglich (/dev/uinput):", e)
        return self.ui

    def _buttons(self, left, right):
        from evdev import ecodes as E
        changed = False
        for name, want, code in (("left", left, E.BTN_LEFT), ("right", right, E.BTN_RIGHT)):
            if self.btn[name] != want:
                self.btn[name] = want
                if self.ui:
                    self.ui.write(E.EV_KEY, code, 1 if want else 0)
                    changed = True
        return changed

    def release(self):
        if self._buttons(False, False):
            self.ui.syn()
        self.acc = [0.0, 0.0, 0.0]
        self.ramp = 0.0

    def moving(self, st):
        """Rechter Stick ausserhalb der (runden) Totzone?"""
        return math.hypot(st["rx"], st["ry"]) > self.DEAD

    def step(self, st, now, dt):
        """Ein Takt: Zustand der Sticks/Tasten -> Mausereignisse. Rueckgabe: ob etwas geschrieben wurde."""
        from evdev import ecodes as E
        held = {k for k in ("a", "b") if st[k]}
        kbd = {k for k in ("lt", "l3") if st.get(k)}
        kbd_new = bool(kbd - self.kbd_prev) and now - self.kbd_t > 0.3   # L2 oder L3 gerade gedrueckt (jede fuer sich)
        if kbd_new:
            self.kbd_t = now
        if self.paused:
            # A, mit dem in der Ecke bzw. auf der Tastatur ausgeloest wurde, klickt nach dem Schliessen nicht ins Programm
            self.held_off |= held
            if kbd_new:                                # Tastatur offen: L2 oder L3 macht sie wieder zu
                self.keyboard()
            self.kbd_prev = kbd
            self.release()
            return False
        busy = (self.moving(st) or abs(st["ly"]) > self.SCROLL_DEAD
                or st["r3"] or kbd or st["a"] or st["b"] or any(self.btn.values()))
        self.held_off &= held                         # losgelassen: zaehlt beim naechsten Druck wieder
        if not busy:
            self.r3_prev = False
            self.kbd_prev = set()
            self.act_t = 0.0                          # nach einer Pause zuerst nachsehen, was vorn ist
            return False
        d = self.decide(now)
        if d is None:
            self.held_off |= held
            self.release()
            self.r3_prev = st["r3"]
            return False
        key, on = d
        if st["r3"] and not self.r3_prev:
            on = not on
            self.override[key] = on
            log("Controller-Maus", "an" if on else "aus", "fuer", key)
            self.notify(on)
        self.r3_prev = st["r3"]
        if not on or not self._device():
            self.held_off |= held
            self.kbd_prev = kbd
            self.release()
            return False
        if kbd_new:
            log("Controller-Maus:", " + ".join(sorted(kbd)).upper().replace("LT", "L2"), "-> Bildschirmtastatur fuer", key)
            self.keyboard()
        self.kbd_prev = kbd
        wrote = False
        x, y = st["rx"], st["ry"]
        m = min(1.0, math.hypot(x, y))
        if m <= self.DEAD:
            self.acc[0] = self.acc[1] = 0.0
            self.ramp = 0.0
        else:
            v = ((m - self.DEAD) / (1 - self.DEAD)) ** self.CURVE
            # Anlaufen: ab RAMP_FROM Ausschlag zunehmend gebremst (bei RAMP_AT voll), solange der Stick dort noch
            # nicht RAMP_S lang steht – stetig, das Tempo springt beim Weiterdruecken also nie zurueck
            w = max(0.0, min(1.0, (m - self.RAMP_FROM) / (self.RAMP_AT - self.RAMP_FROM)))
            self.ramp = min(1.0, self.ramp + dt / self.RAMP_S) if w > 0 else 0.0
            v *= 1 - (1 - self.RAMP_MIN) * (1 - self.ramp) * w
            speed = self.screen_h * self.SPEED * v * (self.FINE if st.get("rt") else 1.0)   # Pixel je Sekunde
            for i, n, code in ((0, x, E.REL_X), (1, y, E.REL_Y)):
                self.acc[i] += n / m * speed * dt     # Richtung wie der Stick, auch schraeg gleich schnell
                step = int(self.acc[i])
                if step:
                    self.acc[i] -= step
                    self.ui.write(E.EV_REL, code, step)
                    wrote = True
        n = st["ly"]
        if abs(n) > self.SCROLL_DEAD:                 # Stick hoch = nach oben scrollen, 4 bis 16 Raststufen/s
            v = (abs(n) - self.SCROLL_DEAD) / (1 - self.SCROLL_DEAD)
            self.acc[2] += (-1 if n > 0 else 1) * (4 + 12 * v * v) * dt
            step = int(self.acc[2])
            if step:
                self.acc[2] -= step
                self.ui.write(E.EV_REL, E.REL_WHEEL, step)
                wrote = True
        else:
            self.acc[2] = 0.0
        wrote = self._buttons("a" in held - self.held_off, "b" in held - self.held_off) or wrote
        if wrote:
            self.ui.syn()
        return wrote

    def idle(self, st):
        """Nichts ausgelenkt, nichts gedrueckt, keine Maustaste gehalten: kein Takt noetig."""
        return not (self.moving(st) or abs(st["ly"]) > self.SCROLL_DEAD
                    or st["r3"] or st["l3"] or st["lt"] or st["a"] or st["b"] or any(self.btn.values()))

    def _run(self):
        last = time.monotonic()
        while True:
            st = self.pad.mouse_state()
            now = time.monotonic()
            dt, last = min(now - last, 0.05), now
            try:
                self.step(st, now, dt)
            except Exception as e:  # noqa: BLE001  – die Startseite darf daran nicht haengen
                log("Controller-Maus:", e)
                time.sleep(1)
            if self.idle(st):
                self.pad.wait_change()           # schlafen bis zur naechsten Aenderung am Controller
                last = time.monotonic()          # die Pause zaehlt nicht als Bewegungszeit
            else:
                time.sleep(0.01)


class FieldWatch:
    """Eingabefelder in Firefox: Die Erweiterung VoidStation-Tastatur meldet sie dem Launcher, hier wartet ein Thread
    darauf (GET /api/osk/wait, bis zu 25 s offen, kehrt bei jeder Meldung sofort zurueck) und reicht sie an die
    Oberflaeche weiter. Kein Takt, solange nichts passiert. Der Stand beim Start der Startseite ist alt und zaehlt nicht."""

    def __init__(self, emit):
        self.emit = emit
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self):
        seq = -1
        while True:
            try:
                with urllib.request.urlopen(f"{API}/api/osk/wait?seq={seq}", timeout=40) as r:
                    st = json.loads(r.read().decode())
            except (OSError, ValueError):
                time.sleep(3)                    # Launcher startet gerade neu o. ae.
                continue
            new = int(st.get("seq", 0))
            if seq >= 0 and new != seq and st.get("ev"):
                self.emit(st)
            seq = new


# ---------------------------------------------------------------------------
#  Verbindung zur Oberflaeche
# ---------------------------------------------------------------------------
class Vs(VsBase):
    """Bruecke der Startseite: dazu Controller-Maus-Hinweis, heisse Ecke, Tastatur ueber Programmen, Zeitzonen
    (Installer), Neustart."""
    padMouse = Signal(bool)                     # Controller-Maus per R3 an/aus (Hinweis ueber dem Programm)
    padKeyboard = Signal()                      # L2 oder L3 in einem Programm: Bildschirmtastatur auf/zu
    oskField = Signal("QVariantMap")            # Eingabefeld in Firefox angewaehlt/verlassen (FieldWatch)
    corner_on = False                           # heisse Ecke offen
    kbd_on = False                              # Bildschirmtastatur ueber einem Programm offen
    key_timer = None

    @Slot(str, result=str)
    def tzTime(self, tz):
        """Uhrzeit in einer Zeitzone (fuer die Auswahl im Installer), im Format der Sprache."""
        try:
            from datetime import datetime
            from zoneinfo import ZoneInfo
            t = datetime.now(ZoneInfo(tz))
        except Exception:  # noqa: BLE001
            return ""
        if str(self._strings.get("fmt.clock", "24")) != "12":     # 24 h ausser in Sprachen mit fmt.clock 12 (en)
            return t.strftime("%H:%M")
        return t.strftime("%I:%M %p").lstrip("0")

    @Slot(str, result=bool)
    def padDown(self, key):
        """Wird diese Gamepad-Taste gerade gehalten? (Installieren: A halten)"""
        return self.pad is not None and key in self.pad.pressed()

    @Slot(result=bool)
    def homeInFront(self):
        """Steht laut Fenstermanager (_NET_ACTIVE_WINDOW) ein Fenster der Startseite vorn? Qt haelt sich auf manchen
        Geraeten weiter fuer aktiv, obwohl ein Programm vorn ist (NiPoGi, FreeTube als Flatpak: Fokus ueber
        WM_TAKE_FOCUS) – die heisse Ecke fragt darum im Zweifel den X-Server. Nur bei Zeiger in der Ecke."""
        act = vsx11.active_window()
        if not act:
            return True                                  # unklar: lieber kein Feld ueber der Startseite
        return act in {int(w.winId()) for w in QGuiApplication.topLevelWindows()}

    @staticmethod
    def _corner(top_left):
        """Steht der Mauszeiger in der Ecke eines Bildschirms? Dann [g, True], sonst [g, False] bzw. None.

        Getroffen ist die Ecke, wenn der Zeiger
          - am waagerechten Rand liegt und nicht weiter als `reach` von der senkrechten Kante weg ist, oder
          - am senkrechten Rand liegt und nicht weiter als `reach` von der waagerechten Kante weg ist, oder
          - in einem kleinen Quadrat (`core`) direkt in der Ecke steht.
        Am Rand bleibt der Zeiger von selbst haengen – man muss also nur grob in die Ecke schieben, nicht
        genau das letzte Pixel treffen. Die Streifen liegen nur auf der aeussersten Pixelreihe (`edge`), dort
        liegen keine Player-Knoepfe (Vollbild & Co. sitzen ein Stueck vom Rand weg); das Quadrat bleibt
        deshalb nur so gross wie noetig. Alle Masse haengen an der kurzen Bildschirmseite (720p, 1080p und 4K gleich gross
        empfunden). VS_CORNER=<Prozent> aendert `reach` (Standard 20 % der kurzen Seite, 0 = nur das Quadrat)."""
        pos = QCursor.pos()
        scr = QGuiApplication.screenAt(pos)
        if scr is None:
            return None
        g = scr.geometry()
        short = max(1, min(g.width(), g.height()))
        try:
            pct = float(os.environ.get("VS_CORNER", "20"))
        except ValueError:
            pct = 20.0
        reach = short * max(0.0, min(pct, 50.0)) / 100      # 720p: 144 px · 1080p: 216 px · 2160p: 432 px
        edge = max(2, round(short * 0.01))                   # 720p: 7 px · 1080p: 11 px · 2160p: 22 px
        core = max(edge, round(short * 0.05))                # 720p: 36 px · 1080p: 54 px · 2160p: 108 px
        dx = pos.x() - g.left() if top_left else g.right() - pos.x()
        dy = pos.y() - g.top() if top_left else g.bottom() - pos.y()
        if dx < 0 or dy < 0:
            return [g, False]
        return [g, bool((dx < core and dy < core) or (dy < edge and dx <= reach) or (dx < edge and dy <= reach))]

    @Slot(result="QVariantList")
    def cornerHit(self):
        """Heisse Ecke unten rechts: [rechte Kante, untere Kante] des Bildschirms oder [] (Anfrage beim X-Server,
        geht also auch, wenn ein anderes Programm vorn ist)."""
        c = self._corner(False)
        return [c[0].right(), c[0].bottom()] if c and c[1] else []

    @Slot(result="QVariantList")
    def musicHit(self):
        """Heisse Ecke oben links (Musik): [linke Kante, obere Kante] des Bildschirms oder []."""
        c = self._corner(True)
        return [c[0].left(), c[0].top()] if c and c[1] else []

    @Slot(bool)
    def cornerInput(self, on):
        """Eine heisse Ecke ist auf bzw. zu: Solange sie offen ist, bedienen Steuerkreuz und Pfeiltasten die Ecke.
        Weil sie keinen Fokus nimmt, kommen die Eingaben direkt vom Geraet bzw. X-Server."""
        if on == self.corner_on:
            return
        self.corner_on = on
        self._inputs()
        vsx11.grab_keys(on)
        if self.key_timer is None:
            self.key_timer = QTimer(self)
            self.key_timer.setInterval(30)
            self.key_timer.timeout.connect(self._corner_keys)
        if on:
            self.key_timer.start()
        else:
            self.key_timer.stop()

    @Slot(bool)
    def kbdInput(self, on):
        """Bildschirmtastatur ueber einem Programm auf bzw. zu: Der Controller bedient solange die Tastatur (das
        Programm bekommt ihn nicht, die Controller-Maus ruht). Die echte Tastatur bleibt beim Programm."""
        if on == self.kbd_on:
            return
        self.kbd_on = on
        self._inputs()
        if not on:
            vsx11.type_reset()

    def _inputs(self):
        busy = self.corner_on or self.kbd_on
        self.pad.grab(busy)
        self.mouse.paused = busy
        self.pad.changed.set()                   # Controller-Maus: Pause sofort uebernehmen
        self.padOwnerChanged.emit()              # PadPump: ist jetzt fuer Ecke bzw. Tastatur zustaendig (oder nicht mehr)

    @Slot(str)
    def kbdType(self, text):
        """Zeichen an das Programm vorn schicken (wie eine echte Tastatur)."""
        vsx11.type_text(text)

    @Slot(str)
    def kbdTap(self, name):
        """Sondertaste an das Programm vorn: BackSpace, Tab, Return, Left, Right …"""
        vsx11.tap(name)

    @Slot()
    def kbdTyped(self):
        """In einem Programm wurde auf einer echten Tastatur getippt (Firefox-Erweiterung): wie Tippen auf der Startseite."""
        if not self._kbd_typing:
            self._kbd_typing = True
            self.kbdChanged.emit()

    @Slot(result=float)
    def kbdIdle(self):
        """Sekunden seit dem letzten eigenen Tastendruck (Unterscheidung von der echten Tastatur)."""
        t = vsx11.last_typed()
        return 1e9 if not t else time.monotonic() - t

    def _corner_keys(self):
        for k in vsx11.poll_keys():
            self.padKey.emit(k)

    @Slot(result="QVariantList")
    def cursorScreen(self):
        """[x, y, Breite, Hoehe] des Bildschirms, auf dem der Mauszeiger steht (Hinweise ueber Programmen)."""
        scr = QGuiApplication.screenAt(QCursor.pos()) or QGuiApplication.primaryScreen()
        g = scr.geometry()
        return [g.x(), g.y(), g.width(), g.height()]

    @Slot()
    def restart(self):
        """Neu starten (z. B. nach Sprachwechsel), home.sh wuerde es sonst auch tun."""
        os.execv(sys.executable, [sys.executable] + sys.argv)


def main():
    limit_arenas()
    QGuiApplication.setApplicationName("voidstation")
    QGuiApplication.setApplicationDisplayName(TITLE)
    QGuiApplication.setDesktopFileName("voidstation")
    app = QGuiApplication(sys.argv)
    drop_stale_qml_cache()                       # vor dem ersten Laden von QML
    families = set(QFontDatabase.families())
    for fam in ("Noto Sans", "DejaVu Sans"):
        if fam in families:
            f = app.font()
            f.setFamily(fam)
            app.setFont(f)
            break
    vs = Vs()
    vs.pad = Gamepad()
    pump = PadPump(vs.pad, active=lambda: QGuiApplication.focusWindow() is not None or vs.corner_on or vs.kbd_on,
                   absorb=True)
    vs.attach_pump(pump)
    vs.mouse = PadMouse(vs.pad, vs.padMouse.emit, vs.padKeyboard.emit)
    FieldWatch(vs.oskField.emit)

    def mouse_info():                            # Fenster der Startseite + Bildschirmbreite fuer die Controller-Maus
        vs.mouse.home_wins = {int(w.winId()) for w in QGuiApplication.topLevelWindows()}
        scr = QGuiApplication.primaryScreen()
        if scr is not None:
            vs.mouse.screen_w = scr.geometry().width()
            vs.mouse.screen_h = scr.geometry().height()
    mouse_timer = QTimer()
    mouse_timer.timeout.connect(mouse_info)
    mouse_timer.start(1000)

    engine = QQmlApplicationEngine()
    vs.engine = engine
    engine.addImportPath(str(HERE / "qml"))
    engine.rootContext().setContextProperty("vs", vs)
    engine.rootContext().setContextProperty("vsTitle", TITLE)
    engine.rootContext().setContextProperty("vsApi", API)
    engine.rootContext().setContextProperty("vsLogo", QUrl.fromLocalFile(str(WEB / "logo.png")).toString())
    engine.rootContext().setContextProperty("vsDemo", os.environ.get("VS_DEMO") == "1")
    size = os.environ.get("VS_SIZE", "")                 # Tests: z. B. 1920x1080 (sonst ganzer Bildschirm)
    w, _, h = size.partition("x")
    engine.rootContext().setContextProperty("vsW", int(w) if w.isdigit() else 0)
    engine.rootContext().setContextProperty("vsH", int(h) if h.isdigit() else 0)
    engine.load(QUrl.fromLocalFile(str(HERE / "qml" / "Main.qml")))
    if not engine.rootObjects():
        log("QML konnte nicht geladen werden")
        sys.exit(1)
    log(f"Startseite bereit nach {time.monotonic() - T0:.2f} s ({os.environ.get('QT_QUICK_BACKEND') or 'GPU'})")
    # Nur fuer Tests (tools/qt-preview.py): Gamepad-Druecke abspielen, Bildschirmfotos speichern
    #   VS_KEYS="right,right,a,shot:radio.png,b"  (w = kurz warten), VS_SCREENSHOT=datei.png zum Schluss
    steps = [k for k in os.environ.get("VS_KEYS", "").split(",") if k]
    shot = os.environ.get("VS_SCREENSHOT")
    if steps or shot:
        win = engine.rootObjects()[0]
        gap = int(os.environ.get("VS_KEYS_GAP", "450"))
        t = int(os.environ.get("VS_SCREENSHOT_DELAY", "2500"))
        from PySide6.QtCore import QEvent, Qt
        from PySide6.QtGui import QKeyEvent

        def press(name):                                  # k:Return, k:Escape, k:Left …, t:Text, c:x:y (Mausklick)
            if name == "kbdpad":                          # wie L2/L3 in einem Programm: Tastatur ueber Programmen
                vs.padKeyboard.emit()
                return
            if name == "osk":                             # Bildschirmtastatur fuer das erste Eingabefeld oeffnen
                from PySide6.QtCore import Q_ARG, QMetaObject
                items, todo = [], [win.contentItem()]
                while todo:
                    it = todo.pop()
                    items.append(it)
                    todo.extend(it.childItems())
                fld = next((i for i in items if i.metaObject().className().startswith("Field_QMLTYPE")), None)
                host = next((i for i in items if i.metaObject().indexOfMethod("openOsk(QVariant)") >= 0), None)
                if fld is not None and host is not None:
                    QMetaObject.invokeMethod(host, "openOsk", Q_ARG("QVariant", fld))
                return
            if name.startswith("m:"):                     # m:x:y – Maus nur bewegen
                from PySide6.QtCore import QPointF
                from PySide6.QtGui import QMouseEvent
                pos = QPointF(*(float(v) for v in name[2:].split(":")))
                QGuiApplication.sendEvent(win, QMouseEvent(QEvent.MouseMove, pos, pos, Qt.NoButton, Qt.NoButton, Qt.NoModifier))
                return
            if name.startswith("c:"):
                from PySide6.QtCore import QPointF
                from PySide6.QtGui import QMouseEvent
                pos = QPointF(*(float(v) for v in name[2:].split(":")))
                for typ in (QEvent.MouseMove, QEvent.MouseButtonPress, QEvent.MouseButtonRelease):
                    btn = Qt.NoButton if typ == QEvent.MouseMove else Qt.LeftButton
                    QGuiApplication.sendEvent(win, QMouseEvent(typ, pos, pos, btn, Qt.LeftButton if typ == QEvent.MouseButtonPress else Qt.NoButton, Qt.NoModifier))
                return
            if name.startswith("t:"):
                for ch in name[2:]:
                    for typ in (QEvent.KeyPress, QEvent.KeyRelease):
                        QGuiApplication.sendEvent(win, QKeyEvent(typ, 0, Qt.NoModifier, ch))
                return
            if name.startswith(("kd:", "ku:")):                  # Taste nur druecken / nur loslassen (halten)
                key = getattr(Qt, "Key_" + name[3:])
                QGuiApplication.sendEvent(win, QKeyEvent(QEvent.KeyPress if name[1] == "d" else QEvent.KeyRelease, key, Qt.NoModifier))
                return
            key = getattr(Qt, "Key_" + name[2:])
            for typ in (QEvent.KeyPress, QEvent.KeyRelease):
                QGuiApplication.sendEvent(win, QKeyEvent(typ, key, Qt.NoModifier))
        for k in steps:
            if k.startswith(("k:", "t:", "c:", "m:", "kd:", "ku:")) or k in ("osk", "kbdpad"):
                QTimer.singleShot(t, lambda k=k: press(k))
            elif k.startswith("shot:"):
                QTimer.singleShot(t, lambda f=k[5:]: win.grabWindow().save(f))
            elif k != "w":
                QTimer.singleShot(t, lambda k=k: vs.padKey.emit(k))
            t += gap
        if shot:
            QTimer.singleShot(t + 600, lambda: (win.grabWindow().save(shot), app.quit()))
        else:
            QTimer.singleShot(t + 600, app.quit)
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
