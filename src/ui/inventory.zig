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
        discard: widget.Menu,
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

pub const defaultHotbar = Bag.initBar(layout.bag.hud);

pub fn tryOpen(world: *ecs.World) bool {
    const tab = takeShortcut() orelse return false;
    partyPanel.open(world.getResource(Party));
    equipmentPage.partButtons.selected = @backingInt(Part.weapon);
    selectTab(world, tab);
    return true;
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
    if (bagPage.discard.pending != null) {
        bagPage.discard.update(world);
        return null;
    }
    if (zhu.action.takePressed(.cancel)) return .close;
    if (panel.active == .bag and bagPage.busy()) {
        if (zhu.action.takePressed(.inventory)) return .close;
        bagPage.updateBusy(world);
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
        const message = world.getResource(resource.Notice).item();
        if (message.timer > 0) {
            const right = toolbar.min.addX(toolbar.size.x);
            layout.bag.message.drawText(message.text(), right);
        }
    }
    panel.drawTabHint();
    if (bagPage.discard.pending) |pending| bagPage.discard.draw(pending);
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

        if (menu.update(.{ .nav = .none, .selectOnHover = false })) |event| {
            return event;
        }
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
        discard.pending = null;
        sort = style.sort;
        trash = style.trash;
        bag = defaultBag;
        focus = .slot;
    }

    fn updateBusy(world: *ecs.World) void {
        if (bag.updateBusy(world)) |index| {
            discard.open(world.getResource(Inventory), index);
        }
    }

    fn update(world: *ecs.World, input: widget.Nav) ?Direction {
        std.debug.assert(!busy());
        const inv = world.getResource(Inventory);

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
            if (slot == .bag) discard.open(inv, slot.bag);
            return null;
        }

        if (bag.update(world, nav.get(.slot))) |request| {
            switch (request) {
                .discard => |index| discard.open(inv, index),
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
        const inv = world.getResource(Inventory);
        const pos = bag.view.draggingPos(&inv.bag);
        drawButton(&sort, false);
        drawButton(&trash, pos != null and trashRect.contains(pos.?));
        if (focused and focus != .slot and discard.pending == null) {
            const rect = if (focus == .trash) trashRect else sort.shape.rect;
            zhu.batch.drawRectBorder(rect.pad(.all(-2)), .{ .color = gold });
        }
        drawFooter(inv);
        bag.draw(world);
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

        fn update(world: *ecs.World) void {
            if (zhu.action.takePressed(.inventory)) {
                pending = null;
                return;
            }
            const event = dialog.update(.{}) orelse return;
            const request = pending.?;
            pending = null;
            if (event != 0) return;

            const inv = world.getResource(Inventory);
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
            dialog.title.drawI18nNamed(title, args, dialog.position);
            dialog.buttons.drawText(dialog.position);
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
        buttons = .init(cards, .{ .columns = 1, .wrap = true });
    }

    // 上下键只移动按钮焦点，确认或点击才更换选中队员。
    fn update(nav: widget.Nav) ?Request {
        if (buttons.update(.zero, .{ .nav = nav })) |index| {
            if (index == selected) return .focus;
            selected = index;
            return .refresh;
        }
        return if (nav.left) .leave else null;
    }

    fn selectedActor(world: *const ecs.World) ActorId {
        const party = world.getResource(Party);
        return party.activeMembers()[selected];
    }

    fn name(avatar: *const resource.Avatar, id: ActorId) []const u8 {
        if (id == .player) return std.mem.sliceTo(&avatar.name, 0);
        return zhu.i18n.get(config.Actor.get(id).name);
    }

    fn draw(world: *const ecs.World, focused: bool) void {
        const avatar = world.getResource(resource.Avatar);
        const party = world.getResource(Party);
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

        style.name.drawText(name(avatar, id), pos);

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
        const bag = &world.getResource(Inventory).bag;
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
        candidates = .init(rows[0..count], .{ .columns = 1 });
        if (count == 0) {
            focus = .parts;
        } else scroll.content = rect.min.y - style.rowGap;
    }

    fn finishChange(world: *ecs.World, result: resource.EquipResult) void {
        const changed = result catch {
            const message = world.getResource(resource.Notice).item();
            message.show(zhu.i18n.get(.@"inventory.full"));
            return;
        };
        if (changed) rebuild(world);
    }

    fn updateParts(world: *const ecs.World, nav: widget.Nav) bool {
        const previous = partButtons.selected;
        const event = partButtons.update(.zero, .{ .nav = nav });
        const changed = partButtons.selected != previous;
        if (event == null and !changed) return false;

        focus = .parts;
        if (changed) rebuild(world);
        return true;
    }

    fn updateCandidates(world: *ecs.World, nav: widget.Nav) bool {
        const previous = candidates.selected;
        if (scroll.update(.zero) and focus == .candidates) {
            const selected = scroll.itemRect(.zero, rows[previous.?].shape.rect);
            if (!scroll.rect.intersect(selected)) {
                focus = .parts;
                return true;
            }
        }

        const event = candidates.update(scroll.contentOrigin(.zero), .{
            .press = scroll.press(),
            .clip = scroll.rect,
            .nav = nav,
        });
        if (event) |index| {
            focus = .candidates;
            const id = partyPanel.selectedActor(world);
            const result = resource.equip(world, id, selectedPart(), index);
            finishChange(world, result);
            return true;
        }

        if (candidates.selected == previous) return false;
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
        const party = world.getResource(Party);
        const id = partyPanel.selectedActor(world);
        drawSummary(world, id);

        const member = party.member(id);
        for (parts) |part| drawPart(part, member.equipment.get(part));

        drawUnequip();

        const inv = world.getResource(Inventory);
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
        const party = world.getResource(Party);
        const status = party.status.get(id);
        const class = config.Class.get(config.Actor.get(id).class);
        const origin = layout.pageOrigin;

        const name = partyPanel.name(world.getResource(resource.Avatar), id);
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
