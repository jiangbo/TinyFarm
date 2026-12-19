const zhu = @import("zhu");
const ecs = @import("ecs");

const Settings = @import("../resource/Settings.zig");
const save = @import("save.zig");
const debug = zhu.extend.debug;
const widget = zhu.extend.widget;

const zon: struct {
    button: widget.ClickButton,
    menu: widget.Menu,
} = @import("pause.zon");

const Mode = enum { title, play };
pub const Request = enum { block, title, load };

const Outside = struct {
    panel: zhu.Rect,

    pub fn contains(self: Outside, pos: zhu.Vector2) bool {
        const screen = zhu.camera.windowRect();
        return screen.contains(pos) and !self.panel.contains(pos);
    }
};

var corner = zon.button;
var menu = zon.menu;
var page: enum { button, menu, save } = .button;
var debugClick: widget.Click = .{};
var debugTaps: u8 = 0;
var lastDebugTap: u64 = 0;

fn buttonOrigin() zhu.Vector2 {
    const width = corner.button.shape.toRect().size.x;
    return .xy(zhu.camera.size().x - 10 - width, 10);
}

pub fn close() void {
    page = .button;
}

pub fn update(world: *ecs.World, mode: Mode) ?Request {
    switch (page) {
        .button => return updateButton(mode),
        .menu => return updateMenu(world),
        .save => if (save.update(world)) |result| switch (result) {
            .close => page = .menu,
            .load => return .load,
        },
    }
    return .block;
}

fn updateButton(mode: Mode) ?Request {
    const clicked = corner.update(buttonOrigin());
    if (!clicked and (corner.disabled or !zhu.action.released(.pause))) {
        const active = corner.hovered() or corner.click.pressed();
        if (active) zhu.mouse.block();
        return null;
    }
    if (!clicked) {
        if (corner.clickSound) |sound| zhu.sound.playPath(sound.toPath());
    }

    page = .menu;
    menu.buttons.disabled = switch (mode) {
        .title => &.{ 1, 2, 3 },
        .play => &.{},
    };
    menu.centerInWindow();
    menu.reset();
    debugClick = .{};
    debugTaps = 0;
    return .block;
}

fn updateMenu(world: *ecs.World) Request {
    const event = menu.update(.{}) orelse {
        updateDebug();
        return .block;
    };
    debugClick = .{};
    debugTaps = 0;

    const settings = world.getResourcePtr(Settings).?;
    switch (event) {
        0 => close(),
        1, 2 => {
            save.open(if (event == 1) .save else .load);
            page = .save;
        },
        3 => return .title,
        4 => settings.timeScale = @max(0.1, settings.timeScale - 0.1),
        5 => settings.timeScale += 0.1,
        6, 7 => settings.changeLanguage(event == 7),
        8 => settings.setMusicVolume(settings.music - 0.1),
        9 => settings.setMusicVolume(settings.music + 0.1),
        10 => settings.setSoundVolume(settings.sound - 0.1),
        11 => settings.setSoundVolume(settings.sound + 0.1),
        else => unreachable,
    }
    return .block;
}

fn updateDebug() void {
    const area: Outside = .{ .panel = .init(menu.position, menu.panel.size) };
    if (!debugClick.update(area, .release)) return;
    const elapsed = zhu.sokol.time.laptime(&lastDebugTap);
    if (zhu.sokol.time.ms(elapsed) > 500) debugTaps = 0;
    debugTaps += 1;
    if (debugTaps == 4) {
        debug.enabled = !debug.enabled;
        debugTaps = 0;
    }
}

pub fn draw(world: *const ecs.World) void {
    corner.draw(buttonOrigin());
    switch (page) {
        .button => return,
        .save => return save.draw(),
        .menu => {},
    }
    const settings = world.getResourcePtr(Settings).?;
    menu.draw();

    var buffer: [64]u8 = undefined;
    var number: [32]u8 = undefined;
    const speed = zhu.format(&number, "{d:.2}", .{settings.timeScale});
    const args = .{ .value = speed };
    drawValue(4, zhu.i18n.format(&buffer, .@"pause.value.speed", args));
    drawValue(6, switch (zhu.i18n.language) {
        .zh => "简体中文",
        .en => "English",
    });
    drawVolume(8, .@"pause.value.music", settings.music);
    drawVolume(10, .@"pause.value.sound", settings.sound);
}

fn drawVolume(index: usize, name: zhu.i18n.Name, volume: f32) void {
    var buffer: [64]u8 = undefined;
    const percent: u8 = @intFromFloat(@round(volume * 100));
    drawValue(index, zhu.i18n.format(&buffer, name, .{ .percent = percent }));
}

fn drawValue(index: usize, value: []const u8) void {
    const row = menu.buttons.items[index].shape.center();
    const center = zhu.Vector2.xy(menu.panel.size.x / 2, row.y);
    zhu.text.draw(value, menu.position.add(center), .{
        .anchor = .center,
        .shadow = .{ .color = .{ .a = 204 } },
    });
}
