const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const Bag = @import("Bag.zig");
const resource = @import("../resource.zig");

const widget = zhu.extend.widget;
const Rect = zhu.Rect;
const Inventory = resource.Inventory;
const gold = zhu.Color.rgba(224, 175, 104, 255);
const blue = zhu.Color.rgba(122, 162, 247, 255);

pub const Tab = enum { bag, equipment, quest, map, options };

const layout: struct {
    menu: widget.Menu,
    tabTooltip: widget.Tooltip,
    toolbar: Rect,
    toolbarDivider: widget.Panel,
    bag: struct {
        sort: widget.ClickButton,
        trash: widget.ClickButton,
        footer: Rect,
        footerDivider: widget.Panel,
        message: widget.Label,
        gold: widget.Label,
        capacity: widget.Label,
        name: widget.Label,
        category: widget.Label,
        description: widget.Label,
        discard: widget.Menu,
        slots: zhu.extend.slot.Panel,
        bar: zhu.extend.slot.Panel,
        hud: zhu.extend.slot.Panel,
    },
    quest: struct {
        title: widget.Label,
        empty: widget.Label,
        status: widget.Label,
        card: widget.TextPanel,
        description: zhu.text.Option,
        progress: zhu.text.Option,
        completedHeight: f32,
    },
    party: struct {
        position: zhu.Vector2,
        size: zhu.Vector2,
        gap: f32,
    },
} = @import("inventory.zon");

const toolbar = layout.toolbar;
const pageOrigin = layout.bag.bar.position;

pub const defaultHotbar = Bag.initBar(layout.bag.hud);

pub fn open(tab: Tab) void {
    panel.active = tab;
    panel.menu = layout.menu;
    backpack.reset();
}

/// 只消费页签快捷键，不处理面板指针输入。
pub fn takeShortcut() ?Tab {
    const index = layout.menu.buttons.takeShortcut() orelse return null;
    return panel.tabs[index];
}

/// 返回本帧是否请求关闭菜单。
pub fn update(world: *const ecs.World) bool {
    defer zhu.touch.block();
    if (backpack.discard.pending != null) {
        backpack.discard.update(world.getResource(Inventory));
        return false;
    }
    if (panel.update(backpack.bag.view.busy())) |event| {
        if (event == panel.closeEvent) return true;
        const target = panel.tabs[event];
        if (target != panel.active) open(target);
        return false;
    }
    if (panel.active == .bag) backpack.update(world);
    return false;
}

pub fn draw(world: *const ecs.World) void {
    panel.draw();
    party.draw(world.getResource(resource.Avatar));
    switch (panel.active) {
        .bag => backpack.draw(world),
        .quest => quest.draw(world.getResource(resource.Quest)),
        .equipment, .map, .options => {},
    }
    panel.drawTabHint();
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
        layout.toolbarDivider.draw(toolbar.min);

        const rect = menu.buttons.items[@backingInt(active)].shape.rect;
        const line = rect.place(.xy(rect.size.x, 2), .xy(0, 1));
        zhu.batch.drawShape(line, .{ .color = blue });
    }

    fn drawTabHint() void {
        if (!zhu.window.isCursorShown()) return;
        const index = menu.buttons.hovered() orelse return;
        const button = menu.buttons.items[index];
        const shortcut = button.shortcut orelse return;
        const name = button.hint.toText();
        const keys = zhu.action.get(shortcut.action);
        var buffer: [128]u8 = undefined;
        var label = name;
        if (keys.len > 0) {
            label = zhu.format(&buffer, "{s} {s}", .{ name, @tagName(keys[0]) });
        }

        layout.tabTooltip.draw(label, zhu.mouse.pos);
    }
};

const backpack = struct {
    const ItemId = config.Item.Id;
    const style = layout.bag;
    const footer = style.footer;
    const trashRect = style.trash.shape.rect;
    const defaultBag = Bag.init(style.slots, style.bar);

    var sort = style.sort;
    var trash = style.trash;
    var bag = defaultBag;

    fn reset() void {
        discard.pending = null;
        sort = style.sort;
        trash = style.trash;
        bag = defaultBag;
    }

    fn update(world: *const ecs.World) void {
        const inv = world.getResource(Inventory);
        if (!bag.view.busy()) {
            // 已按住的按钮优先处理松手，另一按钮不接收第二个触点。
            if (trash.click.press == null and sort.update(.zero)) {
                inv.sort();
                bag.clearFocus();
                return;
            }
            if (!sort.click.pressed() and trash.update(.zero)) {
                if (bag.view.focus) |index| discard.open(inv, index);
                return;
            }
        }
        if (bag.update(world, trashRect)) |index| discard.open(inv, index);
    }

    fn draw(world: *const ecs.World) void {
        const inv = world.getResource(Inventory);
        const pos = bag.view.draggingPos(&inv.bag);
        drawButton(&sort, false);
        drawButton(&trash, pos != null and trashRect.contains(pos.?));
        drawFooter(inv);
        const message = world.getResource(resource.Notice).item();
        if (message.timer > 0) {
            style.message.drawText(message.text(), toolbar.min.addX(toolbar.size.x));
        }
        bag.draw(world);
        if (discard.pending) |pending| discard.draw(pending);
    }

    fn drawButton(button: *const widget.ClickButton, dragOver: bool) void {
        if (!dragOver and zhu.input.lastDevice == .mouse) return button.draw(.zero);

        // 触屏按下和拖拽经过只换图，不使用鼠标悬停的高亮。
        var icon = button.style.normal;
        if (dragOver or button.click.pressed()) {
            icon.paint.image = button.style.pressed.paint.image;
        }
        icon.drawImage(button.shape);
    }

    fn drawFooter(inv: *const Inventory) void {
        style.footerDivider.draw(footer.min);
        const right = footer.min.addX(footer.size.x);
        const amount = .{ .amount = inv.gold };
        style.gold.drawI18nFmt(.@"inventory.party.gold_label", amount, right);
        const args = .{ .used = inv.bag.usedSlots(), .total = Inventory.capacity };
        style.capacity.drawI18nFmt(.@"inventory.capacity_label", args, right);

        const slot = bag.focusedSlot() orelse return;
        if (inv.bag.slotItem(slot)) |kind| drawDetail(kind);
    }

    fn drawDetail(kind: ItemId) void {
        const data = config.Item.get(kind);
        const name = zhu.i18n.get(data.name);
        const width = zhu.text.measure(name, style.name.option).x;
        style.name.drawText(name, footer.min);
        const nameEnd = footer.min.add(style.name.position).addX(width);
        style.category.drawI18n(data.category, nameEnd);
        style.description.drawI18n(data.description, footer.min);
    }

    const discard = struct {
        const Discard = struct {
            index: usize,
            stack: Inventory.Stack,
        };

        var pending: ?Discard = null;
        var dialog: widget.Menu = style.discard;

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
            bag.view.focus = null;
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
    const Quest = config.Quest;
    const Entry = resource.Quest.Entry;
    const style = layout.quest;

    fn draw(quests: *const resource.Quest) void {
        const titleHeight = 24;
        const cardGap = 6;
        const ids = std.enums.values(Quest.Id);
        var pos = pageOrigin;

        style.title.drawI18n(.@"inventory.quest.active_title", pos);
        pos.y += titleHeight;
        const activeStart = pos.y;
        for (ids) |id| {
            const entry = quests.get(id);
            if (entry.status != .active and entry.status != .ready) continue;
            drawActiveCard(pos, Quest.get(id), entry);
            pos.y += style.card.size.y + cardGap;
        }
        if (pos.y == activeStart) {
            style.empty.drawI18n(.@"inventory.quest.active_empty", pos);
            pos.y += 20;
        }

        const divider = Rect.init(pos.addY(8), .xy(toolbar.size.x, 1));
        zhu.batch.drawShape(divider, .{ .color = .rgba(217, 168, 138, 68) });
        pos.y += 22;

        style.title.drawI18n(.@"inventory.quest.completed_title", pos);
        pos.y += titleHeight;
        var card = style.card;
        card.size.y = style.completedHeight;
        var status = style.status;
        status.option.color = .rgba(125, 207, 255, 255);

        const completedStart = pos.y;
        for (ids) |id| {
            if (quests.status(id) != .completed) continue;
            const title = zhu.i18n.get(Quest.get(id).title);
            card.draw(title, pos);
            const right = pos.add(card.position).addX(card.size.x);
            status.drawI18n(.@"inventory.quest.status.completed", right);
            pos.y += card.size.y + cardGap;
        }
        if (pos.y == completedStart) {
            style.empty.drawI18n(.@"inventory.quest.completed_empty", pos);
        }
    }

    fn drawActiveCard(pos: zhu.Vector2, data: Quest, entry: Entry) void {
        const card = style.card;
        const title = zhu.i18n.get(data.title);
        const description = zhu.i18n.get(data.description);

        const target = data.objective.defeat;
        const enemy = config.Enemy.get(target.enemy);
        const key = .@"inventory.quest.progress.defeat_enemy_count";
        var buffer: [1024]u8 = undefined;
        const progress = zhu.i18n.format(&buffer, key, .{
            .enemy = zhu.i18n.get(enemy.name),
            .current = entry.progress,
            .count = target.count,
        });

        card.drawLines(&.{
            .{ .text = title, .option = card.option },
            .{ .text = description, .option = style.description },
            .{ .text = progress, .option = style.progress },
        }, pos);

        const status: zhu.i18n.Name = switch (entry.status) {
            .active => .@"inventory.quest.status.in_progress",
            .ready => .@"inventory.quest.status.ready",
            .available, .completed => unreachable,
        };
        const right = pos.add(card.position).addX(card.size.x);
        style.status.drawI18n(status, right);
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
