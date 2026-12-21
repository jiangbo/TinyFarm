const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const inventory = @import("inventory.zig");
const notice = @import("notice.zig");
const quest = @import("quest.zig");
const avatar = @import("avatar.zig");
const rest = @import("rest.zig");
const shop = @import("shop.zig");
const time = @import("time.zig");
const pause = @import("pause.zig");
const save = @import("save.zig");

const Dialog = component.actor.Dialog;
const OpenPopup = component.event.OpenPopup;
const Gamepad = zhu.touch.Gamepad;
const dialogPanel = zhu.NineImage.init(zhu.image(.@"ui/dialog"), .{
    .min = .xy(3, 4),
    .max = .xy(3, 3),
});
const portraitFrame = zhu.NineImage.init(zhu.image(.@"ui/portrait/frame"), .{
    .min = .all(9),
    .max = .all(9),
});
const toolButton: Gamepad.Option = .{
    .binding = .{ .action = .tool },
    .label = .{ .name = .@"item.category.tool" },
};
const interactButton: Gamepad.Option = .{
    .binding = .{ .action = .interact },
    .label = .{ .name = .@"action.interact" },
};
const bagButton: Gamepad.Option = .{
    .binding = .{ .action = .inventory },
    .label = .{ .name = .@"action.backpack" },
};
const useButton: Gamepad.Option = .{
    .binding = .{ .action = .use_item },
    .label = .{ .name = .@"inventory.action.use" },
};

pub const Request = pause.Request;
const Popup = std.meta.Tag(OpenPopup);

var activePopup: ?Popup = null;
var playPad: Gamepad = undefined;

pub fn init() void {
    playPad = .init(.stick);
    playPad.buttons.set(.enter, toolButton);
    playPad.buttons.set(.menu, bagButton);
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
            .closet => avatar.update(world, delta) != null,
            .shop => shop.update(world),
            .quest => quest.update(world, delta),
        };
        if (closed) activePopup = null;
        return .block;
    }

    if (world.takeEvent(OpenPopup)) |popup| {
        switch (popup) {
            .rest => rest.open(),
            .closet => avatar.open(world, .closet),
            .shop => |id| shop.open(world, id),
            .quest => |offer| quest.open(offer),
        }
        activePopup = std.meta.activeTag(popup);
        return .block;
    }

    if (pause.update(world, .play)) |req| return req;

    playPad.updateButtons();
    const talking = world.current(Dialog) != null;
    const menu: Gamepad.Option = if (talking) .hidden else bagButton;
    const bagState = if (talking) .closed else inventory.update(world);
    const options: [2]Gamepad.Option = switch (bagState) {
        .closed => .{ toolButton, interactButton },
        .open => |bag| .{ if (bag.canUse) useButton else .hidden, .{
            .binding = .{ .action = .hotbar },
            .label = hotbarLabel(bag.barVisible),
        } },
    };
    const enter, const action = options;
    const changed = playPad.bindingChanged(.menu, menu.binding) or
        playPad.bindingChanged(.enter, enter.binding) or
        playPad.bindingChanged(.action, action.binding);
    if (changed) playPad.cancelButtons();
    playPad.buttons.set(.menu, menu);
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
    if (activePopup == .closet) return avatar.draw();
    if (activePopup == .quest) return quest.draw();
    if (activePopup == .shop) return shop.draw(world);

    time.draw(world);
    if (world.current(Dialog)) |entity| {
        drawDialog(world, entity);
    } else {
        inventory.draw(world);
    }
    pause.draw(world);

    if (activePopup == .rest) rest.draw();

    notice.draw(world);
    playPad.draw();
}

fn drawDialog(world: *const ecs.World, entity: ecs.Entity) void {
    const dialog = world.get(entity, Dialog);
    if (dialog.index >= dialog.lines.len) return;

    const size = zhu.Vector2.xy(600, 92);
    const origin = zhu.camera.place(size, .xy(0.5, 1));
    zhu.batch.drawNine(dialogPanel, .init(origin, size), .{
        .color = zhu.Color.white.withAlpha(0.92),
    });

    const npc = world.get(entity, component.actor.Npc);
    var left: f32 = 8;
    if (npc.portrait) |portrait| {
        const frame = zhu.Rect.init(origin.addXY(left, 10), .all(72));
        zhu.batch.drawNine(portraitFrame, frame, .{});
        zhu.batch.drawImage(zhu.image(portrait), frame.min.addXY(8, 8), .{
            .size = .all(56),
        });
        left += frame.size.x + 10;
    }

    const shadow = zhu.text.Shadow{ .color = .{ .a = 204 } };
    var textPos = origin.addXY(left, 16);
    if (npc.name) |name| {
        zhu.text.drawI18n(name, textPos, .{
            .color = .rgb(252, 233, 127),
            .shadow = shadow,
        });
        textPos = textPos.addY(20);
    }

    var buffer: [256]u8 = undefined;
    const key = dialog.lines[dialog.index];
    const text = if (dialog.progress) |progress|
        zhu.i18n.format(&buffer, key, progress)
    else
        zhu.i18n.get(key);
    zhu.text.draw(text, textPos, .{
        .max = size.x - left - 26,
        .color = .rgb(247, 247, 247),
        .shadow = shadow,
    });

    const alpha = zhu.time.pingPong(0.6);
    const indicator = zhu.Color.rgb(125, 207, 255);
    zhu.text.draw("v", origin.addXY(564, 62), .{
        .anchor = .center,
        .scale = .all(0.625),
        .color = indicator.withAlpha(alpha),
    });
}
