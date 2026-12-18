const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const inventory = @import("inventory.zig");
const notice = @import("notice.zig");
const rest = @import("rest.zig");
const shop = @import("shop.zig");
const time = @import("time.zig");
const pause = @import("pause.zig");
const save = @import("save.zig");

const Shop = component.actor.Shop;
const Gamepad = zhu.touch.Gamepad;
const toolButton: Gamepad.Option = .initAction(.tool, "工具");
const interactButton: Gamepad.Option = .initAction(.interact, "交互");

pub const Request = enum { block, title, load };
const Popup = enum { save, rest, pause, shop };

var pauseButton: zhu.extend.widget.ClickButton = undefined;
var activePopup: ?Popup = null;
var playPad: Gamepad = undefined;

pub fn init() void {
    playPad = .init(.stick);
    playPad.buttons.set(.enter, toolButton);
    playPad.buttons.set(.menu, .initAction(.inventory, "背包"));
    playPad.buttons.set(.action, interactButton);

    inventory.init();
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

    if (world.takeIdentity(Shop)) |merchant| {
        shop.open(world.get(merchant, Shop).?);
        activePopup = .shop;
        return .block;
    }

    if (world.has(component.actor.Interact, component.map.Rest)) {
        world.removeIdentity(component.actor.Interact);
        open(.rest);
        return .block;
    }

    if (pauseButton.update(.zero) or zhu.action.released(.pause)) {
        open(.pause);
        return .block;
    }
    const active = pauseButton.hovered() or pauseButton.click.pressed();
    if (active) zhu.mouse.block();

    playPad.updateButtons();
    const options: [2]Gamepad.Option = switch (inventory.update(world)) {
        .closed => .{ toolButton, interactButton },
        .open => |bag| .{
            if (bag.canUse) .initAction(.use_item, "使用") else .hidden,
            .initAction(.hotbar, if (bag.barVisible) "隐藏栏" else "显示栏"),
        },
    };
    const enter, const action = options;
    const changed = playPad.bindingChanged(.enter, enter.binding) or
        playPad.bindingChanged(.action, action.binding);
    if (changed) playPad.cancelButtons();
    playPad.buttons.set(.enter, enter);
    playPad.buttons.set(.action, action);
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
        .shop => if (shop.update(world)) close(),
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
    pauseButton.draw(.zero);

    if (activePopup) |active| {
        switch (active) {
            .save => save.draw(),
            .rest => rest.draw(),
            .shop => shop.draw(world),
            .pause => pause.draw(world),
        }
    }

    notice.draw(world);
    playPad.draw();
}
