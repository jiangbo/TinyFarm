const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");

const Bag = @This();
const Inventory = resource.Inventory;
const Notice = resource.Notice;
const Slot = zhu.extend.slot.Slot;
const Panel = zhu.extend.slot.Panel;
const Event = zhu.extend.slot.Event;

view: Inventory.Bag.View,
trash: ?zhu.Rect = null,

const tooltip: zhu.extend.widget.Tooltip = .{
    .paint = .{
        .image = .{ .name = .@"ui/tooltip" },
        .patch = .{ .min = .all(9), .max = .all(9) },
    },
    .minSize = .xy(120, 24),
    .offset = .xy(12, 16),
    .padding = .all(8),
    .spacing = 3,
    .maxWidth = 240,
    .option = .{ .color = .black },
};

const Icons = struct {
    pub fn icon(_: Icons, kind: config.Item.Id) zhu.Image {
        return zhu.image(config.Item.get(kind).icon);
    }
};

pub fn initBar(bar: Panel) Bag {
    return .{ .view = .{ .bar = bar, .dragScale = 1.25 } };
}

pub fn init(slots: Panel, bar: Panel, trash: zhu.Rect) Bag {
    var bag = initBar(bar);
    bag.view.bag = slots;
    bag.view.bagVisible = true;
    bag.trash = trash;
    return bag;
}

pub fn updateBar(self: *Bag, world: *ecs.World) void {
    std.debug.assert(!self.view.bagVisible);
    if (zhu.action.pressed(.hotbar)) self.view.toggleBar();
    const inv = world.getResource(Inventory);
    if (!selectBarKey(inv)) {
        const prev = zhu.action.pressed(.hotbar_prev);
        const next = zhu.action.pressed(.hotbar_next);
        if (prev != next) inv.bag.stepBar(next);
    }

    if (self.view.update(&inv.bag)) |event| {
        switch (event) {
            .click, .placed => {},
            .rightClick => |slot| useSlot(world, inv, slot),
            .dropOutside => |drop| {
                if (drop.slot == .bar) inv.bag.unbind(drop.slot.bar);
            },
            .button => unreachable,
        }
    } else if (!self.view.busy() and rightClickedOutside()) {
        inv.bag.select(null);
    }
}

/// 推进已开始的槽位按住或拖拽；落在垃圾箱时返回背包索引。
pub fn updateBusy(self: *Bag, world: *ecs.World) ?usize {
    std.debug.assert(self.view.bagVisible and self.view.busy());
    const inv = world.getResource(Inventory);
    const event = self.view.update(&inv.bag) orelse return null;
    switch (event) {
        .click, .placed => {},
        .dropOutside => |drop| return self.dropSlot(inv, drop),
        .rightClick, .button => unreachable,
    }
    return null;
}

/// 返回拖到垃圾箱的背包索引，由调用方确认丢弃。
pub fn update(self: *Bag, world: *ecs.World) ?usize {
    const view = &self.view;
    std.debug.assert(view.bagVisible and !view.busy());
    const inv = world.getResource(Inventory);
    if (view.update(&inv.bag)) |event| {
        switch (event) {
            .click, .placed => {},
            .rightClick => |slot| useSlot(world, inv, slot),
            .dropOutside => |drop| return self.dropSlot(inv, drop),
            .button => unreachable,
        }
        return null;
    }
    if (view.busy()) return null;
    if (rightClickedOutside()) {
        inv.bag.select(null);
        return null;
    }
    if (selectBarKey(inv)) return null;
    if (zhu.action.takePressed(.use_item)) {
        const slot = view.focus orelse return null;
        if (slot == .bag) useItem(inv, world.getResource(Notice).item(), slot.bag);
        return null;
    }
    const dx = buttonStep(.PAD_LEFT, .PAD_RIGHT);
    const dy = buttonStep(.PAD_UP, .PAD_DOWN);
    _ = view.stepFocus(dx, dy);
    return null;
}

fn dropSlot(self: *const Bag, inv: *Inventory, drop: Event.Drop) ?usize {
    if (self.trash.?.contains(drop.pos)) return inv.bag.slotIndex(drop.slot);
    if (drop.slot == .bar) inv.bag.unbind(drop.slot.bar);
    return null;
}

fn rightClickedOutside() bool {
    return !zhu.mouse.blocked and zhu.key.pressed(.MOUSE_RIGHT);
}

fn useSlot(world: *ecs.World, inv: *Inventory, slot: Slot) void {
    const index = inv.bag.slotIndex(slot) orelse return;
    useItem(inv, world.getResource(Notice).item(), index);
}

fn buttonStep(before: zhu.key.Code, after: zhu.key.Code) i32 {
    const back: i32 = @intFromBool(zhu.key.pressed(before));
    return @as(i32, @intFromBool(zhu.key.pressed(after))) - back;
}

fn selectBarKey(inv: *Inventory) bool {
    const keys = zhu.action.get(.hotbars);
    std.debug.assert(keys.len == inv.bag.hotbar.len);
    for (keys, 0..) |code, index| {
        if (!zhu.key.pressed(code)) continue;
        inv.bag.select(index);
        return true;
    }
    return false;
}

fn useItem(inv: *Inventory, notice: *Notice.Message, index: usize) void {
    switch (inv.useAt(index)) {
        .none => {},
        .full => notice.show(zhu.i18n.get(.@"inventory.full")),
        .item => |value| {
            const name = zhu.i18n.get(config.Item.get(value.item).name);
            const args = .{ .item = name, .count = value.count };
            notice.showI18n(.@"reward.item_gained", args);
        },
    }
}

pub fn draw(self: *const Bag, world: *const ecs.World) void {
    const inv = world.getResource(Inventory);
    if (self.view.barVisible) self.view.drawBar(&inv.bag, Icons{});
    if (self.view.bagVisible) {
        self.view.drawBag(&inv.bag, Icons{});
        self.drawSelection(inv.bag.selected);
    }
    self.view.drawDrag(&inv.bag, Icons{});
    if (!zhu.window.isCursorShown()) return;
    const hovered = self.view.hover() orelse return;
    const kind = inv.bag.slotItem(hovered) orelse return;
    drawTooltip(kind);
}

fn drawSelection(self: *const Bag, selected: ?usize) void {
    const view = &self.view;
    if (view.focus) |slot| {
        const rect = switch (slot) {
            .bag => |index| view.bag.rect(index),
            .bar => |index| view.bar.rect(index),
        };
        const color = zhu.Color.rgb(122, 162, 247).withAlpha(0.8);
        zhu.batch.drawRectBorder(rect.pad(.all(-1)), .{ .color = color });
    }
    if (selected) |bar| {
        zhu.batch.drawRectBorder(view.bar.rect(bar).pad(.all(-1)), .{
            .color = .rgb(224, 175, 104),
        });
    }
    const option: zhu.text.Option = .{
        .color = .gray(255, 170),
        .shadow = .{ .offset = .all(0.5), .color = .{ .a = 170 } },
        .scale = zhu.text.sizeToScale(10),
    };
    for (view.bar.slots, 0..) |_, i| {
        const pos = view.bar.rect(i).min.addXY(1, 0);
        zhu.text.drawNumber((i + 1) % 10, pos, option);
    }
}

fn drawTooltip(itemId: config.Item.Id) void {
    const item = config.Item.get(itemId);
    const option = tooltip.option;
    const categoryColor = zhu.Color.gray(51, 255).toSrgb();
    const categoryOption = option.with(.color, categoryColor);
    const lines = [_]zhu.text.Line{
        .{ .text = zhu.i18n.get(item.name), .option = option },
        .{ .text = zhu.i18n.get(item.category), .option = categoryOption },
        .{ .text = zhu.i18n.get(item.description), .option = option },
    };

    tooltip.drawLines(&lines, zhu.mouse.pos);
}
