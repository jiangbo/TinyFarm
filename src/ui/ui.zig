const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const inventory = @import("inventory.zig");
const notice = @import("notice.zig");
const rest = @import("rest.zig");
const time = @import("time.zig");
const pause = @import("pause.zig");
const save = @import("save.zig");

const Gamepad = zhu.touch.Gamepad;
const toolButton: Gamepad.Option = .init(.G, "工具");
const interactButton: Gamepad.Option = .init(.F, "交互");

pub const Request = enum { block, title, load };
const Popup = enum { save, rest, pause };

var pauseButton: zhu.widget.ClickButton = undefined;
var activePopup: ?Popup = null;
var playPad: Gamepad = undefined;

pub fn init() void {
    playPad = .init(.stick);
    playPad.buttons.set(.enter, toolButton);
    playPad.buttons.set(.menu, .{ .key = .I, .label = "背包", .offset = .xy(0, -50) });
    playPad.buttons.set(.extra, interactButton);

    inventory.reset();
    notice.init();
    time.init();
    save.init();
    rest.init();
    pauseButton = pause.cornerButton();
}

pub fn deinit() void {}

pub fn resetInventory() void {
    inventory.reset();
}

fn open(next: enum { pause, rest }) void {
    switch (next) {
        .pause => {
            pause.open(.play);
            activePopup = .pause;
        },
        .rest => {
            rest.hours = 8;
            activePopup = .rest;
        },
    }
}

pub fn update(world: *ecs.World, delta: f32) ?Request {
    notice.update(world, delta);

    if (activePopup) |active| {
        if (updatePopup(world, active)) |req| return req;
        return .block;
    }

    if (world.has(component.actor.Interact, component.map.Rest)) {
        world.removeIdentity(component.actor.Interact);
        open(.rest);
        return .block;
    }

    const hover = zhu.mouse.hover(pauseButton.button.shape);
    if (hover or pauseButton.click.pressed()) {
        zhu.mouse.captured = true;
    }

    if (zhu.action.released(.pause) or pauseButton.update()) {
        open(.pause);
        return .block;
    }

    playPad.updateButtons();
    const options: [2]Gamepad.Option = switch (inventory.update(world)) {
        .closed => .{ toolButton, interactButton },
        .open => |bag| .{
            if (bag.canUse) .init(.U, "使用") else .hidden,
            .init(.TAB, if (bag.barVisible) "隐藏栏" else "显示栏"),
        },
    };
    const enter, const extra = options;
    const changed = enter.key != playPad.buttons.get(.enter).key or
        extra.key != playPad.buttons.get(.extra).key;
    if (changed) playPad.buttonTouches = @splat(null);
    playPad.buttons.set(.enter, enter);
    playPad.buttons.set(.extra, extra);
    time.update(world);
    playPad.updateStick();
    return null;
}

fn updatePopup(world: *ecs.World, active: Popup) ?Request {
    switch (active) {
        .save => if (save.update(world)) |result| switch (result) {
            .close => activePopup = .pause,
            .load => return .load,
        },
        .rest => if (rest.update(world)) close(),
        .pause => if (pause.update(world)) |req| switch (req) {
            .close => close(),
            .save => {
                save.open(.save);
                activePopup = .save;
            },
            .load => {
                save.open(.load);
                activePopup = .save;
            },
            .title => return .title,
        },
    }
    return null;
}

pub fn close() void {
    activePopup = null;
}

pub fn draw(world: *const ecs.World) void {
    time.draw(world);
    inventory.draw(world);
    pauseButton.draw();

    if (activePopup) |active| {
        switch (active) {
            .save => save.draw(),
            .rest => rest.draw(),
            .pause => pause.draw(world),
        }
    }

    notice.draw(world);
    playPad.draw();
}
