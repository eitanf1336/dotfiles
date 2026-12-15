// Live install of the Ctrl+Super+B "blank the hovered terminal" key into the
// RUNNING shell, for the session in which the extension change has not loaded
// yet (extensions never hot-reload here). Sent through org.gnome.Shell.Eval,
// whose direct eval sees shellDBus.js's module scope (Main). Idempotent. At
// the next login the extension itself owns the key and this is not needed.
(() => {
    const {St, Gio, GLib, Meta, Shell} = imports.gi;
    const NAME = 'blank-terminal';
    const DIR = GLib.get_home_dir() +
        '/.local/share/gnome-shell/extensions/terminal-tiler@eitan.local/schemas';
    const SCHEMA = 'org.gnome.shell.extensions.terminal-tiler';

    const old = global._ttBlankLive;
    if (old) {
        Main.wm.removeKeybinding(NAME);
        for (const w of [...old.blanks.keys()])
            old.unblank(w);
    }

    const src = Gio.SettingsSchemaSource.new_from_directory(
        DIR, Gio.SettingsSchemaSource.get_default(), false);
    const settings = new Gio.Settings({settings_schema: src.lookup(SCHEMA, false)});
    const blanks = new Map();   // win -> {box, ids}

    const isTerminal = win => {
        const cls = (win.get_wm_class() || '').toLowerCase();
        return cls.includes(settings.get_string('terminal-wm-class').toLowerCase());
    };

    const underPointer = () => {
        const [px, py] = global.get_pointer();
        const ws = global.workspace_manager.get_active_workspace();
        const actors = global.get_window_actors();
        for (let i = actors.length - 1; i >= 0; i--) {
            const win = actors[i].meta_window;
            if (!win || win.minimized || !actors[i].visible)
                continue;
            if (!win.is_on_all_workspaces() && win.get_workspace() !== ws)
                continue;
            if (win.get_window_type() !== Meta.WindowType.NORMAL)
                continue;
            const r = win.get_frame_rect();
            if (px >= r.x && px < r.x + r.width && py >= r.y && py < r.y + r.height)
                return win;
        }
        return null;
    };

    const background = () => {
        const bg = {color: '#1e1e2e', darkness: 0.85, image: null, type: null};
        try {
            const [ok, bytes] = GLib.file_get_contents(
                GLib.get_user_config_dir() + '/terminator/config');
            if (ok) {
                let section = '', profile = '';
                for (const raw of new TextDecoder().decode(bytes).split('\n')) {
                    const line = raw.trim();
                    let m;
                    if ((m = line.match(/^\[([^\[\]]+)\]$/))) { section = m[1]; profile = ''; continue; }
                    if ((m = line.match(/^\[\[([^\[\]]+)\]\]$/))) { profile = m[1]; continue; }
                    if (line.startsWith('[') || section !== 'profiles' || profile !== 'default')
                        continue;
                    m = line.match(/^(\w+)\s*=\s*"?([^"]*)"?$/);
                    if (!m) continue;
                    if (m[1] === 'background_color') bg.color = m[2];
                    else if (m[1] === 'background_darkness') bg.darkness = parseFloat(m[2]);
                    else if (m[1] === 'background_type') bg.type = m[2];
                    else if (m[1] === 'background_image') bg.image = m[2];
                }
            }
        } catch (e) {}
        if (bg.type && bg.type !== 'image') bg.image = null;
        if (bg.image && !GLib.file_test(bg.image, GLib.FileTest.EXISTS)) bg.image = null;
        if (!(bg.darkness >= 0 && bg.darkness <= 1)) bg.darkness = 0.85;
        return bg;
    };

    const unblank = win => {
        const b = blanks.get(win);
        if (!b) return;
        blanks.delete(win);
        for (const id of b.ids) {
            try { win.disconnect(id); } catch (e) {}
        }
        b.box.destroy();
    };

    const toggle = () => {
        const win = underPointer();
        if (!win || !isTerminal(win))
            return;
        if (blanks.has(win)) { unblank(win); return; }
        const actor = win.get_compositor_private();
        if (!actor) return;
        const bg = background();
        let style = 'background-color: black;';
        if (bg.image) {
            const uri = Gio.File.new_for_path(bg.image).get_uri();
            style += ` background-image: url("${uri}"); background-size: cover; background-position: center;`;
        }
        const box = new St.Widget({style, reactive: false});
        const tint = new St.Widget({
            style: `background-color: ${bg.color};`,
            opacity: Math.round((bg.image ? bg.darkness : 1) * 255),
            reactive: false,
        });
        box.add_child(tint);
        actor.add_child(box);
        const place = () => {
            const f = win.get_frame_rect(), b = win.get_buffer_rect();
            box.set_position(f.x - b.x, f.y - b.y);
            box.set_size(f.width, f.height);
            tint.set_size(f.width, f.height);
        };
        place();
        const ids = [
            win.connect('size-changed', place),
            win.connect('unmanaging', () => unblank(win)),
        ];
        blanks.set(win, {box, ids});
    };

    Main.wm.addKeybinding(NAME, settings, Meta.KeyBindingFlags.IGNORE_AUTOREPEAT,
        Shell.ActionMode.NORMAL, toggle);
    global._ttBlankLive = {blanks, unblank};
    // Close the door again: Eval was only opened to get this in.
    global.context.unsafe_mode = false;
    return 'blank key live';
})()
