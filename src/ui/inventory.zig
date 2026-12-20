const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const item = @import("item.zig");
const resource = @import("../resource.zig");

const ItemId = config.Item.Id;
const View = resource.Inventory.Bag.View;
const Slot = zhu.extend.slot.Slot;
const Button = enum { prev, next, close };
const dpad = [_]zhu.key.Code{ .PAD_LEFT, .PAD_RIGHT, .PAD_UP, .PAD_DOWN };
const Update = union(enum) {
    closed,
    open: struct { canUse: bool, barVisible: bool },
};

const zon: View = @import("inventory.zon");
const pageSize = zon.bag.slots.len;

const Icons = struct {
    pub fn icon(_: Icons, kind: ItemId) zhu.Image {
        return zhu.image(config.Item.get(kind).icon);
    }
};

var barTip: ?usize = null;
var view = zon;

pub fn init() void {
    if (zhu.window.key.mayNotHave) {
        view.bag.position = zhu.camera.place(view.bag.size, .center);
    }
    reset();
}

pub fn reset() void {
    barTip = null;
    view.reset();
}

pub fn update(world: *const ecs.World) Update {
    const inv = world.getResource(resource.Inventory);
    updateInput(world, inv);
    if (!view.bagVisible) return .closed;
    zhu.key.block(&dpad);
    return .{ .open = .{
        .canUse = useSlot(inv) != null,
        .barVisible = view.barVisible,
    } };
}

fn updateInput(world: *const ecs.World, inv: *resource.Inventory) void {
    const skipped = zhu.frameCount() != view.updatedFrame +% 1;
    if (skipped or zhu.window.press.pressed) barTip = null;

    const wasOpen = view.bagVisible;
    const bagHandled = updateBagControls();
    const use = (wasOpen or view.bagVisible) and zhu.action.takePressed(.use_item);
    updateBarKeys(inv);
    if (bagHandled) return;

    const click = view.update(&inv.bag);
    if (click) |ev| switch (ev) {
        .left => |slot| switch (slot) {
            .bag => |index| {
                const hasItem = inv.bag.get(index) != null;
                view.focus = if (zhu.window.key.mayNotHave and hasItem) index else null;
            },
            .bar => |bar| {
                barTip = if (inv.bag.barStack(bar) != null) bar else null;
            },
        },
        .right => |slot| {
            const index = slotToBagIndex(inv, slot) orelse return;
            useItem(inv, world.getResource(resource.Notice).item(), index);
        },
        .button => |id| switch (@as(Button, @fromBackingInt(@intCast(id)))) {
            .prev => view.turnPage(false, false),
            .next => view.turnPage(true, false),
            .close => view.closeBag(),
        },
    };
    if (view.busy() or click != null) return;
    if (!zhu.mouse.blocked and zhu.key.pressed(.MOUSE_RIGHT)) {
        inv.bag.select(null);
        return;
    }

    if (use) {
        const notice = world.getResource(resource.Notice).item();
        if (useSlot(inv)) |index| useItem(inv, notice, index);
    }
}

fn updateBagControls() bool {
    if (view.bagVisible and zhu.key.takePressed(.PAD_EAST)) {
        view.closeBag();
        return true;
    }
    if (zhu.action.pressed(.inventory)) view.toggleBag();
    if (!view.bagVisible or view.busy()) return false;

    const prev = zhu.action.pressed(.hotbar_prev);
    const next = zhu.action.pressed(.hotbar_next);
    if (prev != next) view.turnPage(next, true);
    view.stepFocus(buttonStep(dpad[0], dpad[1]), buttonStep(dpad[2], dpad[3]));
    return false;
}

fn updateBarKeys(inv: *resource.Inventory) void {
    if (zhu.action.pressed(.hotbar)) {
        view.toggleBar();
        if (!view.barVisible) barTip = null;
    }

    const keys = zhu.action.get(.hotbars);
    std.debug.assert(keys.len == inv.bag.hotbar.len);
    for (keys, 0..) |code, index| {
        if (!zhu.key.pressed(code)) continue;
        inv.bag.select(index);
        return;
    }

    if (view.bagVisible) return;
    const prev = zhu.action.pressed(.hotbar_prev);
    const next = zhu.action.pressed(.hotbar_next);
    if (prev != next) inv.bag.stepBar(next);
}

fn buttonStep(before: zhu.key.Code, after: zhu.key.Code) i32 {
    const back: i32 = @intFromBool(zhu.key.pressed(before));
    return @as(i32, @intFromBool(zhu.key.pressed(after))) - back;
}

fn slotToBagIndex(inv: *const resource.Inventory, slot: Slot) ?usize {
    return switch (slot) {
        .bag => |index| index,
        .bar => inv.bag.first(slotItem(inv, slot) orelse return null),
    };
}

fn slotItem(inv: *const resource.Inventory, slot: Slot) ?ItemId {
    return switch (slot) {
        .bag => |index| if (inv.bag.get(index)) |s| s.item else null,
        .bar => |bar| if (inv.bag.barStack(bar)) |s| s.item else null,
    };
}

fn useSlot(inv: *const resource.Inventory) ?usize {
    if (!view.bagVisible) return null;
    const index = view.focus orelse return null;
    if (index / pageSize != view.page) return null;
    const stack = inv.bag.get(index) orelse return null;
    return if (config.Item.get(stack.item).product != null) index else null;
}

fn useItem(
    inv: *resource.Inventory,
    notice: *resource.Notice.Message,
    index: usize,
) void {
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

pub fn draw(world: *const ecs.World) void {
    const inv = world.getResource(resource.Inventory);
    view.draw(&inv.bag, Icons{});
    if (!view.idle()) return;

    if (zhu.window.isCursorShown()) {
        if (view.hover()) |hovered| {
            if (drawTooltip(inv, hovered)) return;
        }
    }

    if (barTip) |bar| {
        if (drawTooltip(inv, .{ .bar = bar })) return;
    }
    drawFocusTooltip(inv);
}

fn drawTooltip(inv: *const resource.Inventory, slot: Slot) bool {
    const kind = slotItem(inv, slot) orelse return false;
    if (slot == .bar) {
        const x = view.bar.rect(slot.bar).center().x;
        item.drawTooltip(kind, .{ .above = .xy(x, view.bar.position.y) });
    } else {
        item.drawTooltip(kind, .mouse);
    }
    return true;
}

fn drawFocusTooltip(inv: *const resource.Inventory) void {
    if (!view.bagVisible) return;
    const index = view.focus orelse return;
    if (index / pageSize != view.page) return;
    const stack = inv.bag.get(index) orelse return;
    item.drawTooltip(stack.item, .{ .beside = view.bag.bounds() });
}
