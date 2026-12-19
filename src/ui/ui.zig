const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Map = @import("../resource/Map.zig");
const inventory = @import("inventory.zig");
const notice = @import("notice.zig");
const rest = @import("rest.zig");
const shop = @import("shop.zig");
const time = @import("time.zig");
const pause = @import("pause.zig");
const save = @import("save.zig");

const Dialog = component.actor.Dialog;
const OpenShop = component.event.OpenShop;
const Gamepad = zhu.touch.Gamepad;
const dialogPanel = zhu.NineImage.init(zhu.image(.@"ui/dialog"), .{
    .min = .xy(3, 4),
    .max = .xy(3, 3),
});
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

    const requests = world.getEvent(OpenShop);
    if (requests.len != 0) {
        std.debug.assert(requests.len == 1);
        shop.open(requests[0].id);
        world.clearEvent(OpenShop);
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
    drawDialog(world);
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

fn drawDialog(world: *const ecs.World) void {
    const entity = world.getIdentity(Dialog) orelse return;
    const dialog = world.get(entity, Dialog).?;
    if (dialog.index >= dialog.lines.len) return;

    const position = world.get(entity, component.Position).?;
    const head = zhu.camera.main.toWindow(position.addY(-24));
    const ambient = world.getResourcePtr(Map).?.props.ambient;
    const text = zhu.i18n.get(dialog.lines[dialog.index]);
    drawBubble(head, text, ambient.mix(.white, 0.5));
}

fn drawBubble(head: zhu.Vector2, text: []const u8, tint: zhu.Color) void {
    // head 是 NPC 头顶的窗口坐标，气泡和文字按窗口尺寸绘制。
    const option = zhu.text.Option{ .color = .black, .max = 144 };
    const textSize = zhu.text.measure(text, option);
    const size = textSize.add(.xy(16, 16)).max(.xy(160, 48));

    // 对话气泡在窗口坐标取整，避免位图文字亚像素闪烁。
    const preferred = head.addXY(-size.x / 2, -4 - size.y);
    const bounds = zhu.camera.windowRect();
    const limit = bounds.max().sub(size).max(bounds.min);
    const bubblePos = preferred.clamp(bounds.min, limit).round();
    const bubbleRect: zhu.Rect = .init(bubblePos, size);
    zhu.batch.drawNine(dialogPanel, bubbleRect, .{ .color = tint });
    zhu.text.draw(text, bubbleRect.min.add(.xy(8, 8)), option);
}
