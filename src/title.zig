const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const pause = @import("ui/pause.zig");
const save = @import("ui/save.zig");
const Settings = @import("resource/Settings.zig");

const Gamepad = zhu.touch.Gamepad;

pub const Request = enum { start, load };
const Button = enum(u8) { start, load, exit };
const Popup = enum { pause, load };

var mainMenu: zhu.widget.Menu = @import("zon/title.zon");
var pauseButton: zhu.widget.ClickButton = undefined;
var background: zhu.Image = undefined;
var logo: zhu.Image = undefined;
var elapsed: f32 = 0;
var popup: ?Popup = null;

pub fn init() void {
    const bgPath = "farm-rpg-bg.png";
    background = zhu.assets.loadImage(bgPath, .xy(1280, 800), .{});
    logo = zhu.getImage("textures/UI/farm-rpg-logo.png").?;
    pauseButton = pause.cornerButton();
}

pub fn enter(world: *ecs.World) void {
    world.getResourcePtr(Settings).?.timeScale = 1;
    zhu.camera.main = .window;
    zhu.music.play("audio/02_spring_fairy_tale.ogg", .{ .fadeIn = 0.2 });
    elapsed = 0;
    popup = null;
}

pub fn exit() void {
    zhu.music.stop(0);
}

pub fn update(world: *ecs.World, delta: f32, pad: *Gamepad) ?Request {
    elapsed += delta;

    const backButton = pad.buttons.getPtr(.menu);
    backButton.label = if (popup != null) "返回" else "设置";
    pad.update();

    if (popup) |active| return updatePopup(world, active);

    const pauseKey = zhu.action.released(.pause);
    if (pauseKey or pauseButton.update()) {
        pause.open(.title);
        popup = .pause;
        return null;
    }

    if (mainMenu.update(.{})) |value| {
        switch (@as(Button, @fromBackingInt(@intCast(value)))) {
            .start => return .start,
            .load => {
                save.open(.load);
                popup = .load;
            },
            .exit => zhu.window.exit(),
        }
    }
    return null;
}

fn updatePopup(world: *ecs.World, active: Popup) ?Request {
    switch (active) {
        .pause => {
            if (pause.update(world)) |req| switch (req) {
                .close => popup = null,
                .save, .load => unreachable,
                .title => unreachable,
            };
        },
        .load => {
            if (save.update(world)) |req| switch (req) {
                .close => popup = null,
                .load => return .load,
            };
        },
    }
    return null;
}

pub fn draw(world: *const ecs.World) void {
    zhu.batch.drawImage(background, .zero, .{
        .size = zhu.camera.size,
    });
    const y = 115 + @sin(elapsed * 2) * 5;
    zhu.batch.drawImage(logo, .xy(320, y), .{
        .size = .xy(293, 125),
        .anchor = .center,
    });

    mainMenu.draw();
    pauseButton.draw();
    switch (popup orelse return) {
        .pause => pause.draw(world),
        .load => save.draw(),
    }
}
