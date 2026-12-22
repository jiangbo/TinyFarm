const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const item = @import("item.zig");
const resource = @import("../resource.zig");

const widget = zhu.extend.widget;
const Rect = zhu.Rect;
const Inventory = resource.Inventory;
const gold = zhu.Color.rgba(224, 175, 104, 255);
const blue = zhu.Color.rgba(122, 162, 247, 255);

pub const Tab = enum { bag, equipment, quest, map, options };

const layout: struct {
    menu: widget.Menu,
    toolbar: Rect,
    bag: struct {
        buttons: widget.ButtonGroup,
        footer: Rect,
        discard: widget.Menu,
        slots: zhu.extend.slot.Panel,
        bar: zhu.extend.slot.Panel,
        hud: zhu.extend.slot.Panel,
    },
    quest: struct {
        activeHeight: f32,
        completedHeight: f32,
    },
    party: struct {
        position: zhu.Vector2,
        size: zhu.Vector2,
        gap: f32,
    },
} = @import("inventory.zon");

const toolbar = layout.toolbar;
const closeRect = layout.menu.buttons.items[panel.closeEvent].shape.rect;
const pageOrigin = layout.bag.bar.position;

pub fn reset() void {
    bag.savedBarVisible = true;
    close();
}

pub fn close() void {
    bag.resetView();
    bag.view.barVisible = bag.savedBarVisible;
    bag.view.bar = layout.bag.hud;
}

pub fn open(tab: Tab) void {
    bag.savedBarVisible = bag.view.barVisible;
    setTab(tab);
}

fn setTab(tab: Tab) void {
    panel.active = tab;
    panel.menu = layout.menu;
    bag.resetView();
    bag.view.bar = layout.bag.bar;
    bag.view.bagVisible = tab == .bag;
}

/// 只消费页签快捷键，不处理面板指针输入。
pub fn takeShortcut() ?Tab {
    const index = layout.menu.buttons.takeShortcut() orelse return null;
    return panel.tabs[index];
}

pub fn updateHud(world: *const ecs.World) void {
    bag.updateHud(world);
}

/// 返回本帧是否请求关闭菜单。
pub fn update(world: *const ecs.World) bool {
    defer zhu.touch.block();
    if (bag.discard.pending != null) {
        bag.discard.update(world.getResource(Inventory));
        return false;
    }
    if (panel.update(bag.view.busy())) |event| {
        if (event == panel.closeEvent) return true;
        const target = panel.tabs[event];
        if (target != panel.active) setTab(target);
        return false;
    }
    if (panel.active == .bag) bag.update(world);
    return false;
}

pub fn drawHud(world: *const ecs.World) void {
    bag.drawSlots(world.getResource(Inventory));
}

pub fn draw(world: *const ecs.World) void {
    panel.draw();
    party.draw(world.getResource(resource.Avatar));
    switch (panel.active) {
        .bag => bag.draw(world),
        .quest => quest.draw(world.getResource(resource.Quest)),
        .equipment, .map, .options => {},
    }
}

const panel = struct {
    // ZON 的事件编号和按钮顺序与 Tab 一致，最后一个按钮关闭面板。
    const tabs = std.enums.values(Tab);
    const closeEvent = tabs.len;
    var active: Tab = .bag;
    var menu: widget.Menu = layout.menu;

    fn update(busy: bool) ?u16 {
        if (zhu.action.takePressed(.cancel)) return closeEvent;
        if (takeShortcut()) |tab| {
            return if (tab == active) closeEvent else @backingInt(tab);
        }
        if (busy) return null;

        const event = menu.update(.{ .nav = .none, .selectOnHover = false });
        // 当前页签由下划线标识，按钮只保留悬停和按下反馈。
        menu.buttons.selected = null;
        if (event != null) return event;
        const prev = zhu.action.pressed(.hotbar_prev);
        const next = zhu.action.pressed(.hotbar_next);
        if (prev == next) return null;
        const step: usize = if (next) 1 else tabs.len - 1;
        const index: usize = @backingInt(active);
        return @intCast((index + step) % tabs.len);
    }

    fn draw() void {
        menu.drawImage();
        const linePos = toolbar.min.addY(toolbar.size.y + 4);
        const divider = Rect.init(linePos, .xy(toolbar.size.x, 1));
        zhu.batch.drawShape(divider, .{ .color = .rgba(217, 168, 138, 102) });
        const rect = menu.buttons.items[@backingInt(active)].shape.rect;
        const line = rect.place(.xy(rect.size.x, 2), .xy(0, 1));
        zhu.batch.drawShape(line, .{ .color = blue });
    }
};

const bag = struct {
    const ItemId = config.Item.Id;
    const View = Inventory.Bag.View;
    const Slot = zhu.extend.slot.Slot;
    const dpad = [_]zhu.key.Code{ .PAD_LEFT, .PAD_RIGHT, .PAD_UP, .PAD_DOWN };
    const footer = layout.bag.footer;
    const trashRect = layout.bag.buttons.items[@backingInt(Action.trash)].shape.rect;
    const useRect = layout.bag.buttons.items[@backingInt(Action.use)].shape.rect;
    const Icons = struct {
        pub fn icon(_: Icons, kind: ItemId) zhu.Image {
            return zhu.image(config.Item.get(kind).icon);
        }
    };

    const Action = enum { sort, trash, use };
    var buttons = layout.bag.buttons;
    var savedBarVisible = true;
    var barTip: ?usize = null;
    var view: View = .{
        .bag = layout.bag.slots,
        .bar = layout.bag.hud,
        .dragScale = 1.25,
    };

    fn resetView() void {
        barTip = null;
        discard.pending = null;
        buttons.reset();
        view.reset();
    }

    fn updateHud(world: *const ecs.World) void {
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
    }

    fn update(world: *const ecs.World) void {
        const inv = world.getResource(Inventory);
        if (!view.busy()) {
            const disableUse = useSlot(inv) == null;
            buttons.disabled = if (disableUse) &.{@backingInt(Action.use)} else &.{};
            if (buttons.updateEnum(Action, .zero, .{})) |action| {
                switch (action) {
                    .use => useSelected(world, inv),
                    .sort => {
                        inv.sort();
                        view.focus = null;
                        barTip = null;
                    },
                    .trash => if (view.focus) |index| discard.open(inv, index),
                }
                return;
            }
            view.stepFocus(buttonStep(dpad[0], dpad[1]), buttonStep(dpad[2], dpad[3]));
        }
        _ = selectBarKey(inv);
        updateSlots(world, inv, zhu.action.takePressed(.use_item));
    }

    fn updateSlots(world: *const ecs.World, inv: *Inventory, use: bool) void {
        if (zhu.frameCount() != view.updatedFrame +% 1 or zhu.input.press.pressed) {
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
                    discard.open(inv, index);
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

    fn draw(world: *const ecs.World) void {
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
        if (discard.pending) |pending| return discard.draw(pending);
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

    fn drawUseButton(enabled: bool) void {
        const pressed = buttons.buttonState(@backingInt(Action.use)) == .pressed;
        const hovered = buttons.hovered() == @backingInt(Action.use);
        const highlight = enabled and (pressed or hovered);
        const border = if (highlight) gold else zhu.Color.gray(255, 144);
        zhu.batch.drawRectBorder(useRect, .{ .color = border });
        zhu.text.drawI18n(.@"inventory.action.use", useRect.center(), .{
            .anchor = .center,
            .color = if (enabled) zhu.Color.white else zhu.Color.gray(255, 112),
            .scale = zhu.text.sizeToScale(14),
        });
    }

    fn drawIcon(action: Action, icon: zhu.Image.Name) void {
        const index = @backingInt(action);
        const hovered = buttons.hovered() == index;
        const style = widget.Button.StateStyle{
            .padding = 2,
            .paint = .{
                .image = .{ .name = icon },
                .color = if (hovered) .white else .rgba(216, 222, 233, 208),
            },
        };
        buttons.items[index].drawImage(.zero, style);
    }

    fn drawInventory(inv: *const Inventory) void {
        const pressed = buttons.buttonState(@backingInt(Action.sort)) == .pressed;
        if (pressed) {
            drawIcon(.sort, .@"ui/button/sort/pressed");
        } else {
            drawIcon(.sort, .@"ui/button/sort");
        }

        const pos = view.draggingPos(&inv.bag);
        const trashOpen = buttons.buttonState(@backingInt(Action.trash)) == .pressed or
            (pos != null and trashRect.contains(pos.?));
        if (trashOpen) {
            drawIcon(.trash, .@"ui/button/trash/open");
        } else {
            drawIcon(.trash, .@"ui/button/trash");
        }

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

    const discard = struct {
        const Discard = struct {
            index: usize,
            stack: Inventory.Stack,
        };

        var pending: ?Discard = null;
        var dialog: widget.Menu = layout.bag.discard;

        fn open(inv: *const Inventory, index: usize) void {
            const stack = inv.bag.get(index) orelse return;
            pending = .{ .index = index, .stack = stack };
            dialog.overlay = layout.menu.overlay;
            dialog.panel.paint = layout.menu.panel.paint;
            dialog.title.option.scale = zhu.text.sizeToScale(16);
            dialog.centerInWindow();
            dialog.reset();
            dialog.buttons.selected = 1; // 默认选中取消。
        }

        fn update(inv: *Inventory) void {
            if (zhu.action.takePressed(.inventory)) {
                pending = null;
                return;
            }
            const event = dialog.update(.{}) orelse return;
            const request = pending.?;
            pending = null;
            if (event != 0) return;

            const current = inv.bag.get(request.index) orelse return;
            if (!std.meta.eql(current, request.stack)) return;
            inv.bag.clearAt(request.index);
            view.focus = null;
        }

        fn draw(request: Discard) void {
            dialog.drawImage();
            const stack = request.stack;
            const name = zhu.i18n.get(config.Item.get(stack.item).name);
            const args = .{ .item = name, .count = stack.count };
            const title = zhu.i18n.Name.@"inventory.action.discard_item_count";
            dialog.title.drawI18nFmt(title, args, dialog.position);

            const group = &dialog.buttons;
            for (group.items, 0..) |button, index| {
                const rect = button.shape.rect.offset(dialog.position);
                const color = if (group.selected == index) gold else zhu.Color.white;
                zhu.batch.drawRectBorder(rect, .{ .color = color });
                zhu.text.draw(button.label.toText(), rect.center(), .{
                    .anchor = .center,
                    .color = color,
                    .scale = zhu.text.sizeToScale(14),
                });
            }
        }
    };
};

const quest = struct {
    fn draw(quests: *const resource.Quest) void {
        const muted = zhu.Color.rgba(169, 177, 214, 255);
        var pos = pageOrigin;
        const sections = [_]struct {
            title: zhu.i18n.Name,
            empty: zhu.i18n.Name,
            height: f32,
            completed: bool,
        }{
            .{
                .height = layout.quest.activeHeight,
                .completed = false,
                .title = .@"inventory.quest.active_title",
                .empty = .@"inventory.quest.active_empty",
            },
            .{
                .height = layout.quest.completedHeight,
                .completed = true,
                .title = .@"inventory.quest.completed_title",
                .empty = .@"inventory.quest.completed_empty",
            },
        };
        for (sections) |section| {
            const completed = section.completed;
            if (completed) {
                const divider = Rect.init(pos.addY(8), .xy(toolbar.size.x, 1));
                zhu.batch.drawShape(divider, .{ .color = .rgba(217, 168, 138, 68) });
                pos = pos.addY(22);
            }
            zhu.text.drawI18n(section.title, pos, .{
                .shadow = .{ .color = .gray(0, 204) },
            });
            pos = pos.addY(24);
            const start = pos.y;
            for (std.enums.values(resource.Quest.Id)) |id| {
                const entry = quests.get(id);
                if (entry.status == .available) continue;
                if ((entry.status == .completed) != completed) continue;
                const height = section.height;
                const card = Rect.init(pos, .xy(toolbar.size.x, height));
                drawCard(card, config.Quest.get(id), entry);
                pos = pos.addY(height + 6);
            }
            if (pos.y == start) {
                zhu.text.drawI18n(section.empty, pos, .{ .color = muted });
                pos = pos.addY(20);
            }
        }
    }

    fn drawCard(card: Rect, data: config.Quest, entry: resource.Quest.Entry) void {
        zhu.batch.drawShape(card, .{ .color = .rgba(36, 40, 59, 204) });
        zhu.batch.drawRectBorder(card, .{ .color = .rgba(65, 72, 104, 255) });
        const pos = card.min.addXY(10, 10);
        zhu.text.drawI18n(data.title, pos, .{
            .color = .gray(247, 255),
            .shadow = .{ .color = .gray(0, 170) },
        });
        const status: zhu.i18n.Name = switch (entry.status) {
            .available => unreachable,
            .active => .@"inventory.quest.status.in_progress",
            .ready => .@"inventory.quest.status.ready",
            .completed => .@"inventory.quest.status.completed",
        };
        const completed = entry.status == .completed;
        const scale = zhu.text.sizeToScale(14);
        zhu.text.drawI18n(status, pos.addXY(card.size.x - 20, 1), .{
            .anchor = .xy(1, 0),
            .scale = scale,
            .color = if (completed) .rgba(125, 207, 255, 255) else gold,
        });
        if (completed) return;

        zhu.text.drawI18n(data.description, pos.addY(22), .{
            .scale = scale,
            .color = .rgba(169, 177, 214, 255),
        });
        switch (data.objective) {
            .defeat => |target| {
                const args = .{
                    .enemy = zhu.i18n.get(config.Enemy.get(target.enemy).name),
                    .current = entry.progress,
                    .count = target.count,
                };
                const key = .@"inventory.quest.progress.defeat_enemy_count";
                zhu.text.drawI18nFmt(key, args, pos.addY(44), .{
                    .scale = scale,
                    .color = .rgba(120, 136, 189, 255),
                });
            },
        }
    }
};

const party = struct {
    fn draw(avatar: *const resource.Avatar) void {
        const card = zhu.NineImage.init(zhu.image(.@"ui/portrait/frame"), .{
            .min = .all(9),
            .max = .all(9),
        });
        var rect = Rect.init(layout.party.position, layout.party.size);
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
            rect.move(.xy(0, rect.size.y + layout.party.gap));
        }
    }
};
