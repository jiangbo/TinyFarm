const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const pause = @import("ui/pause.zig");
const avatar = @import("ui/avatar.zig");
const save = @import("ui/save.zig");
const Settings = @import("resource.zig").Settings;
const widget = zhu.extend.widget;

/// 确认创建角色或读档后，由场景管理器接手切图。
pub const Request = enum { start, load };
const Button = enum(u8) { start, load, exit };

const logo = zhu.image(.@"textures/UI/farm-rpg-logo.png");

var mainMenu: widget.Menu = @import("zon/title.zon");
var background: zhu.Image = undefined;
var elapsed: f32 = 0;
/// 标题场景当前显示的页面。取消读档或创建角色时回到主菜单。
var page: enum { main, load, create } = .main;

pub fn init() void {
    background = zhu.assets.loadImage(.titleBackground, .{});
}

pub fn enter(world: *ecs.World) void {
    world.getResource(Settings).timeScale = 1;
    zhu.camera.main.reset();
    zhu.music.play(.title, .{ .fadeIn = 0.2 });
    elapsed = 0;
    page = .main;
}

pub fn exit() void {
    zhu.music.stop(0);
}

pub fn update(world: *ecs.World, delta: f32) ?Request {
    elapsed += delta;
    if (page == .create) {
        if (avatar.update(world, delta)) |result| {
            if (result == .confirm) return .start;
            page = .main;
        }
        return null;
    }
    if (page == .load) {
        if (save.update(world)) |req| switch (req) {
            .close => page = .main,
            .load => return .load,
        };
        return null;
    }
    if (pause.update(world, .title) != null) return null;

    if (mainMenu.update(.{})) |value| {
        switch (@as(Button, @fromBackingInt(@intCast(value)))) {
            .start => {
                avatar.open(world, .create);
                page = .create;
            },
            .load => {
                save.open(.load);
                page = .load;
            },
            .exit => zhu.window.exit(),
        }
    }
    return null;
}

pub fn draw(world: *const ecs.World) void {
    // 创建角色占满整个画面，读档窗口则叠在主菜单上。
    if (page == .create) return avatar.draw();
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
    if (page == .load) save.draw();
}
