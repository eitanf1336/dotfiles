import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

// Helper that takes the monitor's actual light down as well as painting it
// black. An opaque black overlay still leaves the backlight at full, so the
// panel glows dark grey; screen-dark drops the laptop backlight or the
// monitor's own DDC/CI brightness to zero. It is spawned, never waited on:
// a DDC conversation takes a second or two and the overlay must be instant.
// A DisplayLink screen answers neither, so there it is a no-op and the black
// pixels are the floor.
const SCREEN_DARK = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'screen-dark']);

function screenDark(args) {
    try {
        if (!GLib.file_test(SCREEN_DARK, GLib.FileTest.IS_EXECUTABLE))
            return;
        Gio.Subprocess.new([SCREEN_DARK, ...args], Gio.SubprocessFlags.NONE);
    } catch (e) {
        logError(e, 'Blackout Screen: screen-dark failed');
    }
}

// Session D-Bus API so code can do exactly what Super+B does, on any monitor,
// without a key press. Exported on the shell's own bus name:
//   gdbus call --session --dest org.gnome.Shell \
//     --object-path /org/gnome/Shell/Extensions/BlackoutScreen \
//     --method org.gnome.Shell.Extensions.BlackoutScreen.On 1
// The CLI wrapper is ~/.local/bin/blackout-screens. An index of -1 means the
// monitor under the pointer (what the keybinding acts on). On/Off/Toggle
// return whether that monitor is black afterwards; AllOn/AllOff return how
// many monitors changed. Status rows: index, connector(s), display name,
// x, y, width, height, black.
const DBUS_PATH = '/org/gnome/Shell/Extensions/BlackoutScreen';
const DBUS_IFACE = `
<node>
  <interface name="org.gnome.Shell.Extensions.BlackoutScreen">
    <method name="On">
      <arg type="i" direction="in" name="index"/>
      <arg type="b" direction="out" name="black"/>
    </method>
    <method name="Off">
      <arg type="i" direction="in" name="index"/>
      <arg type="b" direction="out" name="black"/>
    </method>
    <method name="Toggle">
      <arg type="i" direction="in" name="index"/>
      <arg type="b" direction="out" name="black"/>
    </method>
    <method name="AllOn">
      <arg type="i" direction="out" name="changed"/>
    </method>
    <method name="AllOff">
      <arg type="i" direction="out" name="changed"/>
    </method>
    <method name="Status">
      <arg type="a(issiiiib)" direction="out" name="monitors"/>
    </method>
  </interface>
</node>`;

// Toggle an opaque black overlay over the monitor the pointer is currently on.
// On Wayland (GNOME/Mutter) a normal app cannot pin itself on top of a chosen
// output, so the blackout is drawn as a Shell overlay actor, the same
// technique used by the DisplayLink Night Light extension.
export default class BlackoutScreen extends Extension {
    enable() {
        this._settings = this.getSettings();
        this._overlays = new Map(); // monitor index -> St.Widget
        this._unredirectDisabled = false;

        // If the monitor layout changes, indices become invalid: drop every
        // overlay so we never leave an orphan covering the wrong output.
        this._monitorsChangedId =
            Main.layoutManager.connect('monitors-changed', () => this._clearAll());

        // Let any fullscreen window (Sunrise Alarm, a video, a game) punch
        // through a blackout: as soon as a monitor enters fullscreen, drop its
        // overlay so the fullscreen content is actually visible. Without this,
        // blacking out a screen would hide e.g. the sunrise light behind the
        // overlay while its audio still played.
        this._fullscreenId =
            global.display.connect('in-fullscreen-changed', () => this._syncFullscreen());

        Main.wm.addKeybinding(
            'toggle-blackout',
            this._settings,
            Meta.KeyBindingFlags.NONE,
            Shell.ActionMode.ALL,
            () => this._toggle());

        // Wrapped in a try so a bus that refuses the export can never stop the
        // keybinding itself from working.
        try {
            this._dbus = Gio.DBusExportedObject.wrapJSObject(DBUS_IFACE, this);
            this._dbus.export(Gio.DBus.session, DBUS_PATH);
        } catch (e) {
            logError(e, 'Blackout Screen: could not export the D-Bus interface');
            this._dbus = null;
        }
    }

    disable() {
        if (this._dbus) {
            try {
                this._dbus.unexport();
            } catch (e) {
                logError(e, 'Blackout Screen: D-Bus unexport failed');
            }
            this._dbus = null;
        }

        Main.wm.removeKeybinding('toggle-blackout');

        if (this._monitorsChangedId) {
            Main.layoutManager.disconnect(this._monitorsChangedId);
            this._monitorsChangedId = null;
        }

        if (this._fullscreenId) {
            global.display.disconnect(this._fullscreenId);
            this._fullscreenId = null;
        }

        this._clearAll();
        this._settings = null;
    }

    _syncFullscreen() {
        // Clear the blackout on any monitor that now has a fullscreen window.
        for (const idx of [...this._overlays.keys()]) {
            if (global.display.get_monitor_in_fullscreen(idx)) {
                this._overlays.get(idx).destroy();
                this._overlays.delete(idx);
                const m = Main.layoutManager.monitors[idx];
                if (m)
                    screenDark(['--at', `${m.x},${m.y}`, 'off']);
            }
        }
        this._syncUnredirect();
    }

    // Mutter bypasses the compositor for a window that covers its whole monitor
    // and is opaque (Chrome app windows maximised on a monitor with no panel or
    // dock are the usual case). While that happens the window's buffer goes
    // straight to the output, so Shell overlay actors on that monitor are never
    // painted: the blackout would be created, swallow the pointer, and still
    // look like nothing happened. Holding unredirect off for as long as any
    // overlay exists forces the compositor back into the path.
    _syncUnredirect() {
        const wanted = this._overlays.size > 0;
        if (wanted === this._unredirectDisabled)
            return;

        const compositor = global.compositor;
        if (compositor?.disable_unredirect) {
            if (wanted)
                compositor.disable_unredirect();
            else
                compositor.enable_unredirect();
        } else if (Meta.disable_unredirect_for_display) {
            // Shell 45 and earlier.
            if (wanted)
                Meta.disable_unredirect_for_display(global.display);
            else
                Meta.enable_unredirect_for_display(global.display);
        } else {
            return;
        }

        this._unredirectDisabled = wanted;
    }

    // A live blackout is an overlay that is still parented. An overlay that
    // lost its parent is a stale bookkeeping entry, not a blackout.
    _isBlack(idx) {
        const overlay = this._overlays.get(idx);
        return Boolean(overlay && overlay.get_parent());
    }

    // Black out monitor idx. Returns true if it changed something.
    _blackout(idx) {
        const existing = this._overlays.get(idx);
        if (existing) {
            if (existing.get_parent())
                return false; // already black
            // Stale entry: drop it and build a fresh overlay, so a request
            // never turns into a silent no-op.
            this._overlays.delete(idx);
        }

        const monitor = Main.layoutManager.monitors[idx];
        if (!monitor)
            return false;

        const overlay = new St.Widget({
            style: 'background-color: #000000;',
            reactive: true, // swallow pointer input so the screen acts "off"
            can_focus: false,
            track_hover: false,
            x: monitor.x,
            y: monitor.y,
            width: monitor.width,
            height: monitor.height,
        });

        // Absorb pointer events on this monitor rather than letting them reach
        // the now-invisible windows underneath.
        const swallow = () => Clutter.EVENT_STOP;
        overlay.connect('button-press-event', swallow);
        overlay.connect('button-release-event', swallow);
        overlay.connect('scroll-event', swallow);

        Main.layoutManager.uiGroup.add_child(overlay);
        Main.layoutManager.uiGroup.set_child_above_sibling(overlay, null);

        this._overlays.set(idx, overlay);
        screenDark(['--at', `${monitor.x},${monitor.y}`, 'on']);
        this._syncUnredirect();
        return true;
    }

    // Restore monitor idx. Returns true if it changed something.
    _restore(idx) {
        const existing = this._overlays.get(idx);
        if (!existing)
            return false;

        this._overlays.delete(idx);
        if (!existing.get_parent()) {
            // Stale entry: nothing was visible, just forget it.
            this._syncUnredirect();
            return false;
        }

        existing.destroy();
        const m = Main.layoutManager.monitors[idx];
        if (m)
            screenDark(['--at', `${m.x},${m.y}`, 'off']);
        this._syncUnredirect();
        return true;
    }

    _toggle() {
        // Monitor under the pointer == "the screen you're on".
        const idx = global.display.get_current_monitor();
        if (idx < 0)
            return;

        if (this._isBlack(idx))
            this._restore(idx);
        else
            this._blackout(idx);
    }

    _clearAll() {
        const had = this._overlays.size > 0;
        for (const overlay of this._overlays.values())
            overlay.destroy();
        this._overlays.clear();
        // The monitor layout may already have changed under us, so a position
        // would no longer resolve: restore by what was actually dimmed.
        if (had)
            screenDark(['restore-all']);
        this._syncUnredirect();
    }

    // -1 means the monitor under the pointer. Throws (a D-Bus error for the
    // caller) on an index that does not exist.
    _resolveIndex(idx) {
        if (idx === -1)
            idx = global.display.get_current_monitor();
        if (!Number.isInteger(idx) || idx < 0 || idx >= Main.layoutManager.monitors.length)
            throw new Error(`no monitor with index ${idx} (have ${Main.layoutManager.monitors.length})`);
        return idx;
    }

    // monitor index -> {connectors: [...], names: [...]}, best effort: any
    // API that is missing on this Mutter just leaves the fields empty.
    _monitorInfo() {
        const info = new Map();
        try {
            const mm = global.backend.get_monitor_manager();
            for (const lm of mm.get_logical_monitors?.() ?? []) {
                for (const mon of lm.get_monitors?.() ?? []) {
                    const connector = mon.get_connector?.() ?? '';
                    if (!connector)
                        continue;
                    const idx = mm.get_monitor_for_connector(connector);
                    if (idx < 0)
                        continue;
                    if (!info.has(idx))
                        info.set(idx, {connectors: [], names: []});
                    const entry = info.get(idx);
                    entry.connectors.push(connector);
                    const name = mon.get_display_name?.() ?? '';
                    if (name)
                        entry.names.push(name);
                }
            }
        } catch (e) {
            logError(e, 'Blackout Screen: could not read monitor connectors');
        }
        return info;
    }

    // ---- D-Bus methods ----

    On(idx) {
        idx = this._resolveIndex(idx);
        this._blackout(idx);
        return this._isBlack(idx);
    }

    Off(idx) {
        idx = this._resolveIndex(idx);
        this._restore(idx);
        return this._isBlack(idx);
    }

    Toggle(idx) {
        idx = this._resolveIndex(idx);
        if (this._isBlack(idx))
            this._restore(idx);
        else
            this._blackout(idx);
        return this._isBlack(idx);
    }

    AllOn() {
        let changed = 0;
        for (const m of Main.layoutManager.monitors) {
            if (this._blackout(m.index))
                changed++;
        }
        return changed;
    }

    AllOff() {
        let changed = 0;
        for (const idx of [...this._overlays.keys()]) {
            if (this._restore(idx))
                changed++;
        }
        return changed;
    }

    Status() {
        const info = this._monitorInfo();
        return Main.layoutManager.monitors.map(m => {
            const i = info.get(m.index) ?? {connectors: [], names: []};
            return [
                m.index,
                i.connectors.join(','),
                i.names.join(','),
                m.x, m.y, m.width, m.height,
                this._isBlack(m.index),
            ];
        });
    }
}
