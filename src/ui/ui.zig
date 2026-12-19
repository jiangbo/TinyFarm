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
const toolButton: Gamepad.Option = .{
    .binding = .{ .action = .tool },
    .label = .{ .name = .@"item.category.tool" },
};
const interactButton: Gamepad.Option = .{
    .binding = .{ .action = .interact },
    .label = .{ .name = .@"action.interact" },
};
const useButton: Gamepad.Option = .{
    .binding = .{ .action = .use_item },
    .label = .{ .name = .@"inventory.action.use" },
};

pub const Request = pause.Request;
const Popup = enum { rest, shop };

var activePopup: ?Popup = null;
var playPad: Gamepad = undefined;

pub fn init() void {
    playPad = .init(.stick);
    playPad.buttons.set(.enter, toolButton);
    playPad.buttons.set(.menu, .{
        .binding = .{ .action = .inventory },
        .label = .{ .name = .@"action.backpack" },
    });
    playPad.buttons.set(.action, interactButton);

    inventory.init();
    save.init();
    rest.init();
}

pub fn deinit() void {}

pub fn resetInventory() void {
    inventory.reset();
}

fn hotbarLabel(visible: bool) zhu.text.Ref {
    if (visible) return .{ .name = .@"action.hide_hotbar" };
    return .{ .name = .@"action.show_hotbar" };
}

pub fn update(world: *ecs.World, delta: f32) ?Request {
    notice.update(world, delta);

    if (activePopup) |active| {
        const closed = switch (active) {
            .rest => rest.update(world),
            .shop => shop.update(world),
        };
        if (closed) activePopup = null;
        return .block;
    }

    if (world.takeIdentity(Shop)) |merchant| {
        shop.open(world.get(merchant, Shop).?);
        activePopup = .shop;
        return .block;
    }

    if (world.has(component.actor.Interact, component.map.Rest)) {
        world.removeIdentity(component.actor.Interact);
        rest.hours = 8;
        activePopup = .rest;
        return .block;
    }

    if (pause.update(world, .play)) |req| return req;

    playPad.updateButtons();
    const options: [2]Gamepad.Option = switch (inventory.update(world)) {
        .closed => .{ toolButton, interactButton },
        .open => |bag| .{ if (bag.canUse) useButton else .hidden, .{
            .binding = .{ .action = .hotbar },
            .label = hotbarLabel(bag.barVisible),
        } },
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

pub fn close() void {
    pause.close();
    activePopup = null;
}

pub fn draw(world: *const ecs.World) void {
    time.draw(world);
    inventory.draw(world);
    pause.draw(world);

    if (activePopup) |active| {
        switch (active) {
            .rest => rest.draw(),
            .shop => shop.draw(world),
        }
    }

    notice.draw(world);
    playPad.draw();
}
