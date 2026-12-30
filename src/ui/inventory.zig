const std = @import("std");
const zhu = @import("zhu");
const ecs = @import("ecs");

const config = @import("../config.zig");
const Bag = @import("Bag.zig");
const resource = @import("../resource.zig");
const journal = @import("journal.zig");
const questPage = journal.quest;
const mapPage = journal.map;
const optionsPage = journal.options;

const widget = zhu.extend.widget;
const Direction = zhu.Direction;
const Rect = zhu.Rect;
const Slot = zhu.extend.slot.Slot;
const Inventory = resource.Inventory;
const Party = resource.Party;
const ActorId = Party.ActorId;
const ItemId = config.Item.Id;
const Part = config.Equipment.Part;
const gold = zhu.Color.rgba(224, 175, 104, 255);

const Tab = enum { bag, equipment, quest, map, options };

const layout: struct {
    menu: widget.Menu,
    tabTooltip: widget.Tooltip,
    tabUnderline: struct { height: f32, color: zhu.Color },
    pageOrigin: zhu.Vector2,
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
        actions: struct {
            menu: widget.Menu,
            rowHeight: f32,
            gap: f32,
            danger: zhu.Color,
        },
        slots: zhu.extend.slot.Panel,
        bar: zhu.extend.slot.Panel,
        hud: zhu.extend.slot.Panel,
    },
    equipment: struct {
        name: widget.Label,
        summary: widget.Label,
        divider: widget.Panel,
        partButtons: [std.enums.values(Part).len]widget.Button,
        partPaint: widget.Paint,
        iconSize: f32,
        hintSize: f32,
        hints: zhu.enums.FieldStruct(Part, zhu.Image.Name),
        unequip: widget.ClickButton,
        scroll: widget.Scroll,
        rowHeight: f32,
        rowGap: f32,
        rowBorder: zhu.Color,
        rowIcon: Rect,
        item: widget.Label,
        delta: widget.Label,
        empty: widget.Label,
        selected: zhu.Color,
    },
    party: struct {
        cards: [Party.maxSlots]widget.Button,
        cardPaint: widget.Paint,
        emptyAlpha: u8,
        portrait: Rect,
        name: widget.Label,
        progress: widget.Label,
        hp: widget.Label,
        mp: widget.Label,
    },
} = @import("inventory.zon");

const toolbar = layout.toolbar;
const FocusArea = enum { page, party };
var focusArea: FocusArea = .page;

const hud = struct {
    const bar = layout.bag.hud;
    const buttonSize = 32;
    const buttonY = bar.position.y + (bar.size.y - buttonSize) / 2;
    const toggleRect = Rect.init(
        .xy(bar.position.x - buttonSize - 4, buttonY),
        .all(buttonSize),
    );
    const defaultBagButton: widget.ClickButton = .{
        .shape = .{ .rect = .{
            .min = .xy(bar.position.x + bar.size.x + 4, buttonY),
            .size = .all(buttonSize),
        } },
        .style = layout.menu.buttons.buttonStyle(@backingInt(Tab.bag)).*,
    };

    var hotbar = Bag.initBar(bar);
    var toggle: widget.Click = .{};
    var bagButton = defaultBagButton;
};

pub fn reset() void {
    hud.hotbar = Bag.initBar(hud.bar);
    hud.toggle = .{};
    hud.bagButton = hud.defaultBagButton;
}

/// 更新探索快捷栏，已打开背包菜单时返回 true。
pub fn updateHud(world: *ecs.World) bool {
    const idle = !hud.hotbar.view.busy();
    const clicked = idle and hud.bagButton.update(.zero);
    if (hud.bagButton.hovered() or hud.bagButton.click.pressed()) zhu.mouse.block();

    const openBag = zhu.action.takePressed(.toggle_inventory) or clicked;
    const target = if (openBag) Tab.bag else takeShortcut();
    if (target) |tab| {
        openMenu(world, tab);
        return true;
    }

    const tapped = idle and hud.toggle.update(hud.toggleRect, .release);
    if (idle and (zhu.mouse.takeHover(hud.toggleRect) or hud.toggle.pressed())) {
        zhu.mouse.style(.pointer);
        zhu.mouse.block();
    }
    if (tapped or zhu.action.pressed(.hotbar)) hud.hotbar.view.toggleBar();
    hud.hotbar.updateBar(world);
    return false;
}

pub fn drawHud(world: *const ecs.World) void {
    const image = if (hud.toggle.pressed())
        zhu.image(.@"ui/button/next/pressed")
    else
        zhu.image(.@"ui/button/next/normal");
    const expanded = hud.hotbar.view.barVisible;
    // 补偿图标左右留白差，翻转时保持箭头的水平位置不变。
    const position = hud.toggleRect.min.addX(if (expanded) 8 else 0);
    zhu.batch.drawImage(image, position, .{
        .size = hud.toggleRect.size,
        .flip = .{ .x = expanded },
    });
    hud.bagButton.draw(.zero);
    hud.hotbar.draw(world);
}

fn openMenu(world: *ecs.World, tab: Tab) void {
    partyPanel.open(world.getResourcePtr(Party));
    equipmentPage.partButtons.selected = @backingInt(Part.weapon);
    selectTab(world, tab);
}

fn selectTab(world: *ecs.World, tab: Tab) void {
    if (tab == .equipment) equipmentPage.open(world);
    if (tab == .map) mapPage.open(world, layout.pageOrigin);
    if (tab == .options) optionsPage.open();
    focusArea = .page;
    panel.active = tab;
    panel.menu = layout.menu;
    bagPage.reset();
}

/// 只消费页签快捷键，不处理面板指针输入。
fn takeShortcut() ?Tab {
    const index = layout.menu.buttons.takeShortcut();
    return panel.tabs[index orelse return null];
}

pub fn update(world: *ecs.World, delta: f32) ?widget.Close {
    if (zhu.action.takePressed(.toggle_inventory)) return .close;
    if (bagPage.actions.update(world)) return null;
    if (zhu.action.takePressed(.cancel)) return .close;
    if (panel.active == .bag and bagPage.busy()) {
        if (zhu.action.takePressed(.inventory)) return .close;
        _ = bagPage.updateSlots(world, .none);
        return null;
    }

    if (panel.update()) |event| {
        if (event == panel.closeEvent) return .close;
        const target = panel.tabs[event];
        if (target != panel.active) selectTab(world, target);
        return null;
    }

    const page = Rect.fromMax(toolbar.min, layout.bag.footer.max());
    if (zhu.touch.query(page).pressed) {
        focusArea = .page;
        if (panel.active == .bag) bagPage.focus = .slot;
    }

    const nav = widget.Nav.read(.press).focus(focusArea);
    if (partyPanel.update(nav.get(.party))) |request| {
        switch (request) {
            .focus => focusArea = .party,
            .refresh => {
                focusArea = .party;
                if (panel.active == .equipment) equipmentPage.rebuild(world);
            },
            .leave => focusArea = .page,
        }
        return null;
    }

    // 页面先处理内部导航，向右越过边界时才交给队伍。
    const pageNav = nav.get(.page);
    const direction = switch (panel.active) {
        .bag => bagPage.update(world, pageNav),
        .map => mapPage.update(world, delta, pageNav),
        .options => optionsPage.update(world, layout.pageOrigin, pageNav),
        .equipment => equipmentPage.update(world, pageNav),
        .quest => pageNav.direction(),
    };
    if (direction == .right) focusArea = .party;
    return null;
}

pub fn draw(world: *const ecs.World) void {
    panel.draw();
    partyPanel.draw(world, focusArea == .party);
    const focusPage = focusArea == .page;
    switch (panel.active) {
        .bag => bagPage.draw(world, focusPage),
        .quest => questPage.draw(world, layout.pageOrigin),
        .map => mapPage.draw(world, layout.pageOrigin),
        .options => optionsPage.draw(world, layout.pageOrigin, focusPage),
        .equipment => equipmentPage.draw(world),
    }
    if (panel.active == .bag or panel.active == .equipment) {
        const message = world.getResourcePtr(resource.Notice).item();
        if (message.timer > 0) {
            const right = toolbar.min.addX(toolbar.size.x);
            layout.bag.message.drawText(message.text(), right);
        }
    }
    panel.drawTabHint();
    bagPage.actions.draw();
}

const panel = struct {
    // ZON 的事件编号和按钮顺序与 Tab 一致，最后一个按钮关闭面板。
    const tabs = std.enums.values(Tab);
    const closeEvent = tabs.len;
    var active: Tab = .bag;
    var menu: widget.Menu = layout.menu;

    fn update() ?u16 {
        if (takeShortcut()) |tab| {
            return if (tab == active) closeEvent else @backingInt(tab);
        }

        if (menu.update(.{ .nav = .none })) |event| return event;
        const tab = zhu.key.pressed(.TAB);
        const shift = zhu.key.anyHeld(&.{ .LEFT_SHIFT, .RIGHT_SHIFT });
        const prev = zhu.action.pressed(.hotbar_prev) or (tab and shift);
        const next = zhu.action.pressed(.hotbar_next) or (tab and !shift);
        if (prev == next) return null;
        const step: usize = if (next) 1 else tabs.len - 1;
        const index: usize = @backingInt(active);
        return @intCast((index + step) % tabs.len);
    }

    fn draw() void {
        menu.drawImage();
        layout.toolbarDivider.draw(toolbar.min);

        const rect = menu.buttons.items[@backingInt(active)].shape.rect;
        const underline = layout.tabUnderline;
        const line = rect.place(.xy(rect.size.x, underline.height), .xy(0, 1));
        zhu.batch.drawShape(line, .{ .color = underline.color });
    }

    fn drawTabHint() void {
        const index = menu.buttons.hovered() orelse return;
        const button = menu.buttons.items[index];
        const shortcut = button.shortcut orelse return;
        drawShortcutHint(button.hint.toText(), shortcut.action);
    }

    fn drawShortcutHint(name: []const u8, action: zhu.action.Action) void {
        const keys = zhu.action.get(action);
        var buffer: [128]u8 = undefined;
        var label = name;
        if (keys.len > 0) {
            label = zhu.format(&buffer, "{s} {s}", .{ name, @tagName(keys[0]) });
        }

        layout.tabTooltip.draw(label, zhu.mouse.pos);
    }
};

const detail = struct {
    const Name = zhu.i18n.Name;
    const style = layout.bag;
    const footer = style.footer;

    fn drawItem(kind: ItemId) void {
        const data = config.Item.get(kind);
        drawInfo(data.name, data.category, data.description);
    }

    fn drawInfo(title: Name, category: Name, desc: Name) void {
        const name = zhu.i18n.get(title);
        const width = zhu.text.measure(name, style.name.option).x;
        style.name.drawText(name, footer.min);
        const nameEnd = footer.min.add(style.name.position).addX(width);
        style.category.drawI18n(category, nameEnd);
        var description = style.description;
        if (panel.active == .equipment) description.option.max = footer.size.x;
        description.drawI18n(desc, footer.min);
    }
};

const bagPage = struct {
    const style = layout.bag;
    const footer = style.footer;
    const trashRect = style.trash.shape.rect;
    const defaultBag = Bag.init(style.slots, style.bar, trashRect);

    const Focus = enum { slot, sort, trash };

    var sort = style.sort;
    var trash = style.trash;
    var bag = defaultBag;
    var focus: Focus = .slot;

    fn busy() bool {
        return bag.view.busy();
    }

    fn reset() void {
        actions.pending = null;
        sort = style.sort;
        trash = style.trash;
        bag = defaultBag;
        focus = .slot;
    }

    fn update(world: *ecs.World, input: widget.Nav) ?Direction {
        std.debug.assert(!busy());
        const inv = world.getResourcePtr(Inventory);

        const nav = input.focus(focus);
        const sorted = sort.update(.zero);
        if (sorted or nav.get(.sort).confirm) {
            inv.sort();
            bag.view.focus = null;
            if (sorted) focus = .slot;
            return null;
        }

        const discarded = trash.update(.zero);
        if (discarded or nav.get(.trash).confirm) {
            if (discarded) focus = .slot;
            const slot = bag.view.focus orelse return null;
            if (slot == .bag) actions.confirm(inv, slot.bag);
            return null;
        }

        return updateSlots(world, input);
    }

    fn updateSlots(world: *ecs.World, input: widget.Nav) ?Direction {
        const nav = input.focus(focus);
        if (bag.update(world, nav.get(.slot))) |request| {
            const inv = world.getResourcePtr(Inventory);
            switch (request) {
                .context => |slot| actions.open(inv, slot, .choose),
                .discard => |index| actions.confirm(inv, index),
                .navigate => |direction| {
                    if (direction != .up) return direction;
                    const last = style.bar.slots.len - 1;
                    focus = if (bag.view.focus.?.bar == last) .trash else .sort;
                },
            }
            return null;
        }
        if (focus == .slot) return null;
        const direction = input.direction() orelse return null;
        return navigateToolbar(direction);
    }

    fn navigateToolbar(direction: Direction) ?Direction {
        switch (direction) {
            .down => {
                const last = style.bar.slots.len - 1;
                const index = if (focus == .trash) last else last - 1;
                bag.view.focus = .{ .bar = index };
                focus = .slot;
            },
            .right => {
                if (focus == .trash) return direction;
                focus = .trash;
            },
            .left => {
                if (focus == .sort) return direction;
                focus = .sort;
            },
            .up => return direction,
        }
        return null;
    }

    fn draw(world: *const ecs.World, focused: bool) void {
        const inv = world.getResourcePtr(Inventory);
        const pos = bag.view.draggingPos(&inv.bag);
        drawButton(&sort, false);
        drawButton(&trash, pos != null and trashRect.contains(pos.?));
        if (focused and focus != .slot) {
            const rect = if (focus == .trash) trashRect else sort.shape.rect;
            zhu.batch.drawRectBorder(rect.pad(.all(-2)), .{ .color = gold });
        }
        drawFooter(inv);
        bag.draw(world);
        if (actions.pending == null) bag.drawTooltip(inv);
    }

    fn drawButton(button: *const widget.ClickButton, dragOver: bool) void {
        if (!dragOver and zhu.input.lastDevice == .mouse) return button.draw(.zero);

        // 触屏按下和拖拽经过只换图，不使用鼠标悬停的高亮。
        var icon = button.style.normal;
        if (dragOver or button.click.pressed()) {
            icon.paint.image = button.style.get(.pressed).paint.image;
        }
        icon.drawImage(button.shape);
    }

    fn drawFooter(inv: *const Inventory) void {
        style.footerDivider.draw(footer.min);
        const right = footer.min.addX(footer.size.x);
        const amount = .{ .amount = inv.gold };
        style.gold.drawI18nNamed(.@"inventory.party.gold_label", amount, right);
        const args = .{ .used = inv.bag.usedSlots(), .total = Inventory.capacity };
        style.capacity.drawI18nNamed(.@"inventory.capacity_label", args, right);

        const slot = bag.view.focus orelse return;
        if (inv.bag.slotItem(slot)) |kind| detail.drawItem(kind);
    }

    const actions = struct {
        const spec = style.actions;
        const Mode = enum { choose, confirmDiscard };
        const Action = enum(u16) {
            cancel,
            activate,
            use,
            unbind,
            discard,
            confirmDiscard,

            fn label(self: Action) zhu.i18n.Name {
                return switch (self) {
                    .cancel => .@"common.cancel",
                    .activate => .@"inventory.action.activate",
                    .use => .@"inventory.action.use",
                    .unbind => .@"inventory.action.unbind",
                    .discard, .confirmDiscard => .@"inventory.action.discard",
                };
            }
        };

        // 打开期间槽位焦点固定，确认丢弃时复核标题中的物品和数量。
        var pending: ?Inventory.Stack = null;
        var menu: widget.Menu = undefined;
        var items: [4]widget.Button = undefined;
        var titleBuffer: [256]u8 = undefined;

        fn confirm(inv: *const Inventory, index: usize) void {
            open(inv, .{ .bag = index }, .confirmDiscard);
        }

        fn open(inv: *const Inventory, slot: Slot, mode: Mode) void {
            focusArea = .page;
            focus = .slot;
            bag.view.focus = slot;
            const index = inv.bag.slotIndex(slot) orelse return;
            const stack = inv.bag.get(index) orelse return;
            pending = stack;
            const item = config.Item.get(stack.item);
            const name = zhu.i18n.get(item.name);
            menu = spec.menu;
            const entries: []const Action = switch (mode) {
                .choose => switch (slot) {
                    .bag => &.{ .use, .discard, .cancel },
                    .bar => &.{ .activate, .use, .unbind, .cancel },
                },
                .confirmDiscard => &.{ .confirmDiscard, .cancel },
            };
            if (mode == .confirmDiscard) {
                const fmt = zhu.i18n.get(.@"inventory.action.discard_item_count");
                const args = .{ .item = name, .count = stack.count };
                menu.title.text = .{ .text = zhu.formatNamed(&titleBuffer, fmt, args) };
                menu.buttons.selected = entries.len - 1;
            } else {
                menu.title.text = .{ .text = name };
            }

            const padding = menu.title.position;
            const width = menu.panel.size.x - 2 * padding.x;
            menu.title.option.max = width;
            const title = menu.title.text.toText();
            const height = zhu.text.measure(title, menu.title.option).y;
            var y = padding.y + height + spec.gap * 2;
            var rows = std.ArrayList(widget.Button).initBuffer(&items);
            for (entries) |entry| {
                if (entry == .use and item.product == null) continue;
                const rect = Rect.init(.xy(padding.x, y), .xy(width, spec.rowHeight));
                rows.appendAssumeCapacity(.{
                    .event = @backingInt(entry),
                    .shape = .{ .rect = rect },
                    .label = .{ .name = entry.label() },
                });
                y += spec.rowHeight + spec.gap;
            }
            menu.buttons.items = rows.items;
            menu.panel.size.y = y - spec.gap + padding.y;
            menu.position = position(slot, menu.panel.size);
        }

        fn position(slot: Slot, size: zhu.Vector2) zhu.Vector2 {
            // 贴着槽位右侧展开，右侧不足时翻到左侧，始终留在槽位区域内。
            const grid, const index = switch (slot) {
                .bag => |i| .{ &bag.view.bag, i },
                .bar => |i| .{ &bag.view.bar, i },
            };
            const anchor = grid.rect(index);
            const gap = grid.slots[1].x - grid.slots[0].x - grid.slotSize.x;
            const limit = bag.view.bag.bounds().max().sub(size);
            var x = anchor.max().x + gap;
            if (x > limit.x) x = anchor.min.x - gap - size.x;
            return zhu.Vector2.xy(x, anchor.min.y).clamp(bag.view.bar.position, limit);
        }

        fn update(world: *ecs.World) bool {
            const stack = pending orelse return false;
            const bounds = Rect.init(menu.position, menu.panel.size);
            if (zhu.key.pressed(.MOUSE_RIGHT)) {
                pending = null;
                // 只把菜单外的槽位右键交回背包，避免取消快捷栏激活。
                const pos = zhu.mouse.pos;
                if (bounds.contains(pos)) return true;
                return bag.view.bag.hitSlot(pos) == null and
                    bag.view.bar.hitSlot(pos) == null;
            }
            if (zhu.action.takePressed(.inventory)) {
                pending = null;
                return true;
            }
            const event = menu.updateEnum(Action, .{}) orelse {
                if (zhu.touch.query(zhu.camera.windowRect()).pressed and
                    !zhu.touch.query(bounds).pressed)
                {
                    pending = null;
                }
                return true;
            };
            pending = null;
            const slot = bag.view.focus.?;
            const inv = world.getResourcePtr(Inventory);
            switch (event) {
                .cancel => {},
                .activate => inv.bag.select(slot.bar),
                .unbind => inv.bag.unbind(slot.bar),
                .use => Bag.useSlot(world, slot),
                .discard => confirm(inv, slot.bag),
                .confirmDiscard => {
                    const current = inv.bag.get(slot.bag) orelse return true;
                    if (!std.meta.eql(current, stack)) return true;
                    inv.bag.clearAt(slot.bag);
                    bag.view.focus = null;
                },
            }
            return true;
        }

        fn draw() void {
            if (pending == null) return;
            menu.drawImage();
            menu.title.draw(menu.position);
            for (menu.buttons.items, 0..) |button, i| {
                const state = menu.buttons.buttonState(i);
                var entry = menu.buttons.buttonStyle(i).get(state);
                const action: Action = @fromBackingInt(button.event);
                const danger = action == .discard or action == .confirmDiscard;
                if (state == .normal and danger) entry.text.color = spec.danger;
                const halfWidth = button.shape.rect.size.x / 2;
                entry.text.offset.x = menu.title.position.x - halfWidth;
                button.drawText(menu.position, entry);
            }
        }
    };
};

const partyPanel = struct {
    const Request = enum { focus, refresh, leave };
    const style = layout.party;

    var selected: usize = 0;
    var buttons: widget.ButtonGroup = .{};

    fn open(party: *const Party) void {
        selected = 0;
        const cards = style.cards[0..party.activeMembers().len];
        buttons = .init(cards, .{
            .columns = 1,
            .navigation = .cycle,
            .selectOnHover = false,
        });
    }

    // 上下键只移动按钮焦点，确认或点击才更换选中队员。
    fn update(nav: widget.Nav) ?Request {
        if (buttons.update(.zero, .{ .nav = nav }).event) |index| {
            if (index == selected) return .focus;
            selected = index;
            return .refresh;
        }
        return if (nav.left) .leave else null;
    }

    fn selectedActor(world: *const ecs.World) ActorId {
        const party = world.getResourcePtr(Party);
        return party.activeMembers()[selected];
    }

    fn draw(world: *const ecs.World, focused: bool) void {
        const avatar = world.getResourcePtr(resource.Avatar);
        const party = world.getResourcePtr(Party);
        const active = party.activeMembers();
        const hovered = buttons.hovered();

        for (active, 0..) |id, i| {
            const shape = style.cards[i].shape;
            const rect = shape.rect;
            style.cardPaint.draw(shape, null);
            drawMember(rect.min, avatar, party, id);

            if (selected == i) {
                const color = layout.equipment.selected;
                zhu.batch.drawRectBorder(rect, .{ .color = color });
            }
            if (hovered == i or (focused and buttons.selected == i)) {
                zhu.batch.drawRectBorder(rect.pad(.all(-2)), .{ .color = gold });
            }
        }

        var emptyPaint = style.cardPaint;
        emptyPaint.color.a = style.emptyAlpha;
        var emptyName = style.name;
        emptyName.option.color.a = style.emptyAlpha;
        for (style.cards[active.len..]) |slot| {
            emptyPaint.draw(slot.shape, null);
            emptyName.drawText("---", slot.shape.rect.min);
        }
    }

    fn drawMember(
        pos: zhu.Vector2,
        avatar: *const resource.Avatar,
        party: *const Party,
        id: ActorId,
    ) void {
        const actor = config.Actor.get(id);
        const portrait = style.portrait.offset(pos);
        if (actor.portrait) |image| {
            zhu.batch.drawImage(zhu.image(image), portrait.min, .{
                .size = portrait.size,
            });
        } else avatar.drawPortrait(portrait.min, portrait.size.x);

        style.name.drawText(avatar.memberName(id), pos);

        const member = party.member(id);
        const status = party.status.get(id);
        const progress = status.progress;
        const expToNext = progress.nextLevelExp - member.totalExp;
        var levelBuffer: [32]u8 = undefined;
        var expBuffer: [32]u8 = undefined;
        const level = zhu.i18n.format(&levelBuffer, .@"inventory.party.level", .{
            .level = progress.level,
        });
        var exp: []const u8 = undefined;
        if (expToNext == 0) {
            exp = zhu.i18n.get(.@"inventory.party.exp_max");
        } else {
            exp = zhu.i18n.format(&expBuffer, .@"inventory.party.exp_next", .{
                .amount = expToNext,
            });
        }
        style.progress.drawFmt("{s} {s}", .{ level, exp }, pos);
        style.hp.drawI18nNamed(.@"inventory.party.hp", .{
            .current = member.hp,
            .max = status.stats.mhp,
        }, pos);
        style.mp.drawI18nNamed(.@"inventory.party.mp", .{
            .current = member.mp,
            .max = status.stats.mmp,
        }, pos);
    }
};

const equipmentPage = struct {
    const Stats = config.Stats;
    const style = layout.equipment;
    const parts = std.enums.values(Part);
    const hints = zhu.enums.array.fromFields(Part, zhu.Image.Name, style.hints);
    const Focus = enum { parts, candidates };
    const step = style.rowHeight + style.rowGap;

    var focus: Focus = .parts;
    var unequip = style.unequip;
    var partButtons: widget.ButtonGroup = .{};
    var rows: [Inventory.capacity]widget.Button = undefined;
    var candidates: widget.ButtonGroup = .{};
    var scroll = style.scroll;

    fn open(world: *const ecs.World) void {
        focus = .parts;
        partButtons = .{
            .items = &style.partButtons,
            .columns = parts.len,
            .selectOnHover = false,
            .selected = partButtons.selected,
        };
        unequip = style.unequip;
        rebuild(world);
    }

    fn selectedPart() Part {
        return parts[partButtons.selected.?];
    }

    fn rebuild(world: *const ecs.World) void {
        const part = selectedPart();
        const id = partyPanel.selectedActor(world);
        const bag = &world.getResourcePtr(Inventory).bag;
        scroll = style.scroll;
        var count: usize = 0;
        var rect = Rect.init(.zero, .xy(scroll.rect.size.x, style.rowHeight));
        for (0..Inventory.capacity) |index| {
            const stack = bag.get(index) orelse continue;
            if (!config.Item.canEquip(stack.item, id, part)) continue;
            rows[count] = .{ .shape = .{ .rect = rect }, .event = @intCast(index) };
            count += 1;
            rect.min.y += step;
        }
        candidates = .init(rows[0..count], .{ .columns = 1, .selectOnHover = false });
        if (count == 0) {
            focus = .parts;
        } else scroll.content = rect.min.y - style.rowGap;
    }

    fn finishChange(world: *ecs.World, result: resource.EquipResult) void {
        const changed = result catch {
            const message = world.getResourcePtr(resource.Notice).item();
            message.show(zhu.i18n.get(.@"inventory.full"));
            return;
        };
        if (changed) rebuild(world);
    }

    fn updateParts(world: *const ecs.World, nav: widget.Nav) bool {
        const result = partButtons.update(.zero, .{ .nav = nav });
        if (result.clicked == null and !result.changed) return false;

        focus = .parts;
        if (result.changed) rebuild(world);
        return true;
    }

    fn updateCandidates(world: *ecs.World, nav: widget.Nav) bool {
        if (scroll.update(.zero) and focus == .candidates) {
            const row = rows[candidates.selected.?].shape.rect;
            const selected = scroll.itemRect(.zero, row);
            if (!scroll.rect.intersect(selected)) {
                focus = .parts;
                return true;
            }
        }

        const selection = candidates.update(scroll.contentOrigin(.zero), .{
            .press = scroll.press(),
            .clip = scroll.rect,
            .nav = nav,
        });
        if (selection.event) |index| {
            focus = .candidates;
            const id = partyPanel.selectedActor(world);
            const result = resource.equip(world, id, selectedPart(), index);
            finishChange(world, result);
            return true;
        }

        if (!selection.changed) return false;
        scroll.reveal(rows[candidates.selected.?].shape.rect);
        return true;
    }

    fn update(world: *ecs.World, input: widget.Nav) ?Direction {
        if (unequip.update(.zero)) {
            focus = .parts;
            const id = partyPanel.selectedActor(world);
            finishChange(world, resource.unequip(world, id, selectedPart()));
            return null;
        }

        const nav = input.focus(focus);
        if (updateParts(world, nav.get(.parts))) return null;
        if (updateCandidates(world, nav.get(.candidates))) return null;

        const direction = input.direction() orelse return null;
        if (focus == .parts and direction == .down) {
            const row = candidates.selected orelse return direction;
            focus = .candidates;
            scroll.reveal(rows[row].shape.rect);
        } else if (focus == .candidates and direction == .up) {
            focus = .parts;
        } else return direction;
        return null;
    }

    fn draw(world: *const ecs.World) void {
        const party = world.getResourcePtr(Party);
        const id = partyPanel.selectedActor(world);
        drawSummary(world, id);

        const member = party.member(id);
        for (parts) |part| drawPart(part, member.equipment.get(part));

        drawUnequip();

        const inv = world.getResourcePtr(Inventory);
        const part = selectedPart();
        const current = member.equipment.get(part);
        const preview = previewRow();
        drawCandidates(inv, current, preview);
        layout.bag.footerDivider.draw(layout.bag.footer.min);
        if (preview) |row| {
            const index = candidates.items[row].event;
            detail.drawItem(inv.bag.get(index).?.item);
        } else if (current) |item| {
            detail.drawItem(item);
        } else {
            const names = [_]zhu.i18n.Name{
                .@"inventory.equipment.slot.weapon",
                .@"inventory.equipment.slot.head",
                .@"inventory.equipment.slot.body",
                .@"inventory.equipment.slot.boot",
                .@"inventory.equipment.slot.accessory",
            };
            detail.drawInfo(
                names[@backingInt(part)],
                .@"inventory.equipment.slot",
                .@"inventory.equipment.no_equipped",
            );
        }
    }

    fn drawSummary(world: *const ecs.World, id: ActorId) void {
        const party = world.getResourcePtr(Party);
        const status = party.status.get(id);
        const class = config.Class.get(config.Actor.get(id).class);
        const origin = layout.pageOrigin;

        const name = world.getResourcePtr(resource.Avatar).memberName(id);
        style.name.drawText(name, origin);
        style.summary.drawI18nNamed(.@"inventory.equipment.actor_summary", .{
            .class = zhu.i18n.get(class.name),
            .level = status.progress.level,
            .hp = status.stats.mhp,
            .mp = status.stats.mmp,
            .atk = status.stats.atk,
            .def = status.stats.def,
        }, origin);
        style.divider.draw(origin);
    }

    fn drawPart(part: Part, item: ?ItemId) void {
        const index = @backingInt(part);
        const shape = style.partButtons[index].shape;
        const rect = shape.rect;
        var paint = style.partPaint;
        if (item == null) paint.color = paint.color.scaleAlpha(0.78);
        paint.draw(shape, null);

        if (item) |kind| {
            const icon = rect.place(.all(style.iconSize), .center);
            const image = zhu.image(config.Item.get(kind).icon);
            zhu.batch.drawImage(image, icon.min, .{ .size = icon.size });
        } else {
            const hint = rect.place(.all(style.hintSize), .center);
            zhu.batch.drawImage(zhu.image(hints.get(part)), hint.min, .{
                .size = hint.size,
                .color = zhu.Color.white.scaleAlpha(0.3),
            });
        }

        if (partButtons.selected == index) {
            zhu.batch.drawRectBorder(rect, .{
                .color = style.selected,
                .width = 2,
            });
        }
        const focused = focusArea == .page and focus == .parts and
            partButtons.selected == index;
        if (partButtons.hovered() == index or focused) {
            zhu.batch.drawRectBorder(rect.pad(.all(-2)), .{ .color = gold });
        }
    }

    fn drawUnequip() void {
        unequip.draw(.zero);
        if (!unequip.hovered()) return;

        const rect = unequip.shape.rect.pad(.all(-2));
        zhu.batch.drawRectBorder(rect, .{ .color = gold });
        panel.drawShortcutHint(unequip.hint.toText(), unequip.shortcut.?.action);
    }

    fn previewRow() ?usize {
        if (candidates.hovered()) |row| return row;
        if (focusArea == .party or focus != .candidates) return null;
        return switch (zhu.input.lastDevice) {
            .keyboard, .gamepad => candidates.selected,
            .mouse, .touch => null,
        };
    }

    fn drawCandidates(inv: *const Inventory, current: ?ItemId, preview: ?usize) void {
        if (candidates.items.len == 0) {
            const center = scroll.rect.center();
            style.empty.drawI18n(.@"inventory.equipment.no_candidates", center);
            return;
        }
        var base: Stats = .{};
        if (current) |id| base = config.Item.get(id).equipment.?.bonuses;
        scroll.drawBar(.zero);
        const clip = scroll.begin(.zero) orelse return;
        defer clip.end();
        for (candidates.items, 0..) |row, i| {
            const rect = scroll.itemRect(.zero, row.shape.rect);
            if (!scroll.rect.intersect(rect)) continue;
            const border = if (preview == i) gold else style.rowBorder;
            zhu.batch.drawRectBorder(rect, .{ .color = border });
            const item = config.Item.get(inv.bag.get(row.event).?.item);
            const icon = style.rowIcon.offset(rect.min);
            zhu.batch.drawImage(zhu.image(item.icon), icon.min, .{ .size = icon.size });
            style.item.drawI18n(item.name, rect.min);
            var buffer: [160]u8 = undefined;
            const delta = deltaText(&buffer, item.equipment.?.bonuses, base);
            style.delta.drawText(delta, rect.min.addX(rect.size.x));
        }
    }

    fn deltaText(buffer: []u8, bonuses: Stats, base: Stats) []const u8 {
        const labels = .{ "HP", "MP", "ATK", "DEF", "MAT", "MDF", "AGI", "LUK" };
        const fields = comptime std.meta.fieldNames(Stats);
        var len: usize = 0;
        inline for (fields, labels) |name, label| {
            const diff = @field(bonuses, name) - @field(base, name);
            if (diff != 0) {
                const space: []const u8 = if (len == 0) "" else "  ";
                const sign: []const u8 = if (diff > 0) "+" else "";
                const args = .{ space, sign, diff, label };
                len += zhu.format(buffer[len..], "{s}{s}{d}{s}", args).len;
            }
        }
        return buffer[0..len];
    }
};
