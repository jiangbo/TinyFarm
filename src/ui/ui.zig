const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const component = @import("../component.zig");
const Bag = @import("Bag.zig");
const inventory = @import("inventory.zig");
const notice = @import("notice.zig");
const popup = @import("popup.zig");
const avatar = @import("avatar.zig");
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

pub const Request = enum { block, sync, title, load };
const Popup = enum { rest, closet, shop, quest, recruit, inventory };

var activePopup: ?Popup = null;
var hotbar: Bag = inventory.defaultHotbar;
var barToggle: zhu.extend.widget.Click = .{};
var playPad: Gamepad = undefined;

pub fn init() void {
    playPad = .init(.stick);
    playPad.buttons.set(.enter, toolButton);
    playPad.buttons.set(.menu, bagButton);
    playPad.buttons.set(.action, interactButton);

    save.init();
}

pub const battle = popup.battle;

pub fn enterBattle() void {
    playPad.reset();
    hotbar.view.drag.reset();
    hotbar.view.dragState = null;
    barToggle = .{};
    battle.open();
}

pub fn reset() void {
    pause.close();
    activePopup = null;
    hotbar = inventory.defaultHotbar;
    barToggle = .{};
    playPad.reset();
}

pub fn update(world: *ecs.World, delta: f32) ?Request {
    notice.update(world, delta);

    if (activePopup) |active| {
        const request: ?zhu.extend.widget.Close = switch (active) {
            .inventory => inventory.update(world, delta),
            .rest => {
                const result = popup.rest.update(world) orelse return .block;
                activePopup = null;
                return if (result == .sync) .sync else .block;
            },
            .closet => if (avatar.update(world, delta) != null) .close else null,
            .shop => shop.update(world),
            .quest => popup.quest.update(world, delta),
            .recruit => popup.recruit.update(world, delta),
        };
        if (request == .close) activePopup = null;
        return .block;
    }

    if (world.takeEvent(OpenPopup)) |request| {
        switch (request) {
            .rest => popup.rest.open(),
            .closet => avatar.open(world, .closet),
            .shop => |id| shop.open(world, id),
            .quest => |offer| popup.quest.open(offer),
            .recruit => |offer| popup.recruit.open(offer),
        }
        activePopup = zhu.enums.fromTag(Popup, request);
        return .block;
    }

    if (pause.update(world, .play)) |req| return zhu.enums.fromTag(Request, req);

    const talking = world.current(Dialog) != null;
    const menu: Gamepad.Option = if (talking) .hidden else bagButton;
    if (playPad.bindingChanged(.menu, menu.binding)) playPad.cancelButtons();
    playPad.buttons.set(.menu, menu);
    playPad.updateButtons();
    if (!talking) {
        if (inventory.tryOpen(world)) {
            hotbar.view.drag.reset();
            activePopup = .inventory;
            playPad.reset();
            return .block;
        }
        const tapped = playPad.enabled and !hotbar.view.busy() and
            barToggle.update(barToggleRect(), .release);
        if (tapped or zhu.action.pressed(.hotbar)) hotbar.view.toggleBar();
        hotbar.updateBar(world);
    }
    time.update(world);
    playPad.updateStick();
    return null;
}

pub fn draw(world: *const ecs.World) void {
    if (activePopup) |active| switch (active) {
        .inventory => return inventory.draw(world),
        .closet => return avatar.draw(),
        .quest => return popup.quest.draw(),
        .recruit => return popup.recruit.draw(world),
        .shop => return shop.draw(world),
        .rest => {},
    };

    time.draw(world);
    if (world.current(Dialog)) |entity| {
        drawDialog(world, entity);
    } else {
        if (playPad.enabled) drawBarToggle();
        hotbar.draw(world);
    }
    pause.draw(world);

    if (activePopup == .rest) popup.rest.draw(world);

    notice.draw(world);
    playPad.draw();
}

fn barToggleRect() zhu.Rect {
    const bar = hotbar.view.bar;
    const size = 32;
    const x = bar.position.x - size - 4;
    const y = bar.position.y + (bar.size.y - size) / 2;
    return .init(.xy(x, y), .all(size));
}

fn drawBarToggle() void {
    const rect = barToggleRect();
    const image = if (barToggle.pressed())
        zhu.image(.@"ui/button/next/pressed")
    else
        zhu.image(.@"ui/button/next/normal");
    const angle = std.math.pi / 2.0;
    zhu.batch.drawImage(image, rect.min, .{
        .size = rect.size,
        .radian = if (hotbar.view.barVisible) angle else -angle,
    });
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

    const shadow: zhu.text.Option.Shadow = .{
        .offset = .all(0.5),
        .color = .{ .a = 204 },
    };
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
