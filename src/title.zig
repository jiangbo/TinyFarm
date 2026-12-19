const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const pause = @import("ui/pause.zig");
const save = @import("ui/save.zig");
const Settings = @import("resource/Settings.zig");
const widget = zhu.extend.widget;

pub const Request = enum { start, load };
const Button = enum(u8) { start, load, exit };

const logo = zhu.image(.@"textures/UI/farm-rpg-logo.png");

var mainMenu: widget.Menu = @import("zon/title.zon");
var background: zhu.Image = undefined;
var elapsed: f32 = 0;
var loadOpen = false;

pub fn init() void {
    background = zhu.assets.loadImage(.titleBackground, .{});
}

pub fn enter(world: *ecs.World) void {
    world.getResourcePtr(Settings).?.timeScale = 1;
    zhu.camera.main.reset();
    zhu.music.play(.title, .{ .fadeIn = 0.2 });
    elapsed = 0;
    loadOpen = false;
}

pub fn exit() void {
    zhu.music.stop(0);
}

pub fn update(world: *ecs.World, delta: f32) ?Request {
    elapsed += delta;
    if (loadOpen) {
        if (save.update(world)) |req| switch (req) {
            .close => loadOpen = false,
            .load => return .load,
        };
        return null;
    }
    if (pause.update(world, .title) != null) return null;

    if (mainMenu.update(.{})) |value| {
        switch (@as(Button, @fromBackingInt(@intCast(value)))) {
            .start => return .start,
            .load => {
                save.open(.load);
                loadOpen = true;
            },
            .exit => zhu.window.exit(),
        }
    }
    return null;
}

pub fn draw(world: *const ecs.World) void {
    zhu.batch.drawImage(background, .zero, .{
        .size = zhu.camera.size(),
    });
    const y = 115 + @sin(elapsed * 2) * 5;
    zhu.batch.drawImage(logo, .xy(320, y), .{
        .size = .xy(293, 125),
        .anchor = .center,
    });

    mainMenu.draw();
    pause.draw(world);
    if (loadOpen) save.draw();
}
