const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const item = @import("item.zig");
const resource = @import("../resource.zig");

const ItemId = config.Item.Id;
const View = Inventory.Bag.View;
const Slot = zhu.extend.slot.Slot;
const Tab = enum { inventory, equipment, quest, map, options };
const tabs = std.enums.values(Tab);
const TabInfo = struct {
    shortcut: zhu.action.Action,
    icon: zhu.Image.Name,
};
const widget = zhu.extend.widget;
const Rect = zhu.Rect;
const Inventory = resource.Inventory;
const dpad = [_]zhu.key.Code{ .PAD_LEFT, .PAD_RIGHT, .PAD_UP, .PAD_DOWN };

const layout: struct {
    overlay: zhu.Color,
    panel: widget.Panel,
    tabs: zhu.enums.FieldStruct(Tab, TabInfo),
    discard: widget.Menu,
    padding: f32,
    buttonSize: f32,
    buttonGap: f32,
    partySize: zhu.Vector2,
    partyGap: f32,
    bag: zhu.extend.slot.Panel,
    bar: zhu.extend.slot.Panel,
    hud: zhu.extend.slot.Panel,
} = @import("inventory.zon");

const tabInfo = zhu.enums.array.fromFields(Tab, TabInfo, layout.tabs);
const panel = Rect.init(layout.panel.position, layout.panel.size);
const content = panel.pad(.all(layout.padding));
const origin = content.min;
const toolbar = Rect.init(origin, .xy(layout.bag.size.x, layout.buttonSize));
const buttonStepX = layout.buttonSize + layout.buttonGap;
const trashRect = toolbar.place(.all(layout.buttonSize), .xy(1, 0));
const sortRect = trashRect.offset(.xy(-buttonStepX, 0));
const closeRect = content.place(.all(layout.buttonSize), .xy(1, 0));
const footer = Rect.init(.xy(origin.x, content.max().y - 36), .xy(toolbar.size.x, 36));
const useRect = footer.place(.xy(92, 36), .xy(1, 0));
const gold = zhu.Color.rgba(224, 175, 104, 255);
const blue = zhu.Color.rgba(122, 162, 247, 255);

const Icons = struct {
    pub fn icon(_: Icons, kind: ItemId) zhu.Image {
        return zhu.image(config.Item.get(kind).icon);
    }
};

// 事件编号与按钮索引一致，非背包页只显示标签和关闭按钮。
const closeIndex: u16 = tabs.len;
const sortIndex = closeIndex + 1;
const trashIndex = sortIndex + 1;
const useIndex = trashIndex + 1;
const menuButtons = blk: {
    var items: [useIndex + 1]widget.Button = undefined;
    var rect = Rect.init(origin, .all(layout.buttonSize));
    for (items[0..tabs.len], 0..) |*button, i| {
        button.* = .{ .shape = .{ .rect = rect }, .event = @intCast(i) };
        rect.move(.xy(buttonStepX, 0));
    }
    items[closeIndex] = .{ .shape = .{ .rect = closeRect }, .event = closeIndex };
    items[sortIndex] = .{ .shape = .{ .rect = sortRect }, .event = sortIndex };
    items[trashIndex] = .{ .shape = .{ .rect = trashRect }, .event = trashIndex };
    items[useIndex] = .{ .shape = .{ .rect = useRect }, .event = useIndex };
    break :blk items;
};

var activeTab: Tab = .inventory;
var savedBarVisible = true;
var barTip: ?usize = null;
var view: View = .{ .bag = layout.bag, .bar = layout.hud, .dragScale = 1.25 };
var buttons: widget.ButtonGroup = .{};

pub fn reset() void {
    savedBarVisible = true;
    close();
}

fn resetView() void {
    barTip = null;
    discard = null;
    view.reset();
}

pub fn close() void {
    resetView();
    view.barVisible = savedBarVisible;
    view.bar = layout.hud;
}

fn setTab(tab: Tab) void {
    activeTab = tab;
    const count = if (tab == .inventory) menuButtons.len else sortIndex;
    buttons = .{ .items = menuButtons[0..count] };
    resetView();
    view.bar = layout.bar;
    view.bagVisible = tab == .inventory;
}

fn tabShortcut() ?Tab {
    for (tabs) |tab| {
        if (zhu.action.takePressed(tabInfo.get(tab).shortcut)) return tab;
    }
    return null;
}

/// 返回本帧是否打开了菜单。
pub fn updateHud(world: *const ecs.World) bool {
    if (tabShortcut()) |target| {
        savedBarVisible = view.barVisible;
        setTab(target);
        return true;
    }
    if (zhu.action.pressed(.hotbar)) {
        view.toggleBar();
        if (!view.barVisible) barTip = null;
    }
    const inv = world.getResource(Inventory);
    if (!selectBarKey(inv)) {
        const prev = zhu.action.pressed(.hotbar_prev);
        const next = zhu.action.pressed(.hotbar_next);
        if (prev != next) inv.bag.stepBar(next);
    }
    updateSlots(world, inv, false);
    return false;
}

fn cancelPressed() bool {
    return zhu.key.takePressed(.PAD_EAST) or zhu.key.takePressed(.ESCAPE);
}

/// 返回本帧是否请求关闭菜单。
pub fn update(world: *const ecs.World) bool {
    defer zhu.touch.block();
    const inv = world.getResource(Inventory);
    if (discard != null) {
        updateDiscard(inv);
        return false;
    }
    if (cancelPressed()) return true;
    const tab = activeTab;
    if (tabShortcut()) |target| {
        if (target == tab) return true;
        setTab(target);
        return false;
    }
    if (!view.busy()) {
        const disableUse = tab == .inventory and useSlot(inv) == null;
        buttons.disabled = if (disableUse) &.{useIndex} else &.{};
        const clicked = buttons.update(.zero, .{});
        if (clicked) |index| {
            if (index == closeIndex) return true;
            if (index < tabs.len) {
                const target = tabs[index];
                if (tab != target) setTab(target);
                return false;
            }
        }
        const prev = zhu.action.pressed(.hotbar_prev);
        const next = zhu.action.pressed(.hotbar_next);
        if (prev != next) {
            const step: usize = if (next) 1 else tabs.len - 1;
            setTab(tabs[(@as(usize, @backingInt(tab)) + step) % tabs.len]);
            return false;
        }
        if (clicked == useIndex) {
            useSelected(world, inv);
            return false;
        }
        if (clicked == sortIndex) {
            inv.sort();
            view.focus = null;
            barTip = null;
            return false;
        }
        if (clicked == trashIndex) {
            if (view.focus) |index| requestDiscard(inv, index);
            return false;
        }
    }
    if (tab != .inventory) return false;
    if (!view.busy()) {
        view.stepFocus(buttonStep(dpad[0], dpad[1]), buttonStep(dpad[2], dpad[3]));
    }
    _ = selectBarKey(inv);
    updateSlots(world, inv, zhu.action.takePressed(.use_item));
    return false;
}

fn updateSlots(world: *const ecs.World, inv: *Inventory, use: bool) void {
    if (zhu.frameCount() != view.updatedFrame +% 1 or zhu.window.press.pressed) {
        barTip = null;
    }
    const event = view.update(&inv.bag);
    if (event) |ev| switch (ev) {
        .left => |slot| switch (slot) {
            .bag => |index| {
                const hasItem = inv.bag.get(index) != null;
                view.focus = if (hasItem) index else null;
            },
            .bar => |bar| {
                view.focus = null;
                barTip = if (inv.bag.barStack(bar) != null) bar else null;
            },
        },
        .right => |slot| {
            const index = slotToBagIndex(inv, slot) orelse return;
            useItem(inv, world.getResource(resource.Notice).item(), index);
        },
        .drop => |drop| {
            if (view.bagVisible and trashRect.contains(drop.pos)) {
                const index = slotToBagIndex(inv, drop.slot) orelse return;
                requestDiscard(inv, index);
            } else if (drop.slot == .bar) {
                inv.bag.unbind(drop.slot.bar);
            }
        },
        .button => unreachable,
    };
    if (view.busy() or event != null) return;
    if (!zhu.mouse.blocked and zhu.key.pressed(.MOUSE_RIGHT)) {
        inv.bag.select(null);
        return;
    }

    if (use) useSelected(world, inv);
}

fn useSelected(world: *const ecs.World, inv: *Inventory) void {
    const index = useSlot(inv) orelse return;
    useItem(inv, world.getResource(resource.Notice).item(), index);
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

fn buttonStep(before: zhu.key.Code, after: zhu.key.Code) i32 {
    const back: i32 = @intFromBool(zhu.key.pressed(before));
    return @as(i32, @intFromBool(zhu.key.pressed(after))) - back;
}

fn slotToBagIndex(inv: *const Inventory, slot: Slot) ?usize {
    return switch (slot) {
        .bag => |index| index,
        .bar => inv.bag.first(inv.bag.slotItem(slot) orelse return null),
    };
}

fn useSlot(inv: *const Inventory) ?usize {
    const index = view.focus orelse return null;
    const stack = inv.bag.get(index) orelse return null;
    return if (config.Item.get(stack.item).product != null) index else null;
}

fn useItem(
    inv: *Inventory,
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

pub fn drawHud(world: *const ecs.World) void {
    drawSlots(world.getResource(Inventory));
}

pub fn draw(world: *const ecs.World) void {
    const tab = activeTab;
    drawMenu(world, tab);
    if (tab != .inventory) return;
    const inv = world.getResource(Inventory);
    drawInventory(inv);
    const message = world.getResource(resource.Notice).item();
    if (message.timer > 0) {
        const pos = toolbar.max().addXY(10, -toolbar.size.y / 2);
        zhu.text.draw(message.text(), pos, .{
            .anchor = .xy(0, 0.5),
            .max = closeRect.min.x - pos.x - 6,
            .scale = zhu.text.sizeToScale(12),
        });
    }
    drawSlots(inv);
}

fn drawSlots(inv: *const Inventory) void {
    if (view.barVisible) view.drawBar(&inv.bag, Icons{});
    if (view.bagVisible) {
        view.drawBag(&inv.bag, Icons{});
        drawSelection(inv);
    }
    view.drawDrag(&inv.bag, Icons{});
    if (discard) |pending| return drawDiscard(pending);
    if (!view.idle()) return;

    if (zhu.window.isCursorShown()) {
        if (view.hover()) |hovered| {
            if (drawTooltip(inv, hovered)) return;
        }
    }

    if (barTip) |bar| {
        if (drawTooltip(inv, .{ .bar = bar })) return;
    }
    if (!zhu.window.isCursorShown()) {
        if (view.focus) |index| _ = drawTooltip(inv, .{ .bag = index });
    }
}

fn drawTooltip(inv: *const Inventory, slot: Slot) bool {
    const kind = inv.bag.slotItem(slot) orelse return false;
    if (view.bagVisible and (slot == .bar or !zhu.window.isCursorShown())) {
        item.drawTooltip(kind, .{ .beside = view.bag.bounds() });
    } else if (slot == .bar) {
        const x = view.bar.rect(slot.bar).center().x;
        item.drawTooltip(kind, .{ .above = .xy(x, view.bar.position.y) });
    } else {
        item.drawTooltip(kind, .mouse);
    }
    return true;
}

const Discard = struct {
    index: usize,
    stack: Inventory.Stack,
};

var discard: ?Discard = null;
var discardMenu: widget.Menu = layout.discard;

fn requestDiscard(inv: *const Inventory, index: usize) void {
    const stack = inv.bag.get(index) orelse return;
    discard = .{ .index = index, .stack = stack };
    discardMenu.overlay = layout.overlay;
    discardMenu.panel.paint = layout.panel.paint;
    discardMenu.title.option.scale = zhu.text.sizeToScale(16);
    discardMenu.centerInWindow();
    discardMenu.reset();
    discardMenu.buttons.selected = 1; // 默认选中取消。
}

fn updateDiscard(inv: *Inventory) void {
    if (zhu.action.takePressed(.inventory)) {
        discard = null;
        return;
    }
    const event = discardMenu.update(.{}) orelse return;
    const pending = discard.?;
    discard = null;
    if (event != 0) return;

    const current = inv.bag.get(pending.index) orelse return;
    if (!std.meta.eql(current, pending.stack)) return;
    inv.bag.clearAt(pending.index);
    view.focus = null;
}

fn drawDiscard(pending: Discard) void {
    discardMenu.drawImage();
    const stack = pending.stack;
    const name = zhu.i18n.get(config.Item.get(stack.item).name);
    const args = .{ .item = name, .count = stack.count };
    const title = zhu.i18n.Name.@"inventory.action.discard_item_count";
    discardMenu.title.drawI18nFmt(title, args, discardMenu.position);

    const group = &discardMenu.buttons;
    for (group.items, 0..) |button, index| {
        const rect = button.shape.rect.offset(discardMenu.position);
        const color = if (group.selected == index) gold else zhu.Color.white;
        zhu.batch.drawRectBorder(rect, .{ .color = color });
        zhu.text.draw(button.label.toText(), rect.center(), .{
            .anchor = .center,
            .color = color,
            .scale = zhu.text.sizeToScale(14),
        });
    }
}

fn drawMenu(world: *const ecs.World, active: Tab) void {
    zhu.batch.drawShape(zhu.camera.windowRect(), .{ .color = layout.overlay });
    layout.panel.draw(.zero);
    const divider = Rect.init(origin.addY(toolbar.size.y + 4), .xy(toolbar.size.x, 1));
    zhu.batch.drawShape(divider, .{ .color = .rgba(217, 168, 138, 102) });
    for (tabs, 0..) |tab, i| {
        drawIcon(tabInfo.get(tab).icon, i);
        if (tab == active) {
            const rect = buttons.items[i].shape.rect;
            const line = rect.place(.xy(rect.size.x, 2), .xy(0, 1));
            zhu.batch.drawShape(line, .{ .color = blue });
        }
    }
    const closeIcon: zhu.Image.Name = if (buttons.buttonState(closeIndex) == .pressed)
        .@"ui/button/close/pressed"
    else
        .@"ui/button/close/normal";
    zhu.batch.drawImageRect(zhu.image(closeIcon), closeRect, .{});
    drawParty(world.getResource(resource.Avatar));
}

fn drawIcon(icon: zhu.Image.Name, index: usize) void {
    const rect = buttons.items[index].shape.rect;
    const paint = widget.Paint{
        .image = .{ .name = icon },
        .color = if (buttons.hovered() == index) .white else .rgba(216, 222, 233, 208),
    };
    paint.draw(.{ .rect = rect.pad(.all(2)) }, null);
}

fn drawParty(avatar: *const resource.Avatar) void {
    const card = zhu.NineImage.init(zhu.image(.@"ui/portrait/frame"), .{
        .min = .all(9),
        .max = .all(9),
    });
    var rect = content.place(layout.partySize, .xy(1, 0));
    rect.min.y = layout.bar.position.y;
    for (0..4) |i| {
        const pos = rect.min;
        const alpha: u8 = if (i == 0) 255 else 115;
        zhu.batch.drawNine(card, rect, .{ .color = .gray(255, alpha) });
        const option: zhu.text.Option = .{
            .scale = zhu.text.sizeToScale(14),
            .anchor = .xy(0, 0.5),
            .max = 98,
        };
        const label = pos.addXY(60, 29);
        if (i == 0) {
            avatar.drawPortrait(pos.addXY(6, 5), 48);
            zhu.text.draw(std.mem.sliceTo(&avatar.name, 0), label, option);
        } else {
            zhu.text.drawI18n(.@"inventory.party.empty", label, option);
        }
        rect.move(.xy(0, rect.size.y + layout.partyGap));
    }
}

fn drawUseButton(enabled: bool) void {
    const pressed = buttons.buttonState(useIndex) == .pressed;
    const highlight = enabled and (pressed or buttons.hovered() == useIndex);
    const border = if (highlight) gold else zhu.Color.gray(255, 144);
    zhu.batch.drawRectBorder(useRect, .{ .color = border });
    zhu.text.drawI18n(.@"inventory.action.use", useRect.center(), .{
        .anchor = .center,
        .color = if (enabled) zhu.Color.white else zhu.Color.gray(255, 112),
        .scale = zhu.text.sizeToScale(14),
    });
}

fn drawInventory(inv: *const Inventory) void {
    const sort: zhu.Image.Name = if (buttons.buttonState(sortIndex) == .pressed)
        .@"ui/button/sort/pressed"
    else
        .@"ui/button/sort";
    drawIcon(sort, sortIndex);
    const pos = view.draggingPos(&inv.bag);
    const open = buttons.buttonState(trashIndex) == .pressed or
        (pos != null and trashRect.contains(pos.?));
    drawIcon(if (open) .@"ui/button/trash/open" else .@"ui/button/trash", trashIndex);

    drawUseButton(useSlot(inv) != null);

    const divider = Rect.init(footer.min.addY(-7), .xy(footer.size.x, 1));
    zhu.batch.drawShape(divider, .{ .color = .rgba(217, 168, 138, 68) });
    const scale = zhu.text.sizeToScale(14);
    const amount = .{ .amount = inv.gold };
    const goldPos = footer.min.addY(footer.size.y / 2);
    zhu.text.drawI18nFmt(.@"inventory.party.gold_label", amount, goldPos, .{
        .anchor = .xy(0, 0.5),
        .scale = scale,
        .color = gold,
    });
    const args = .{ .used = inv.bag.usedSlots(), .total = Inventory.capacity };
    const capacityPos = useRect.min.addXY(-16, useRect.size.y / 2);
    zhu.text.drawI18nFmt(.@"inventory.capacity_label", args, capacityPos, .{
        .anchor = .xy(1, 0.5),
        .scale = scale,
        .color = .rgba(169, 177, 214, 255),
    });
}

fn drawSelection(inv: *const Inventory) void {
    if (view.focus) |index| {
        zhu.batch.drawRectBorder(view.bag.rect(index).pad(.all(-1)), .{
            .color = blue,
        });
    }
    if (inv.bag.selected) |bar| {
        zhu.batch.drawRectBorder(view.bar.rect(bar).pad(.all(-1)), .{
            .color = gold,
        });
    }
    const option: zhu.text.Option = .{
        .color = .gray(255, 170),
        .shadow = .{ .color = .{ .a = 170 } },
        .scale = zhu.text.sizeToScale(10),
    };
    for (view.bar.slots, 0..) |_, i| {
        const pos = view.bar.rect(i).min.addXY(1, 0);
        zhu.text.drawNumber((i + 1) % 10, pos, option);
    }
}
