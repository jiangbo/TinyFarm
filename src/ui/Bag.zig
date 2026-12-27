const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const resource = @import("../resource.zig");

const Bag = @This();
const Inventory = resource.Inventory;
const Notice = resource.Notice;
const widget = zhu.extend.widget;
const Direction = zhu.Direction;
const Slot = zhu.extend.slot.Slot;
const Panel = zhu.extend.slot.Panel;

view: Inventory.Bag.View,
trash: ?zhu.Rect = null,

const tooltip: widget.Tooltip = .{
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
    std.debug.assert(slots.columns == bar.slots.len and slots.columns > 0);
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

    const result = self.updatePointer(inv);
    if (result == .rightClick) useSlot(world, result.rightClick);
}

pub const Request = union(enum) {
    navigate: Direction,
    context: Slot,
    discard: usize,
};

/// 推进已开始的槽位按住或拖拽；落在垃圾箱时返回背包索引。
pub fn updateBusy(self: *Bag, world: *ecs.World) ?usize {
    std.debug.assert(self.view.bagVisible and self.view.busy());
    const result = self.updatePointer(world.getResource(Inventory));
    return if (result == .discard) result.discard else null;
}

/// 上报槽位区未消费的方向、右键菜单或丢弃请求。
pub fn update(self: *Bag, world: *ecs.World, nav: widget.Nav) ?Request {
    const view = &self.view;
    std.debug.assert(view.bagVisible and !view.busy());
    const inv = world.getResource(Inventory);
    switch (self.updatePointer(inv)) {
        .idle => {},
        .consumed => return null,
        .rightClick => |slot| return .{ .context = slot },
        .discard => |index| return .{ .discard = index },
    }
    if (selectBarKey(inv)) return null;
    if (zhu.action.takePressed(.use_item)) {
        const slot = view.focus orelse return null;
        if (slot == .bag) useSlot(world, slot);
        return null;
    }
    const direction = nav.direction() orelse return null;
    return .{ .navigate = self.navigate(direction) orelse return null };
}

const PointerResult = union(enum) { idle, consumed, rightClick: Slot, discard: usize };

fn updatePointer(self: *Bag, inv: *Inventory) PointerResult {
    const event = self.view.update(&inv.bag) orelse {
        if (self.view.busy()) return .consumed;
        if (!zhu.key.pressed(.MOUSE_RIGHT)) return .idle;
        inv.bag.select(null);
        return .consumed;
    };
    switch (event) {
        .click, .placed => {},
        .rightClick => |slot| return .{ .rightClick = slot },
        .dropOutside => |drop| {
            if (self.trash) |trash| if (trash.contains(drop.pos)) {
                const index = inv.bag.slotIndex(drop.slot);
                return .{ .discard = index orelse return .consumed };
            };
            if (drop.slot == .bar) inv.bag.unbind(drop.slot.bar);
        },
        .button => unreachable,
    }
    return .consumed;
}

/// 快捷栏与背包首行按列相接，返回越过整个槽位区的方向。
fn navigate(self: *Bag, direction: Direction) ?Direction {
    const view = &self.view;
    if (view.stepFocus(direction)) return null;

    const slot = view.focus orelse return direction;
    switch (slot) {
        .bag => |index| {
            if (direction != .up) return direction;
            view.focus = .{ .bar = index };
        },
        .bar => |index| {
            if (direction != .down) return direction;
            view.focus = .{ .bag = index };
        },
    }
    return null;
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

pub fn useSlot(world: *ecs.World, slot: Slot) void {
    const inv = world.getResource(Inventory);
    const index = inv.bag.slotIndex(slot) orelse return;
    const notice = world.getResource(Notice).item();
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
    if (!self.view.bagVisible) self.drawTooltip(inv);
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

pub fn drawTooltip(self: *const Bag, inv: *const Inventory) void {
    const hovered = self.view.hover() orelse return;
    const itemId = inv.bag.slotItem(hovered) orelse return;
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
